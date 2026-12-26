import BrizzaCore
import Darwin
import Foundation

/// Os apps que mais usam processador e memória. Mede só com a tela Monitor aberta.
@MainActor
final class AppUsageModel: ObservableObject {
    static let interval: Duration = .seconds(3)

    /// Nil até a segunda leitura: o uso de processador é a diferença entre duas.
    @Published private(set) var apps: [AppUsage]?

    /// Acompanha até a tarefa ser cancelada (a tela sair).
    func watch() async {
        var previous: (samples: [ProcessSample], date: Date)?
        while !Task.isCancelled {
            let samples = await Task.detached(priority: .utility) { ProcessReader.samples() }.value
            let now = Date()
            if let previous {
                apps = AppUsageCalculator.usage(
                    from: previous.samples,
                    to: samples,
                    elapsed: now.timeIntervalSince(previous.date)
                )
            }
            previous = (samples, now)
            try? await Task.sleep(for: Self.interval)
        }
    }
}

/// Lê os processos do usuário pela libproc. Os do sistema exigem root e ficam de fora.
enum ProcessReader {
    static func samples() -> [ProcessSample] {
        let capacity = proc_listallpids(nil, 0)
        guard capacity > 0 else { return [] }
        // Folga para processos que abrirem entre as duas chamadas.
        var pids = [pid_t](repeating: 0, count: Int(capacity) + 64)
        let count = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.stride))
        guard count > 0 else { return [] }

        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        // Nos Intel é 1; nos Apple Silicon o tempo não vem em nanossegundos.
        let nanosecondsPerTick = timebase.denom > 0 ? Double(timebase.numer) / Double(timebase.denom) : 1

        return pids.prefix(Int(count)).compactMap { sample(pid: $0, nanosecondsPerTick: nanosecondsPerTick) }
    }

    private static func sample(pid: pid_t, nanosecondsPerTick: Double) -> ProcessSample? {
        guard pid > 0 else { return nil }
        var info = rusage_info_v2()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V2, $0)
            }
        }
        guard result == 0 else { return nil }

        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        guard proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }

        return ProcessSample(
            pid: pid,
            startedAt: info.ri_proc_start_abstime,
            path: String(cString: buffer),
            cpuNanoseconds: UInt64(Double(info.ri_user_time + info.ri_system_time) * nanosecondsPerTick),
            memoryBytes: info.ri_phys_footprint
        )
    }
}
