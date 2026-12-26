import Foundation

/// Leitura de um processo num instante.
public struct ProcessSample: Equatable, Sendable {
    public let pid: Int32
    /// Quando o processo começou. Junto com o pid, identifica o processo mesmo se o número for reusado.
    public let startedAt: UInt64
    public let path: String
    /// Tempo de processador usado desde o começo.
    public let cpuNanoseconds: UInt64
    public let memoryBytes: UInt64

    public init(pid: Int32, startedAt: UInt64, path: String, cpuNanoseconds: UInt64, memoryBytes: UInt64) {
        self.pid = pid
        self.startedAt = startedAt
        self.path = path
        self.cpuNanoseconds = cpuNanoseconds
        self.memoryBytes = memoryBytes
    }
}

/// Quanto um app está usando, somando todos os processos dele.
public struct AppUsage: Equatable, Identifiable, Sendable {
    /// Caminho do app, ou do programa quando ele não faz parte de um app.
    public let id: String
    public let name: String
    /// Na escala do Monitor de Atividade: 100 = um núcleo inteiro.
    public let cpuPercent: Double
    public let memoryBytes: UInt64

    public init(id: String, name: String, cpuPercent: Double, memoryBytes: UInt64) {
        self.id = id
        self.name = name
        self.cpuPercent = cpuPercent
        self.memoryBytes = memoryBytes
    }
}

public enum AppUsageCalculator {
    /// Compara duas leituras. Processos novos contam na memória, mas ainda não no processador.
    public static func usage(from previous: [ProcessSample], to current: [ProcessSample], elapsed: TimeInterval) -> [AppUsage] {
        guard elapsed > 0 else { return [] }
        struct Key: Hashable {
            let pid: Int32
            let startedAt: UInt64
        }
        let before = Dictionary(
            previous.map { (Key(pid: $0.pid, startedAt: $0.startedAt), $0.cpuNanoseconds) },
            uniquingKeysWith: { first, _ in first }
        )
        var totals: [String: (cpu: Double, memory: UInt64)] = [:]
        for sample in current {
            let old = before[Key(pid: sample.pid, startedAt: sample.startedAt)] ?? sample.cpuNanoseconds
            let used = sample.cpuNanoseconds > old ? sample.cpuNanoseconds - old : 0
            let id = owner(of: sample.path)
            let total = totals[id] ?? (0, 0)
            totals[id] = (total.cpu + Double(used) / (elapsed * 1_000_000_000) * 100, total.memory + sample.memoryBytes)
        }
        return totals.map { id, total in
            AppUsage(id: id, name: displayName(of: id), cpuPercent: total.cpu, memoryBytes: total.memory)
        }
    }

    public static func topByCPU(_ apps: [AppUsage], count: Int = 5) -> [AppUsage] {
        // Abaixo de 0,1% é ruído.
        Array(apps.filter { $0.cpuPercent >= 0.1 }.sorted { ($0.cpuPercent, $1.name) > ($1.cpuPercent, $0.name) }.prefix(count))
    }

    public static func topByMemory(_ apps: [AppUsage], count: Int = 5) -> [AppUsage] {
        Array(apps.sorted { ($0.memoryBytes, $1.name) > ($1.memoryBytes, $0.name) }.prefix(count))
    }

    /// O app mais externo do caminho: os processos auxiliares do Chrome contam como Chrome.
    static func owner(of path: String) -> String {
        var current = ""
        for component in path.split(separator: "/") {
            current += "/" + component
            if component.hasSuffix(".app") { return current }
        }
        return path
    }

    static func displayName(of id: String) -> String {
        let name = id.split(separator: "/").last.map(String.init) ?? id
        if name.hasSuffix(".app") { return String(name.dropLast(4)) }
        // O Safari e outros apps abrem as páginas em processos do sistema.
        if name.hasPrefix("com.apple.WebKit") { return "Páginas da web (Safari e outros)" }
        return name
    }
}
