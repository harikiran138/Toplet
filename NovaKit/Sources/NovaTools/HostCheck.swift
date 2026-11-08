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

    /// Anything that isn't plainly public. IPv4: a block list of every special-use range. IPv6: an
    /// allow list, only global unicast 2000::/3 counts, with embedded IPv4 (NAT64, 6to4, mapped,
    /// compatible) checked as IPv4 and Teredo refused outright, since its embedded address is obscured.
    static func isLocal(_ a: [UInt8]) -> Bool {
        if a.count == 4 { return isLocalIPv4(a) }
        guard a.count == 16 else { return true }
        let zeros = { (r: Range<Int>) in a[r].allSatisfy { $0 == 0 } }
        if zeros(0..<10) && a[10] == 0xFF && a[11] == 0xFF { return isLocalIPv4(Array(a[12...])) } // ::ffff:a.b.c.d
        if zeros(0..<12) { return isLocalIPv4(Array(a[12...])) } // ::a.b.c.d, ::, ::1
        if a[0...3] == [0x00, 0x64, 0xFF, 0x9B] { return isLocalIPv4(Array(a[12...])) } // 64:ff9b::/96 and /48 NAT64
        if a[0] == 0x20 && a[1] == 0x02 { return isLocalIPv4(Array(a[2...5])) } // 2002::/16 6to4
        if a[0...3] == [0x20, 0x01, 0x00, 0x00] { return true } // 2001::/32 Teredo
        return a[0] & 0xE0 != 0x20 // outside 2000::/3: ULA, link-local, multicast, reserved
    }

    static func isLocalIPv4(_ a: [UInt8]) -> Bool {
        guard a.count == 4 else { return true }
        switch (a[0], a[1], a[2]) {
        case (0, _, _), (10, _, _), (127, _, _): return true
        case (100, 64...127, _): return true // CGNAT
        case (169, 254, _), (172, 16...31, _), (192, 168, _): return true
        case (192, 0, 0), (192, 0, 2), (198, 51, 100), (203, 0, 113): return true // IETF and documentation
        case (198, 18...19, _): return true // benchmarking
        case (224..., _, _): return true // multicast, reserved, broadcast
        default: return false
        }
    }

    /// True when the host resolves and none of its addresses is local.
    static func isPublic(_ host: String) -> Bool {
        let all = addresses(of: host)
        return !all.isEmpty && !all.contains(where: isLocal)
    }
}
