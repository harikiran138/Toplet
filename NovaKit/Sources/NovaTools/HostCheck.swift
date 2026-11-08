import Foundation

/// Where a website name really points. A public-looking name can resolve to this Mac or the local
/// network (127.0.0.1.nip.io, *.localtest.me), so link.open asks DNS first and refuses those.
/// A rebinding domain can still change its answer between this check and the browser's own lookup;
/// that leftover is the same as clicking the link, and accepted.
enum HostCheck {
    /// Every address the host resolves to (IPv4 and IPv6, as raw bytes); empty if it doesn't resolve.
    static func addresses(of host: String) -> [[UInt8]] {
        var hints = addrinfo()
        hints.ai_family = AF_UNSPEC
        hints.ai_socktype = SOCK_STREAM
        var result: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(host, nil, &hints, &result) == 0, let first = result else { return [] }
        defer { freeaddrinfo(first) }
        var out: [[UInt8]] = []
        var node: UnsafeMutablePointer<addrinfo>? = first
        while let ai = node {
            if ai.pointee.ai_family == AF_INET, let sa = ai.pointee.ai_addr {
                sa.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { p in
                    withUnsafeBytes(of: p.pointee.sin_addr) { out.append(Array($0)) }
                }
            } else if ai.pointee.ai_family == AF_INET6, let sa = ai.pointee.ai_addr {
                sa.withMemoryRebound(to: sockaddr_in6.self, capacity: 1) { p in
                    withUnsafeBytes(of: p.pointee.sin6_addr) { out.append(Array($0)) }
                }
            }
            node = ai.pointee.ai_next
        }
        return out
    }

    /// Loopback, private, link-local, CGNAT, unspecified, or (IPv6) unique-local and IPv4-mapped forms of those.
    static func isLocal(_ a: [UInt8]) -> Bool {
        if a.count == 4 {
            switch (a[0], a[1]) {
            case (0, _), (10, _), (127, _): return true
            case (169, 254), (192, 168): return true
            case (172, 16...31): return true
            case (100, 64...127): return true // CGNAT
            default: return false
            }
        }
        guard a.count == 16 else { return true }
        if a.allSatisfy({ $0 == 0 }) || a == [UInt8](repeating: 0, count: 15) + [1] { return true } // :: and ::1
        if a[0] & 0xFE == 0xFC { return true } // fc00::/7 unique local
        if a[0] == 0xFE && a[1] & 0xC0 == 0x80 { return true } // fe80::/10 link-local
        if a[0..<10].allSatisfy({ $0 == 0 }) && a[10] == 0xFF && a[11] == 0xFF { return isLocal(Array(a[12...])) } // ::ffff:a.b.c.d
        return false
    }

    /// True when the host resolves and none of its addresses is local.
    static func isPublic(_ host: String) -> Bool {
        let all = addresses(of: host)
        return !all.isEmpty && !all.contains(where: isLocal)
    }
}
