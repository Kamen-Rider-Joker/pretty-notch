import Foundation
import IOKit

/// Static hardware facts shown in the footer. Read once at launch.
struct HardwareInfo {
    let chipName: String
    let cpuCoreCount: Int
    let gpuCoreCount: Int?
    let memoryBytes: UInt64

    static func current() -> HardwareInfo {
        let chip = sysctlString("machdep.cpu.brand_string") ?? "Mac"
        let cores =
            sysctlInt("hw.physicalcpu")
            ?? sysctlInt("hw.logicalcpu")
            ?? ProcessInfo.processInfo.processorCount
        return HardwareInfo(
            chipName: chip,
            cpuCoreCount: cores,
            gpuCoreCount: readGPUCoreCount(),
            memoryBytes: ProcessInfo.processInfo.physicalMemory
        )
    }

    /// Apple Silicon exposes the GPU core count on the accelerator node.
    private static func readGPUCoreCount() -> Int? {
        var iterator: io_iterator_t = 0
        guard
            IOServiceGetMatchingServices(
                kIOMainPortDefault,
                IOServiceMatching("IOAccelerator"),
                &iterator
            ) == KERN_SUCCESS
        else { return nil }
        defer { IOObjectRelease(iterator) }

        while true {
            let service = IOIteratorNext(iterator)
            guard service != 0 else { break }
            defer { IOObjectRelease(service) }

            var propertiesRef: Unmanaged<CFMutableDictionary>?
            guard
                IORegistryEntryCreateCFProperties(
                    service,
                    &propertiesRef,
                    kCFAllocatorDefault,
                    0
                ) == KERN_SUCCESS,
                let properties = propertiesRef?.takeRetainedValue() as? [String: Any]
            else {
                continue
            }

            if let number = properties["gpu-core-count"] as? NSNumber {
                return number.intValue
            }
        }
        return nil
    }

    private static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }

        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        return String(cString: buffer)
    }

    private static func sysctlInt(_ name: String) -> Int? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return nil }
        return Int(value)
    }
}
