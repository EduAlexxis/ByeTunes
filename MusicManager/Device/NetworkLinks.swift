import Foundation
import Darwin

struct NetworkLinks: Equatable {
    let wifi: Bool
    let mobileData: Bool

    var mobileDataOnly: Bool { mobileData && !wifi }

    var summary: String {
        "Wi-Fi \(wifi ? "on" : "off"), mobile data \(mobileData ? "on" : "off")"
    }

    static func current() -> NetworkLinks {
        var wifi = false
        var mobileData = false
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else {
            return NetworkLinks(wifi: false, mobileData: false)
        }
        defer { freeifaddrs(ifaddr) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_RUNNING != 0, let address = current.pointee.ifa_addr else { continue }
            let name = String(cString: current.pointee.ifa_name)
            let family = Int32(address.pointee.sa_family)
            if name == "en0", family == AF_INET { wifi = true }
            guard name.hasPrefix("pdp_ip") else { continue }
            if family == AF_INET {
                mobileData = true
            } else if family == AF_INET6, let host = numericHost(address), !host.lowercased().hasPrefix("fe80") {
                mobileData = true
            }
        }
        return NetworkLinks(wifi: wifi, mobileData: mobileData)
    }

    static func loopbackTunnelUp(deviceHost: String) -> Bool {
        let prefix = deviceHost.split(separator: ".").prefix(2).joined(separator: ".") + "."
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return false }
        defer { freeifaddrs(ifaddr) }
        var pointer: UnsafeMutablePointer<ifaddrs>? = first
        while let current = pointer {
            defer { pointer = current.pointee.ifa_next }
            guard let address = current.pointee.ifa_addr, Int32(address.pointee.sa_family) == AF_INET else { continue }
            let name = String(cString: current.pointee.ifa_name)
            guard name.hasPrefix("utun"), let host = numericHost(address) else { continue }
            if host.hasPrefix(prefix) { return true }
        }
        return false
    }

    private static func numericHost(_ address: UnsafeMutablePointer<sockaddr>) -> String? {
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        guard getnameinfo(address, socklen_t(address.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { return nil }
        return String(cString: host)
    }
}
