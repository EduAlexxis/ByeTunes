import Foundation
import Network

enum NetworkPathInfo {
    private static let monitor: NWPathMonitor = {
        let monitor = NWPathMonitor()
        monitor.start(queue: DispatchQueue(label: "NetworkPathInfo"))
        return monitor
    }()

    static func summary() -> String {
        let path = monitor.currentPath
        let status: String
        switch path.status {
        case .satisfied: status = "satisfied"
        case .unsatisfied: status = "unsatisfied"
        case .requiresConnection: status = "requiresConnection"
        @unknown default: status = "unknown"
        }
        let interfaces = path.availableInterfaces.map { "\($0.name):\(label(for: $0.type))" }.joined(separator: ",")
        return "status=\(status) wifi=\(path.usesInterfaceType(.wifi)) cellular=\(path.usesInterfaceType(.cellular)) other=\(path.usesInterfaceType(.other)) expensive=\(path.isExpensive) interfaces=[\(interfaces)]"
    }

    private static func label(for type: NWInterface.InterfaceType) -> String {
        switch type {
        case .wifi: return "wifi"
        case .cellular: return "cellular"
        case .wiredEthernet: return "wired"
        case .loopback: return "loopback"
        case .other: return "other"
        @unknown default: return "unknown"
        }
    }
}
