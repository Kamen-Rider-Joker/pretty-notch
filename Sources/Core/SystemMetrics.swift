import Foundation

/// One immutable sample from the system monitor.
struct SystemMetrics: Equatable {
    var cpuUsage: Double?
    var gpuUsage: Double?
    var memoryUsage: Double?
    var memoryUsedBytes: UInt64
    var memoryTotalBytes: UInt64
    var localNetwork: LocalNetwork.Address?
    /// Bytes per second received, averaged over the last sampling interval.
    var downloadBytesPerSecond: Double?
    var updatedAt: Date

    static func placeholder(memoryTotalBytes: UInt64) -> SystemMetrics {
        SystemMetrics(
            cpuUsage: nil,
            gpuUsage: nil,
            memoryUsage: nil,
            memoryUsedBytes: 0,
            memoryTotalBytes: memoryTotalBytes,
            localNetwork: nil,
            downloadBytesPerSecond: nil,
            updatedAt: Date()
        )
    }

    /// Compact labels for the metric card, e.g. "30.4 GB / 48 GB".
    var memoryUsedShortText: String {
        String(format: "%.1f GB", Double(memoryUsedBytes) / 1_073_741_824)
    }

    var memoryTotalShortText: String {
        String(format: "%.0f GB", Double(memoryTotalBytes) / 1_073_741_824)
    }
}
