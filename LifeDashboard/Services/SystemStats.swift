import SwiftUI
import Darwin

/// Live CPU, memory and disk readings (the telemetry gauges from Jarvis), sampled every two seconds
/// while something on screen is watching.
final class SystemStats: ObservableObject {
    static let shared = SystemStats()

    @Published private(set) var cpu: Double = 0            // 0...1
    @Published private(set) var memory: Double = 0         // 0...1
    @Published private(set) var memoryUsedGB: Double = 0
    @Published private(set) var memoryTotalGB: Double = 0
    @Published private(set) var disk: Double = 0           // 0...1 used
    @Published private(set) var diskFreeGB: Double = 0
    @Published private(set) var diskTotalGB: Double = 0
    @Published private(set) var uptime: TimeInterval = 0
    @Published private(set) var cpuHistory: [Double] = []

    private var timer: Timer?
    private var watchers = 0
    private var previousTicks: (user: Double, system: Double, idle: Double, nice: Double)?

    private init() {}

    func attach() {
        watchers += 1
        guard timer == nil else { return }
        sample()
        let ticker = Timer(timeInterval: 2, repeats: true) { [weak self] _ in
            self?.sample()
        }
        RunLoop.main.add(ticker, forMode: .common)
        timer = ticker
    }

    func detach() {
        watchers = max(0, watchers - 1)
        if watchers == 0 {
            timer?.invalidate()
            timer = nil
        }
    }

    private func sample() {
        if let load = readCPU() {
            cpu = load
            cpuHistory.append(load)
            if cpuHistory.count > 60 { cpuHistory.removeFirst(cpuHistory.count - 60) }
        }
        readMemory()
        readDisk()
        uptime = ProcessInfo.processInfo.systemUptime
    }

    private func readCPU() -> Double? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = (
            user: Double(info.cpu_ticks.0),
            system: Double(info.cpu_ticks.1),
            idle: Double(info.cpu_ticks.2),
            nice: Double(info.cpu_ticks.3)
        )
        defer { previousTicks = ticks }
        guard let previous = previousTicks else { return nil }
        let user = ticks.user - previous.user
        let system = ticks.system - previous.system
        let idle = ticks.idle - previous.idle
        let nice = ticks.nice - previous.nice
        let total = user + system + idle + nice
        guard total > 0 else { return nil }
        return min(1, max(0, (user + system + nice) / total))
    }

    private func readMemory() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(mach_host_self(), HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return }
        let pageSize = Double(vm_kernel_page_size)
        let used = (Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)) * pageSize
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        guard total > 0 else { return }
        memory = min(1, used / total)
        memoryUsedGB = used / 1_073_741_824
        memoryTotalGB = total / 1_073_741_824
    }

    private func readDisk() {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let values = try? home.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = values.volumeTotalCapacity,
              let free = values.volumeAvailableCapacityForImportantUsage,
              total > 0 else { return }
        diskTotalGB = Double(total) / 1_000_000_000
        diskFreeGB = Double(free) / 1_000_000_000
        disk = min(1, max(0, 1 - Double(free) / Double(total)))
    }

    var uptimeText: String {
        let hours = Int(uptime) / 3600
        if hours >= 48 { return "\(hours / 24) days" }
        if hours >= 1 { return "\(hours) h \((Int(uptime) % 3600) / 60) min" }
        return "\(Int(uptime) / 60) min"
    }

    /// A short readout for Joey.
    var summary: String {
        "CPU \(Int((cpu * 100).rounded()))%, memory \(Int((memory * 100).rounded()))% (\(String(format: "%.1f", memoryUsedGB)) of \(String(format: "%.0f", memoryTotalGB)) GB), disk \(String(format: "%.0f", diskFreeGB)) GB free of \(String(format: "%.0f", diskTotalGB)) GB, up \(uptimeText)."
    }
}
