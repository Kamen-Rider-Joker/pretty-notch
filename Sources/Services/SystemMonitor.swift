import AppKit
import Foundation
import IOKit

/// Samples CPU, GPU, and unified memory on a private utility queue.
///
/// Design goals:
/// - One timer, no per-frame polling.
/// - Mach host statistics for CPU and memory (microseconds, no process spawn).
/// - IOKit properties for GPU utilization (no Metal command submission).
/// - Coalesced main-queue delivery, so SwiftUI updates at most once per interval.
final class SystemMonitor {
    /// Called on the main queue with a complete snapshot.
    var onSample: ((SystemMetrics) -> Void)?

    private let queue = DispatchQueue(label: "com.yong.prettynotch.system-monitor", qos: .utility)
    private let memoryTotalBytes = ProcessInfo.processInfo.physicalMemory
    private var timer: DispatchSourceTimer?
    private var interval: TimeInterval = 2
    private var isRunning = false
    private var cpuSampler = CPUUsageSampler()
    private var gpuSampler = GPUUsageSampler()
    private var networkSampler = LocalNetworkSampler()
    private var throughputSampler = NetworkThroughputSampler()
    private var powerObservers: [NSObjectProtocol] = []
    private var isPausedForSleep = false

    func start(interval: TimeInterval) {
        let clamped = max(0.5, interval)
        installPowerObservers()
        queue.async { [weak self] in
            guard let self else { return }
            self.interval = clamped
            self.startLocked()
        }
    }

    /// A sleeping display or a sleeping Mac does not need fresh CPU numbers, and
    /// a repeating timer would keep the process (and the CPU) awake for them.
    private func installPowerObservers() {
        guard powerObservers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let sleepNames: [NSNotification.Name] = [
            NSWorkspace.screensDidSleepNotification,
            NSWorkspace.willSleepNotification,
        ]
        let wakeNames: [NSNotification.Name] = [
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.didWakeNotification,
        ]

        for name in sleepNames {
            let observer = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { self?.pauseForSleep() }
            }
            powerObservers.append(observer)
        }
        for name in wakeNames {
            let observer = center.addObserver(forName: name, object: nil, queue: nil) { [weak self] _ in
                self?.queue.async { self?.resumeFromSleep() }
            }
            powerObservers.append(observer)
        }
    }

    private func pauseForSleep() {
        guard isRunning, !isPausedForSleep else { return }
        isPausedForSleep = true
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil
    }

    private func resumeFromSleep() {
        guard isPausedForSleep else { return }
        isPausedForSleep = false
        startLocked()
    }

    func setInterval(_ interval: TimeInterval) {
        let clamped = max(0.5, interval)
        queue.async { [weak self] in
            guard let self, self.isRunning, abs(self.interval - clamped) > 0.01 else { return }
            self.interval = clamped
            self.startLocked()
        }
    }

    func stop() {
        for observer in powerObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        powerObservers.removeAll()

        queue.async { [weak self] in
            self?.timer?.setEventHandler {}
            self?.timer?.cancel()
            self?.timer = nil
            self?.isRunning = false
        }
    }

    // MARK: - Private

    private func startLocked() {
        timer?.setEventHandler {}
        timer?.cancel()
        timer = nil

        isRunning = true
        // Establish a CPU baseline immediately; the first delivered sample then covers
        // a short, useful window instead of showing a dash for a full interval.
        _ = cpuSampler.sample()

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(
            deadline: .now() + 0.25,
            repeating: interval,
            leeway: .milliseconds(150)
        )
        timer.setEventHandler { [weak self] in
            self?.collect()
        }
        timer.resume()
        self.timer = timer
    }

    private func collect() {
        let cpu = cpuSampler.sample()
        let gpu = gpuSampler.sample()
        let memory = MemorySampler.sample(totalBytes: memoryTotalBytes)
        let network = networkSampler.sample()
        let download = throughputSampler.sample()

        let snapshot = SystemMetrics(
            cpuUsage: cpu,
            gpuUsage: gpu,
            memoryUsage: memory?.usage,
            memoryUsedBytes: memory?.used ?? 0,
            memoryTotalBytes: memoryTotalBytes,
            localNetwork: network,
            downloadBytesPerSecond: download,
            updatedAt: Date()
        )

        DispatchQueue.main.async { [weak self] in
            self?.onSample?(snapshot)
        }
    }
}

// MARK: - CPU

/// Computes CPU load from deltas of the Mach host tick counters.
private struct CPUUsageSampler {
    private var previousTicks: [UInt32]?

    mutating func sample() -> Double? {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(
            MemoryLayout<host_cpu_load_info_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics(host, HOST_CPU_LOAD_INFO, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        let ticks = [load.cpu_ticks.0, load.cpu_ticks.1, load.cpu_ticks.2, load.cpu_ticks.3]
        defer { previousTicks = ticks }
        guard let previous = previousTicks else { return nil }

        let deltas = zip(ticks, previous).map { current, old in current &- old }
        let total = deltas.reduce(0.0) { $0 + Double($1) }
        guard total > 0 else { return nil }

        // Index 2 is CPU_STATE_IDLE in host_cpu_load_info.
        let idle = Double(deltas[2])
        return min(100, max(0, (total - idle) / total * 100))
    }
}

// MARK: - GPU

/// Reads the accelerator's published utilization counters without involving Metal.
///
/// The accelerator service is discovered once and cached: matching the IORegistry
/// and copying the whole property dictionary on every tick was the most expensive
/// part of a sample. Only `PerformanceStatistics` is fetched from then on.
private final class GPUUsageSampler {
    private var service: io_service_t = 0

    deinit {
        releaseService()
    }

    func sample() -> Double? {
        if service == 0 {
            service = Self.firstAccelerator()
        }
        guard service != 0 else { return nil }

        let statistics =
            IORegistryEntryCreateCFProperty(
                service,
                "PerformanceStatistics" as CFString,
                kCFAllocatorDefault,
                0
            )?.takeRetainedValue() as? [String: Any]

        guard let statistics else {
            // The GPU was replaced or the service went away; rediscover next tick.
            releaseService()
            return nil
        }

        let keys = ["Device Utilization %", "GPU Utilization %", "Renderer Utilization %"]
        for key in keys {
            if let number = statistics[key] as? NSNumber {
                return min(100, max(0, number.doubleValue))
            }
        }
        return nil
    }

    private func releaseService() {
        guard service != 0 else { return }
        IOObjectRelease(service)
        service = 0
    }

    private static func firstAccelerator() -> io_service_t {
        var iterator: io_iterator_t = 0
        let matchResult = IOServiceGetMatchingServices(
            kIOMainPortDefault,
            IOServiceMatching("IOAccelerator"),
            &iterator
        )
        guard matchResult == KERN_SUCCESS else { return 0 }
        defer { IOObjectRelease(iterator) }
        return IOIteratorNext(iterator)
    }
}

// MARK: - Memory

private enum MemorySampler {
    struct Result {
        let usage: Double
        let used: UInt64
    }

    static func sample(totalBytes: UInt64) -> Result? {
        var statistics = vm_statistics64()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }

        let result = withUnsafeMutablePointer(to: &statistics) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                host_statistics64(host, HOST_VM_INFO64, rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }

        // Approximates Activity Monitor's "Memory Used": active + wired + compressed.
        // Inactive and file-backed pages are reclaimable and intentionally excluded.
        let usedPages =
            UInt64(statistics.active_count)
            + UInt64(statistics.wire_count)
            + UInt64(statistics.compressor_page_count)
        let used = min(totalBytes, usedPages * UInt64(vm_kernel_page_size))
        guard totalBytes > 0 else { return nil }

        return Result(usage: Double(used) / Double(totalBytes) * 100, used: used)
    }
}
