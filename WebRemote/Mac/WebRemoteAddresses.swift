#if os(macOS)
import Darwin
import Foundation
import Network
import SystemConfiguration

/// Refresh these addresses when the booth Mac changes networks.
struct WebRemoteAddresses {
    private struct Interface {
        let address: Data
        let mask: Data
        let host: String
        let name: String
    }

    private let interfaces: [Interface]
    private let localName: String?

    init() {
        localName = (SCDynamicStoreCopyLocalHostName(nil) as String?).map { $0 + ".local" }
        var result: [Interface] = []
        var head: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&head) == 0, let head {
            defer { freeifaddrs(head) }
            var cursor: UnsafeMutablePointer<ifaddrs>? = head
            while let current = cursor {
                cursor = current.pointee.ifa_next
                let entry = current.pointee
                guard entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_RUNNING) != 0,
                      entry.ifa_flags & UInt32(IFF_LOOPBACK | IFF_POINTOPOINT) == 0,
                      let addr = entry.ifa_addr, let netmask = entry.ifa_netmask,
                      let address = Self.octets(addr), let mask = Self.octets(netmask),
                      address.count == mask.count else { continue }
                if address.count == 16, address[0] == 0xfe, address[1] & 0xc0 == 0x80 { continue }
                let name = address.count == 4 ? IPv4Address(address)?.debugDescription : IPv6Address(address)?.debugDescription
                if let name { result.append(Interface(address: address, mask: mask, host: name, name: String(cString: entry.ifa_name))) }
            }
        }
        // Prefer the interface macOS uses to reach the local network over virtual adapters.
        let store = SCDynamicStoreCreate(nil, "Screens Web Remote" as CFString, nil, nil)
        let network = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        let primary = network?[kSCDynamicStorePropNetPrimaryInterface as String] as? String
        interfaces = result.filter { $0.name == primary } + result.filter { $0.name != primary }
    }

    func urls(port: UInt16) -> [URL] {
        let ipv4 = interfaces.filter { $0.address.count == 4 }
        let ipv6 = interfaces.filter { $0.address.count == 16 }
        var hosts = localName.map { [$0] } ?? []
        hosts += ipv4.map(\.host)
        hosts += ipv6.map { "[\($0.host)]" }
        if hosts.isEmpty { hosts.append("localhost") }
        var seen = Set<String>()
        return hosts.filter { seen.insert($0).inserted }.compactMap { URL(string: "http://\($0):\(port)/") }
    }

    func accepts(authority: String, port: UInt16) -> Bool {
        let suffix = ":\(port)"
        guard authority.hasSuffix(suffix) else { return false }
        var host = String(authority.dropLast(suffix.count)).lowercased()
        if host.first == "[", host.last == "]" { host = String(host.dropFirst().dropLast()) }
        if host.last == "." { host.removeLast() }
        if host == "localhost" || host == localName?.lowercased() { return true }
        if let address = IPv4Address(host) {
            return address.rawValue.first == 127 || interfaces.contains { $0.address == address.rawValue }
        }
        if let address = IPv6Address(host) {
            return address == .loopback || interfaces.contains { $0.address == address.rawValue }
        }
        return false
    }

    func accepts(peer endpoint: NWEndpoint) -> Bool {
        guard case .hostPort(let host, _) = endpoint else { return false }
        let bytes: Data
        switch host {
        case .ipv4(let address):
            bytes = address.rawValue
        case .ipv6(let address):
            let raw = address.rawValue
            if raw.prefix(12) == Data([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 255, 255]) {
                bytes = Data(raw.suffix(4))
            } else {
                bytes = raw
            }
        default:
            return false
        }
        if bytes.count == 4 {
            if bytes[0] == 127 || bytes[0] == 10 || (bytes[0] == 172 && (16...31).contains(bytes[1]))
                || (bytes[0] == 192 && bytes[1] == 168) || (bytes[0] == 169 && bytes[1] == 254) { return true }
        } else if bytes == IPv6Address.loopback.rawValue || bytes[0] & 0xfe == 0xfc
                    || (bytes[0] == 0xfe && bytes[1] & 0xc0 == 0x80) { return true }
        return interfaces.contains { interface in
            guard interface.address.count == bytes.count, interface.mask.contains(where: { $0 != 0 }) else { return false }
            return bytes.indices.allSatisfy { i in
                (bytes[i] & interface.mask[i]) == (interface.address[i] & interface.mask[i])
            }
        }
    }

    private static func octets(_ address: UnsafeMutablePointer<sockaddr>) -> Data? {
        let raw = UnsafeRawPointer(address)
        switch Int32(address.pointee.sa_family) {
        case AF_INET:
            var ip = raw.assumingMemoryBound(to: sockaddr_in.self).pointee.sin_addr
            return Data(bytes: &ip, count: MemoryLayout.size(ofValue: ip))
        case AF_INET6:
            var ip = raw.assumingMemoryBound(to: sockaddr_in6.self).pointee.sin6_addr
            return Data(bytes: &ip, count: MemoryLayout.size(ofValue: ip))
        default:
            return nil
        }
    }
}
#endif
