import AppKit
import ChargeCapCore
import Foundation

enum ServiceInstallerError: LocalizedError {
    case missingResource(String)
    case cancelledByUser
    case failed(String)

    var errorDescription: String? {
        switch self {
        case let .missingResource(name):
            return "Arquivo \(name) não encontrado dentro do app. Gere o app de novo com o script de build."
        case .cancelledByUser:
            return "Instalação cancelada."
        case let .failed(message):
            return "Não deu certo: \(message)"
        }
    }
}

/// Instala, atualiza e remove o serviço root. Pede a senha de administrador pela janela padrão do macOS.
@MainActor
enum ServiceInstaller {
    static var isInstalled: Bool {
        FileManager.default.fileExists(atPath: SharedPaths.daemonPlist.path)
    }

    static func install() throws {
        let script = try resource(named: "install-service", extension: "sh")
        let plist = try resource(named: SharedPaths.daemonLabel, extension: "plist")
        guard let daemon = Bundle.main.url(forAuxiliaryExecutable: "brizza-helper") else {
            throw ServiceInstallerError.missingResource("brizza-helper")
        }
        try runAsAdministrator(
            script: script,
            arguments: [daemon.path, plist.path],
            prompt: "O Brizza Care precisa da sua senha uma única vez para ativar a proteção da bateria e as limpezas do sistema."
        )
        // Confere que o serviço instalado é mesmo o que veio dentro deste app.
        guard FileManager.default.contentsEqual(atPath: SharedPaths.daemonExecutable.path, andPath: daemon.path) else {
            throw ServiceInstallerError.failed("o serviço instalado continua sendo o antigo")
        }
    }

    static func uninstall() throws {
        let script = try resource(named: "uninstall-service", extension: "sh")
        try runAsAdministrator(
            script: script,
            arguments: [],
            prompt: "O Brizza Care precisa da sua senha para remover o serviço e voltar a carregar até 100%."
        )
    }

    private static func resource(named name: String, extension fileExtension: String) throws -> URL {
        guard let url = Bundle.main.url(forResource: name, withExtension: fileExtension) else {
            throw ServiceInstallerError.missingResource("\(name).\(fileExtension)")
        }
        return url
    }

    private static func runAsAdministrator(script: URL, arguments: [String], prompt: String) throws {
        let command = (["/bin/bash", script.path] + arguments)
            .map(shellQuoted)
            .joined(separator: " ")
        let source = "do shell script \(appleScriptString(command)) "
            + "with prompt \(appleScriptString(prompt)) with administrator privileges"

        guard let appleScript = NSAppleScript(source: source) else {
            throw ServiceInstallerError.failed("script inválido")
        }

        var errorInfo: NSDictionary?
        appleScript.executeAndReturnError(&errorInfo)

        guard let errorInfo else { return }
        let code = (errorInfo[NSAppleScript.errorNumber] as? NSNumber)?.intValue
        // -128 = usuário clicou em Cancelar.
        if code == -128 { throw ServiceInstallerError.cancelledByUser }
        let message = errorInfo[NSAppleScript.errorMessage] as? String ?? "erro desconhecido"
        throw ServiceInstallerError.failed(code.map { "\(message) (código \($0))" } ?? message)
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptString(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
