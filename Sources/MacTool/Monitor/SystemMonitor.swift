import Foundation
import SwiftUI

/// Samples the system while the panel is open (start/stop), so the app costs
/// nothing when it sits idle in the menu bar.
@MainActor
final class SystemMonitor: ObservableObject {
    static let shared = SystemMonitor()

    @Published var cpu: Double = 0
    @Published var cpuHistory: [Double] = Array(repeating: 0, count: 40)
    @Published var memory: Sensors.Memory?
    @Published var disk: Sensors.Disk?
    @Published var diskRead: Double = 0
    @Published var diskWrite: Double = 0
    @Published var netDown: Double = 0
    @Published var netUp: Double = 0
    @Published var netHistory: [Double] = Array(repeating: 0, count: 40)
    @Published var ipv4: String?
    @Published var gpu: Double?
    @Published var battery: Sensors.Battery?
    @Published var temperature: Double?
    @Published var topByCPU: [Sensors.ProcessInfoRow] = []
    @Published var topByMemory: [Sensors.ProcessInfoRow] = []

    let chip = Sensors.chipName()
    let hasBattery = Sensors.battery() != nil

    private var timer: Timer?
    private var lastTicks: Sensors.CPUTicks?
    private var lastNet: (rx: UInt64, tx: UInt64, t: Date)?
    private var lastIO: (r: UInt64, w: UInt64, t: Date)?
    private let worker = DispatchQueue(label: "monitor.worker", qos: .utility)
    private var tick = 0

    func start() {
        guard timer == nil else { return }
        sample()
        timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func sample() {
        tick += 1
        let now = Date()

        // CPU
        if let t = Sensors.cpuTicks() {
            if let l = lastTicks {
                let busy = Double((t.user &- l.user) + (t.system &- l.system) + (t.nice &- l.nice))
                let total = busy + Double(t.idle &- l.idle)
                if total > 0 { cpu = busy / total; push(&cpuHistory, cpu) }
            }
            lastTicks = t
        }

        memory = Sensors.memory()
        disk = Sensors.disk()

        // Network
        let n = Sensors.network()
        ipv4 = n.ipv4
        if let l = lastNet {
            let dt = now.timeIntervalSince(l.t)
            if dt > 0 {
                netDown = Double(Self.delta(n.rx, l.rx)) / dt
                netUp = Double(Self.delta(n.tx, l.tx)) / dt
                push(&netHistory, netDown + netUp)
            }
        }
        lastNet = (n.rx, n.tx, now)

        // Disk I/O
        let io = Sensors.diskIO()
        if let l = lastIO {
            let dt = now.timeIntervalSince(l.t)
            if dt > 0 {
                diskRead = Double(io.read &- l.r) / dt
                diskWrite = Double(io.write &- l.w) / dt
            }
        }
        lastIO = (io.read, io.write, now)

        gpu = Sensors.gpuUtilization()

        // Slower things every other tick, off the main thread.
        if tick % 2 == 1 {
            worker.async {
                let battery = Sensors.battery()
                let temp = Sensors.cpuTemperature()
                let procs = Sensors.topProcesses()
                let byCPU = Array(procs.sorted { $0.cpu > $1.cpu }.prefix(5))
                let byMem = Array(procs.sorted { $0.memory > $1.memory }.prefix(5))
                Task { @MainActor in
                    self.battery = battery
                    self.temperature = temp
                    self.topByCPU = byCPU
                    self.topByMemory = byMem
                }
            }
        }
    }

    /// Interface counters are 32-bit per interface; tolerate wrap or reset.
    private static func delta(_ new: UInt64, _ old: UInt64) -> UInt64 {
        new >= old ? new - old : 0
    }

    private func push(_ arr: inout [Double], _ v: Double) {
        arr.append(v)
        if arr.count > 40 { arr.removeFirst(arr.count - 40) }
    }
}
