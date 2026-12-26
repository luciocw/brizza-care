import Foundation

/// Como a bateria estava num dia.
public struct HealthRecord: Codable, Equatable, Identifiable, Sendable {
    public var date: Date
    /// Capacidade máxima em relação à original.
    public var healthPercent: Int
    public var cycleCount: Int?

    public var id: Date { date }

    public init(date: Date, healthPercent: Int, cycleCount: Int?) {
        self.date = date
        self.healthPercent = healthPercent
        self.cycleCount = cycleCount
    }
}

/// Registros em ordem de data, no máximo um por dia.
public struct HealthHistory: Equatable, Sendable {
    /// Cerca de 10 anos.
    public static let limit = 3650

    public private(set) var records: [HealthRecord]

    public init(records: [HealthRecord] = []) {
        self.records = records.sorted { $0.date < $1.date }
    }

    /// Guarda a primeira leitura do dia. Retorna `true` se registrou.
    public mutating func record(_ battery: BatterySnapshot, at date: Date, calendar: Calendar = .current) -> Bool {
        guard let health = battery.healthPercent else { return false }
        if let last = records.last, calendar.isDate(last.date, inSameDayAs: date) || last.date > date { return false }
        records.append(HealthRecord(date: date, healthPercent: health, cycleCount: battery.cycleCount))
        if records.count > Self.limit { records.removeFirst(records.count - Self.limit) }
        return true
    }

    /// O último registro de cada mês, do mais novo para o mais antigo.
    public func monthly(calendar: Calendar = .current) -> [HealthRecord] {
        var result: [HealthRecord] = []
        for record in records.reversed() {
            if let last = result.last, calendar.isDate(last.date, equalTo: record.date, toGranularity: .month) { continue }
            result.append(record)
        }
        return result
    }

    /// Ciclos gastos entre o primeiro e o último registro. Nil se a contagem caiu (bateria trocada).
    public var cyclesSinceStart: Int? {
        guard
            records.count > 1,
            let first = records.first?.cycleCount,
            let last = records.last?.cycleCount,
            last >= first
        else { return nil }
        return last - first
    }
}

/// Histórico salvo em JSON na pasta do app.
public struct HealthHistoryStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    /// Um arquivo ilegível é guardado ao lado, em vez de ser apagado pela próxima gravação.
    public func load() -> HealthHistory {
        guard let data = try? Data(contentsOf: fileURL) else { return HealthHistory() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let records = try? decoder.decode([HealthRecord].self, from: data) { return HealthHistory(records: records) }
        try? FileManager.default.moveItem(at: fileURL, to: fileURL.appendingPathExtension("ilegivel-\(UUID().uuidString)"))
        return HealthHistory()
    }

    public func save(_ history: HealthHistory) throws {
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(history.records).write(to: fileURL, options: .atomic)
    }
}
