import Darwin
import Foundation

/// The Mac's primary LAN IPv4 address.
///
/// Resolved with a single `getifaddrs` syscall instead of spawning `ipconfig`
/// or a shell, so it is cheap enough to refresh on the monitor queue.
enum LocalNetwork {
    /// An interface that currently holds a usable IPv4 address.
    struct Address: Equatable {
        let ipv4: String
        let interfaceName: String
    }

    /// Returns the address macOS would use for ordinary LAN traffic.
    ///
    /// Interfaces are ranked rather than taken in enumeration order: `en*`
    /// (Wi-Fi or Ethernet) first, then bridges, then miscellaneous links, and VPN
    /// tunnels last so an active tunnel never hides the address of the local
    /// network.
    static func primaryIPv4() -> Address? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }

        var best: (rank: Int, address: Address)?
        var cursor: UnsafeMutablePointer<ifaddrs>? = head

        while let entry = cursor {
            cursor = entry.pointee.ifa_next

            guard let socketAddress = entry.pointee.ifa_addr,
                socketAddress.pointee.sa_family == UInt8(AF_INET)
            else { continue }

            let flags = Int32(entry.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }

            let name = String(cString: entry.pointee.ifa_name)
            guard let rank = rank(forInterface: name) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard
                getnameinfo(
                    socketAddress,
                    socklen_t(socketAddress.pointee.sa_len),
                    &host,
                    socklen_t(host.count),
                    nil,
                    0,
                    NI_NUMERICHOST
                ) == 0
            else { continue }

            let ipv4 = String(cString: host)
            // 169.254/16 is the self-assigned fallback used before DHCP answers.
            guard !ipv4.isEmpty, !ipv4.hasPrefix("169.254.") else { continue }

            if let best, (best.rank, best.address.interfaceName) <= (rank, name) { continue }
            best = (rank, Address(ipv4: ipv4, interfaceName: name))
        }

        return best?.address
    }

    /// Lower ranks win; the interface name breaks ties so `en0` beats `en1`.
    private static func rank(forInterface name: String) -> Int? {
        if name.hasPrefix("en") { return 0 }
        if name.hasPrefix("bridge") { return 1 }
        if name.hasPrefix("utun") || name.hasPrefix("ipsec") { return 3 }

        // AirDrop, low-latency Wi-Fi, hotspot and tunnel pseudo-interfaces never
        // hold the address a user would type on another machine.
        let excluded = ["awdl", "llw", "anpi", "ap", "gif", "stf"]
        if excluded.contains(where: { name.hasPrefix($0) }) { return nil }
        return 2
    }
}

/// Throttles address lookups to the cadence that matters: networks change far
/// less often than the monitor ticks.
struct LocalNetworkSampler {
    private static let refreshInterval: TimeInterval = 5

    private var cached: LocalNetwork.Address?
    private var lastRefresh: Date?

    mutating func sample(now: Date = Date()) -> LocalNetwork.Address? {
        if let lastRefresh, now.timeIntervalSince(lastRefresh) < Self.refreshInterval {
            return cached
        }
        lastRefresh = now
        cached = LocalNetwork.primaryIPv4()
        return cached
    }
}

/// Download throughput from the link-layer byte counters.
///
/// `getifaddrs` exposes 32-bit counters that wrap every few gigabytes, so the
/// sampler keeps the previous reading and subtracts with wrapping arithmetic; any
/// interval short enough to matter sees far less than 4 GB.
struct NetworkThroughputSampler {
    private var previous: (bytes: UInt32, at: Date)?

    /// Bytes per second received since the last call, or nil until a baseline exists.
    mutating func sample() -> Double? {
        guard let current = Self.receivedBytes() else { return nil }
        let now = Date()
        defer { previous = (current, now) }

        guard let previous else { return nil }
        let elapsed = now.timeIntervalSince(previous.at)
        guard elapsed > 0.2 else { return nil }

        let delta = current &- previous.bytes
        return Double(delta) / elapsed
    }

    private static func receivedBytes() -> UInt32? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let head else { return nil }
        defer { freeifaddrs(head) }

        var total: UInt32 = 0
        var cursor: UnsafeMutablePointer<ifaddrs>? = head
        while let entry = cursor {
            cursor = entry.pointee.ifa_next

            guard let address = entry.pointee.ifa_addr,
                address.pointee.sa_family == UInt8(AF_LINK),
                let data = entry.pointee.ifa_data
            else { continue }

            let name = String(cString: entry.pointee.ifa_name)
            // Loopback traffic is not download; counting it would double every request.
            guard !name.hasPrefix("lo") else { continue }

            let stats = data.assumingMemoryBound(to: if_data.self).pointee
            total &+= stats.ifi_ibytes
        }
        return total
    }
}
