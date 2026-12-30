import Foundation
import IOKit
import RemoteCore

/// Per authenticated stream. Meter requests cannot outpace the normal ping interval by much.
actor SystemSampler {
    private var baseline: CPUTicks?
    private var lastSample: ContinuousClock.Instant?

    init?(enabled: Bool, stream: StreamRequest) {
        guard enabled, stream.wantsSystemActivity == true else { return nil }
        baseline = CPUTicks.read()
    }

    func sample() -> SystemSample? {
        let now = ContinuousClock.now
        if let lastSample, lastSample.duration(to: now) < .milliseconds(1500) { return nil }
        lastSample = now
        let ticks = CPUTicks.read()
        let cpu = baseline.flatMap { start in ticks.flatMap { $0.load(since: start) } }
        baseline = ticks
        let process = ProcessInfo.processInfo
        let thermal: SystemSample.Thermal = switch process.thermalState {
        case .nominal: .nominal
        case .fair: .fair
        case .serious: .serious
        case .critical: .critical
        @unknown default: .unknown
        }
        let battery = Battery.read()
        return SystemSample(cpuPercent: cpu, memoryUsed: Self.usedMemory(total: process.physicalMemory),
                            memoryTotal: process.physicalMemory, thermal: thermal,
                            batteryCelsius: battery.celsius, watts: battery.watts,
                            batteryPercent: battery.percent, externalPower: battery.external)
    }

    private static func usedMemory(total: UInt64) -> UInt64? {
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        // Anonymous pages excluding purgeable memory, plus wired and physically compressed pages.
        let anonymous = max(0, Int64(vm.internal_page_count) - Int64(vm.purgeable_count))
        let pages = UInt64(anonymous) + UInt64(vm.wire_count) + UInt64(vm.compressor_page_count)
        return min(total, pages * UInt64(getpagesize()))
    }
}

struct CPUTicks {
    let user, system, idle, nice: UInt32

    static func read() -> Self? {
        var info = host_cpu_load_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        let ticks = info.cpu_ticks
        return CPUTicks(user: ticks.0, system: ticks.1, idle: ticks.2, nice: ticks.3)
    }

    func load(since old: Self) -> Double? {
        let busy = UInt64(user &- old.user) + UInt64(system &- old.system) + UInt64(nice &- old.nice)
        let total = busy + UInt64(idle &- old.idle)
        return total == 0 ? nil : 100 * Double(busy) / Double(total)
    }
}

/// These registry properties vary by model and OS. Never substitute adapter capacity for load
/// or use the battery temperature as a processor temperature.
private struct Battery {
    var celsius: Double?
    var watts: Double?
    var percent: Int?
    var external: Bool?

    static func read() -> Battery {
        var reading = Battery()
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
        guard service != IO_OBJECT_NULL else { return reading }
        defer { IOObjectRelease(service) }
        func property(_ key: String, on entry: io_registry_entry_t = service) -> Any? {
            IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        reading.external = property("ExternalConnected") as? Bool
        if let current = property("CurrentCapacity") as? Double, let max = property("MaxCapacity") as? Double,
           max > 0, (0...max).contains(current) {
            reading.percent = Int((100 * current / max).rounded())
        }
        if let telemetry = property("PowerTelemetryData") as? [String: Any],
           let load = telemetry["SystemLoad"] as? Double, (0...3_000_000).contains(load) {
            reading.watts = load / 1000
        }
        var value = property("Temperature") as? Double
        if value == nil {
            let pack = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBatteryPack"))
            if pack != IO_OBJECT_NULL {
                defer { IOObjectRelease(pack) }
                let data = property("BatteryData", on: pack) as? [String: Any]
                value = data?["Temperature"] as? Double
            }
        }
        if let value, value != 0, (-4000...12000).contains(value) { reading.celsius = value / 100 }
        return reading
    }
}
