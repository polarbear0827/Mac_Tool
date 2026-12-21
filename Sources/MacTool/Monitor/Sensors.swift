import Darwin
import Foundation
import IOKit
import IOKit.ps

// Low-level readers. Each returns raw counters or values; SystemMonitor turns
// counters into rates.

enum Sensors {
    // MARK: CPU

    struct CPUTicks { var user: UInt64 = 0, system: UInt64 = 0, idle: UInt64 = 0, nice: UInt64 = 0 }

    static func cpuTicks() -> CPUTicks? {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        return CPUTicks(
            user: UInt64(info.cpu_ticks.0),
            system: UInt64(info.cpu_ticks.1),
            idle: UInt64(info.cpu_ticks.2),
            nice: UInt64(info.cpu_ticks.3)
        )
    }

    // MARK: Memory

    struct Memory { var used: Double; var total: Double; var compressed: Double; var wired: Double }

    static func memory() -> Memory? {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        let page = Double(vm_kernel_page_size)
        // Same definition as Activity Monitor's "Memory Used":
        // app memory (internal - purgeable) + wired + compressed.
        let app = Double(stats.internal_page_count) - Double(stats.purgeable_count)
        let wired = Double(stats.wire_count)
        let compressed = Double(stats.compressor_page_count)
        return Memory(
            used: (app + wired + compressed) * page,
            total: Double(ProcessInfo.processInfo.physicalMemory),
            compressed: compressed * page,
            wired: wired * page
        )
    }

    // MARK: Disk

    struct Disk { var total: Double; var available: Double }

    static func disk() -> Disk? {
        let url = URL(fileURLWithPath: "/")
        guard let v = try? url.resourceValues(forKeys: [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]),
              let total = v.volumeTotalCapacity else { return nil }
        let avail = v.volumeAvailableCapacityForImportantUsage ?? 0
        return Disk(total: Double(total), available: Double(avail))
    }

    /// Cumulative bytes read / written by all block storage drivers.
    static func diskIO() -> (read: UInt64, write: UInt64) {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOBlockStorageDriver"), &iterator) == KERN_SUCCESS else { return (0, 0) }
        defer { IOObjectRelease(iterator) }
        var r: UInt64 = 0, w: UInt64 = 0
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            if let props = property(entry, "Statistics") as? [String: Any] {
                r &+= (props["Bytes (Read)"] as? NSNumber)?.uint64Value ?? 0
                w &+= (props["Bytes (Write)"] as? NSNumber)?.uint64Value ?? 0
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return (r, w)
    }

    // MARK: Network

    struct NetCounters { var rx: UInt64; var tx: UInt64; var ipv4: String? }

    /// Sums physical interfaces (en*). 32-bit counters wrap; SystemMonitor handles it.
    static func network() -> NetCounters {
        var rx: UInt64 = 0, tx: UInt64 = 0
        var ip: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return NetCounters(rx: 0, tx: 0, ipv4: nil) }
        defer { freeifaddrs(ifaddr) }
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let p = ptr {
            let name = String(cString: p.pointee.ifa_name)
            if name.hasPrefix("en"), let addr = p.pointee.ifa_addr {
                let flags = Int32(p.pointee.ifa_flags)
                let up = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
                if addr.pointee.sa_family == UInt8(AF_LINK), let data = p.pointee.ifa_data {
                    let d = data.assumingMemoryBound(to: if_data.self).pointee
                    rx &+= UInt64(d.ifi_ibytes)
                    tx &+= UInt64(d.ifi_obytes)
                } else if addr.pointee.sa_family == UInt8(AF_INET), up, ip == nil {
                    var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                    if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                        ip = String(cString: host)
                    }
                }
            }
            ptr = p.pointee.ifa_next
        }
        return NetCounters(rx: rx, tx: tx, ipv4: ip)
    }

    // MARK: GPU

    static func gpuUtilization() -> Double? {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(iterator) }
        var best: Double?
        var entry = IOIteratorNext(iterator)
        while entry != 0 {
            if let stats = property(entry, "PerformanceStatistics") as? [String: Any],
               let util = (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best ?? 0, util / 100)
            }
            IOObjectRelease(entry)
            entry = IOIteratorNext(iterator)
        }
        return best
    }

    // MARK: Battery

    struct Battery {
        var percent: Double
        var charging: Bool
        var onAC: Bool
        var health: Double?
        var cycles: Int?
        var minutesRemaining: Int?
    }

    static func battery() -> Battery? {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for ps in list {
            guard let desc = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  (desc[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType else { continue }
            let cur = (desc[kIOPSCurrentCapacityKey] as? Int) ?? 0
            let max = (desc[kIOPSMaxCapacityKey] as? Int) ?? 100
            let charging = (desc[kIOPSIsChargingKey] as? Bool) ?? false
            let onAC = (desc[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            var minutes: Int?
            if let t = desc[charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int, t > 0 { minutes = t }
            var b = Battery(percent: Double(cur) / Double(Swift.max(max, 1)), charging: charging, onAC: onAC, minutesRemaining: minutes)

            let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSmartBattery"))
            if service != 0 {
                defer { IOObjectRelease(service) }
                b.cycles = (property(service, "CycleCount") as? NSNumber)?.intValue
                // Newer Macs keep the mAh figures inside "BatteryData"; older ones at top level.
                let data = property(service, "BatteryData") as? [String: Any] ?? [:]
                func num(_ key: String) -> Double? {
                    (property(service, key) as? NSNumber)?.doubleValue ?? (data[key] as? NSNumber)?.doubleValue
                }
                let design = num("DesignCapacity")
                // Apple Silicon reports mAh in AppleRawMaxCapacity; Intel in MaxCapacity.
                let rawMax = num("AppleRawMaxCapacity") ?? num("MaxCapacity")
                if let d = design, let m = rawMax, d > 0, m > 100 { b.health = min(m / d, 1) }
            }
            return b
        }
        return nil
    }

    // MARK: Temperature (Apple Silicon HID sensors)

    private typealias CreateFn = @convention(c) (CFAllocator?) -> UnsafeMutableRawPointer?
    private typealias SetMatchingFn = @convention(c) (UnsafeMutableRawPointer, UnsafeRawPointer) -> Int32
    private typealias CopyServicesFn = @convention(c) (UnsafeMutableRawPointer) -> UnsafeRawPointer?
    private typealias CopyPropertyFn = @convention(c) (UnsafeRawPointer, UnsafeRawPointer) -> UnsafeRawPointer?
    private typealias CopyEventFn = @convention(c) (UnsafeRawPointer, Int64, Int32, Int64) -> UnsafeRawPointer?
    private typealias GetFloatFn = @convention(c) (UnsafeRawPointer, Int32) -> Double

    private struct HID {
        let client: UnsafeMutableRawPointer
        let copyServices: CopyServicesFn
        let copyProperty: CopyPropertyFn
        let copyEvent: CopyEventFn
        let getFloat: GetFloatFn
    }

    private static let hid: HID? = {
        guard let h = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW),
              let create = dlsym(h, "IOHIDEventSystemClientCreate"),
              let setMatching = dlsym(h, "IOHIDEventSystemClientSetMatching"),
              let copyServices = dlsym(h, "IOHIDEventSystemClientCopyServices"),
              let copyProperty = dlsym(h, "IOHIDServiceClientCopyProperty"),
              let copyEvent = dlsym(h, "IOHIDServiceClientCopyEvent"),
              let getFloat = dlsym(h, "IOHIDEventGetFloatValue")
        else { return nil }
        guard let client = unsafeBitCast(create, to: CreateFn.self)(kCFAllocatorDefault) else { return nil }
        let matching = ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary
        _ = unsafeBitCast(setMatching, to: SetMatchingFn.self)(client, Unmanaged.passUnretained(matching).toOpaque())
        return HID(
            client: client,
            copyServices: unsafeBitCast(copyServices, to: CopyServicesFn.self),
            copyProperty: unsafeBitCast(copyProperty, to: CopyPropertyFn.self),
            copyEvent: unsafeBitCast(copyEvent, to: CopyEventFn.self),
            getFloat: unsafeBitCast(getFloat, to: GetFloatFn.self)
        )
    }()

    /// All temperature sensors as (name, °C).
    static func temperatureSensors() -> [(String, Double)] {
        guard let hid else { return [] }
        guard let servicesPtr = hid.copyServices(hid.client) else { return [] }
        let services = Unmanaged<CFArray>.fromOpaque(servicesPtr).takeRetainedValue()
        let productKey = "Product" as CFString
        let kTemperature: Int64 = 15
        let field = Int32(15 << 16)
        var out: [(String, Double)] = []
        for i in 0..<CFArrayGetCount(services) {
            guard let svc = CFArrayGetValueAtIndex(services, i) else { continue }
            var name = "?"
            if let p = hid.copyProperty(svc, Unmanaged.passUnretained(productKey).toOpaque()) {
                let obj = Unmanaged<AnyObject>.fromOpaque(p).takeRetainedValue()
                if let s = obj as? String { name = s }
            }
            guard let ev = hid.copyEvent(svc, kTemperature, 0, 0) else { continue }
            let value = hid.getFloat(ev, field)
            Unmanaged<AnyObject>.fromOpaque(ev).release()
            if value > 5 && value < 130 { out.append((name, value)) }
        }
        return out
    }

    /// Representative CPU/SoC temperature in °C, or nil when unavailable (e.g. Intel Macs).
    static func cpuTemperature() -> Double? {
        let all = temperatureSensors()
        guard !all.isEmpty else { return nil }
        func avg(_ xs: [(String, Double)]) -> Double? { xs.isEmpty ? nil : xs.map(\.1).reduce(0, +) / Double(xs.count) }
        let die = all.filter { $0.0.localizedCaseInsensitiveContains("tdie") }
        if let v = die.map(\.1).max() { return v }
        let mtr = all.filter { $0.0.contains("MTR") && ($0.0.contains("ACC") || $0.0.contains("SOC")) }
        if let v = mtr.map(\.1).max() { return v }
        return avg(all.filter { !$0.0.localizedCaseInsensitiveContains("batt") && !$0.0.localizedCaseInsensitiveContains("NAND") })
    }

    // MARK: Processes

    struct ProcessInfoRow: Identifiable { let id: Int32; let name: String; let cpu: Double; let memory: Double }

    static func topProcesses() -> [ProcessInfoRow] {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/ps")
        p.arguments = ["-Aceo", "pid=,pcpu=,rss=,comm="]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return [] }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard let text = String(data: data, encoding: .utf8) else { return [] }
        var rows: [ProcessInfoRow] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard parts.count == 4, let pid = Int32(parts[0]), let cpu = Double(parts[1]), let rss = Double(parts[2]) else { continue }
            rows.append(ProcessInfoRow(id: pid, name: String(parts[3]), cpu: cpu, memory: rss * 1024))
        }
        return rows
    }

    // MARK: Machine

    static func modelName() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("hw.model", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    static func chipName() -> String {
        var size = 0
        sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0)
        var buf = [CChar](repeating: 0, count: max(size, 1))
        sysctlbyname("machdep.cpu.brand_string", &buf, &size, nil, 0)
        return String(cString: buf)
    }

    // MARK: Helpers

    static func property(_ entry: io_registry_entry_t, _ key: String) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }
}
