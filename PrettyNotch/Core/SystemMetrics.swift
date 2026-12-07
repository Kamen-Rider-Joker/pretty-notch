import Foundation

/// One immutable sample from the system monitor.
struct SystemMetrics: Equatable {
    var cpuUsage: Double?
    var gpuUsage: Double?
    var memoryUsage: Double?
    var memoryUsedBytes: UInt64
    var memoryTotalBytes: UInt64
    var updatedAt: Date

    static func placeholder(memoryTotalBytes: UInt64) -> SystemMetrics {
        SystemMetrics(
            cpuUsage: nil,
            gpuUsage: nil,
            memoryUsage: nil,
            memoryUsedBytes: 0,
            memoryTotalBytes: memoryTotalBytes,
            updatedAt: Date()
        )
    }

    var memoryUsedText: String {
        ByteCountFormatter.string(fromByteCount: Int64(memoryUsedBytes), countStyle: .memory)
    }

    var memoryTotalText: String {
        ByteCountFormatter.string(fromByteCount: Int64(memoryTotalBytes), countStyle: .memory)
    }
}
