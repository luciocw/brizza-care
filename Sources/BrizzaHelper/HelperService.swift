import Foundation
import BrizzaCore

/// Aceita conexões XPC só do app Brizza Care (conferindo a assinatura) e de usuários administradores.
final class HelperListener: NSObject, NSXPCListenerDelegate {
    private let listener = NSXPCListener(machServiceName: AppIdentity.helperMachService)

    /// Requisito de assinatura do app. Com assinatura local (ad-hoc), vale o identificador.
    static let clientRequirement = "identifier \"\(AppIdentity.bundleIdentifier)\""

    func start() {
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        guard Self.isAdministrator(uid: connection.effectiveUserIdentifier) else {
            logMessage("Conexão recusada: usuário \(connection.effectiveUserIdentifier) não é administrador")
            return false
        }
        connection.setCodeSigningRequirement(Self.clientRequirement)
        connection.exportedInterface = NSXPCInterface(with: BrizzaHelperProtocol.self)
        connection.exportedObject = HelperService()
        connection.resume()
        return true
    }

    /// O usuário pertence ao grupo `admin`?
    static func isAdministrator(uid: uid_t) -> Bool {
        if uid == 0 { return true }
        guard let passwd = getpwuid(uid), let name = passwd.pointee.pw_name else { return false }
        guard let group = getgrnam("admin") else { return false }
        if passwd.pointee.pw_gid == group.pointee.gr_gid { return true }
        var member = group.pointee.gr_mem
        while let pointer = member?.pointee {
            if strcmp(pointer, name) == 0 { return true }
            member = member?.advanced(by: 1)
        }
        return false
    }
}

/// As ações em si. Toda entrada passa pela política antes de qualquer coisa.
final class HelperService: NSObject, BrizzaHelperProtocol {
    func protocolVersion(reply: @escaping (Int) -> Void) {
        reply(AppIdentity.helperProtocolVersion)
    }

    func removeItems(_ paths: [String], quarantine: Bool, reply: @escaping ([String: String], [String]) -> Void) {
        var moved: [String: String] = [:]
        var failed: [String] = []
        let batch = quarantine ? Quarantine.newBatch() : nil

        for path in paths {
            // Valida e remove pelo mesmo caminho real, sem seguir atalhos.
            guard case .allowed(let item) = PrivilegedPathPolicy.authorize(path) else {
                logMessage("Remoção recusada pela política: \(path)")
                failed.append(path)
                continue
            }
            do {
                if let batch {
                    let destination = try Quarantine.move(item, into: batch)
                    moved[path] = destination.path
                } else {
                    try SafeItemRemover.remove(item)
                    moved[path] = ""
                }
            } catch {
                logMessage("Falha ao remover \(path): \(error.localizedDescription)")
                failed.append(path)
            }
        }
        logMessage("Removidos \(moved.count) itens do sistema (\(failed.count) falhas)")
        reply(moved, failed)
    }

    func restoreItems(_ moves: [String: String], reply: @escaping ([String]) -> Void) {
        var failed: [String] = []
        for (original, quarantined) in moves {
            guard
                Quarantine.contains(quarantined),
                case .allowed(let item) = PrivilegedPathPolicy.authorize(original),
                !FileManager.default.fileExists(atPath: item.path)
            else {
                failed.append(original)
                continue
            }
            do {
                let destination = URL(fileURLWithPath: item.path)
                try FileManager.default.createDirectory(
                    at: destination.deletingLastPathComponent(),
                    withIntermediateDirectories: true
                )
                try FileManager.default.moveItem(at: URL(fileURLWithPath: quarantined), to: destination)
            } catch {
                failed.append(original)
            }
        }
        reply(failed)
    }

    func runMaintenance(_ taskID: String, reply: @escaping (Bool, String) -> Void) {
        guard let task = MaintenanceTask(rawValue: taskID), task.needsPrivileges else {
            reply(false, "Rotina desconhecida")
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let result = CommandRunner.runAll(task.commands)
            logMessage("Manutenção \(task.rawValue): \(result.succeeded ? "ok" : "falhou")")
            reply(result.succeeded, result.output)
        }
    }

    func setLaunchItem(_ path: String, enabled: Bool, reply: @escaping (String?, String?) -> Void) {
        let manager = FileManager.default
        if enabled {
            // `path` é o arquivo guardado em Desativados: "<pasta>__<nome>.plist".
            let url = URL(fileURLWithPath: path)
            guard
                url.deletingLastPathComponent().standardizedFileURL.path == AppIdentity.disabledSystemLaunchItems.standardizedFileURL.path,
                let original = DisabledLaunchItemName.originalPath(forStoredName: url.lastPathComponent),
                case .allowed = PrivilegedPathPolicy.validateLaunchItem(original)
            else {
                reply(nil, "Item inválido")
                return
            }
            do {
                try manager.moveItem(atPath: path, toPath: original)
                if original.hasPrefix("/Library/LaunchDaemons/") {
                    _ = CommandRunner.run(["/bin/launchctl", "bootstrap", "system", original])
                }
                reply(original, nil)
            } catch {
                reply(nil, error.localizedDescription)
            }
        } else {
            guard case .allowed = PrivilegedPathPolicy.validateLaunchItem(path) else {
                reply(nil, "Este item não pode ser desligado pelo Brizza Care")
                return
            }
            if path.hasPrefix("/Library/LaunchDaemons/") {
                _ = CommandRunner.run(["/bin/launchctl", "bootout", "system", path])
            }
            let stored = AppIdentity.disabledSystemLaunchItems
                .appendingPathComponent(DisabledLaunchItemName.storedName(forOriginalPath: path))
            do {
                if manager.fileExists(atPath: stored.path) { try manager.removeItem(at: stored) }
                try manager.moveItem(atPath: path, toPath: stored.path)
                reply(stored.path, nil)
            } catch {
                reply(nil, error.localizedDescription)
            }
        }
    }
}

/// Quarentena: itens do sistema removidos ficam 7 dias antes de sumir de vez.
enum Quarantine {
    static let keepFor: TimeInterval = 7 * 86_400

    static func newBatch() -> URL {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate, .withTime, .withColonSeparatorInTime]
        let name = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-") + "-" + UUID().uuidString.prefix(8)
        return AppIdentity.quarantineDirectory.appendingPathComponent(String(name), isDirectory: true)
    }

    /// Move o item já autorizado para o lote, pela pasta pai aberta e sem seguir atalhos.
    static func move(_ item: PrivilegedPathPolicy.ResolvedItem, into batch: URL) throws -> URL {
        let manager = FileManager.default
        try manager.createDirectory(at: batch, withIntermediateDirectories: true)
        var destination = batch.appendingPathComponent(item.name)
        var counter = 2
        while manager.fileExists(atPath: destination.path) {
            destination = batch.appendingPathComponent("\(counter)-\(item.name)")
            counter += 1
        }
        try SafeItemRemover.move(item, intoDirectory: batch.path, as: destination.lastPathComponent)
        return destination
    }

    static func contains(_ path: String) -> Bool {
        let root = AppIdentity.quarantineDirectory.standardizedFileURL.path + "/"
        let standardized = URL(fileURLWithPath: path).standardizedFileURL.path
        return standardized.hasPrefix(root) && !standardized.contains("/../")
    }

    static func purgeExpired(now: Date) {
        let manager = FileManager.default
        guard let batches = try? manager.contentsOfDirectory(
            at: AppIdentity.quarantineDirectory,
            includingPropertiesForKeys: [.creationDateKey]
        ) else { return }
        for batch in batches {
            let created = (try? batch.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? now
            if now.timeIntervalSince(created) > keepFor {
                try? manager.removeItem(at: batch)
            }
        }
    }
}

/// Roda programas do sistema por caminho absoluto, sem shell.
enum CommandRunner {
    struct Result {
        let succeeded: Bool
        let output: String
    }

    static func run(_ command: [String], timeout: TimeInterval = 600) -> Result {
        guard let executable = command.first else { return Result(succeeded: false, output: "") }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = Array(command.dropFirst())
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        do {
            try process.run()
        } catch {
            return Result(succeeded: false, output: error.localizedDescription)
        }
        // Encerra o programa se passar do tempo. A leitura abaixo termina quando ele sai.
        let watchdog = DispatchWorkItem { if process.isRunning { process.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        watchdog.cancel()
        let output = String(decoding: data, as: UTF8.self)
        return Result(succeeded: process.terminationReason == .exit && process.terminationStatus == 0, output: output)
    }

    static func runAll(_ commands: [[String]]) -> Result {
        var outputs: [String] = []
        for command in commands {
            let result = run(command)
            outputs.append(result.output)
            if !result.succeeded { return Result(succeeded: false, output: outputs.joined(separator: "\n")) }
        }
        return Result(succeeded: true, output: outputs.joined(separator: "\n"))
    }
}
