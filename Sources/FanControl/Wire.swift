import Darwin

/// One line each way on a Unix socket: "set 40 boost", "curve line 65:0,90:100", "renew", "auto" or "status", answered by the
/// state and, where there is one, the level or why the fans were given back. "stay" after a speed or a curve: not given back
/// for heat, unless the policy is to.
public enum Wire {
    public static let path = "/var/run/miinii-fand.sock"

    public enum Request: Equatable { case set(Level, HeatPolicy, stay: Bool = false), curve(Curve, stay: Bool = false), renew, auto, status }

    public static func parse(_ line: String) -> Request? {
        let words = line.split(whereSeparator: \.isWhitespace)
        switch words.first {
        case "set" where words.count == 3 || words.count == 4 && words[3] == "stay":
            guard let level = Int(words[1]).flatMap(Level.init), let policy = HeatPolicy(rawValue: String(words[2])) else { return nil }
            return .set(level, policy, stay: words.count == 4)
        case "curve" where words.count == 3 || words.count == 4 && words[3] == "stay":
            return Curve(shape: words[1], points: words[2]).map { .curve($0, stay: words.count == 4) }
        case "renew" where words.count == 1: return .renew
        case "auto" where words.count == 1: return .auto
        case "status" where words.count == 1: return .status
        default: return nil
        }
    }

    public static func reply(_ c: Controller) -> String {
        switch c.state {
        case .auto: c.reason.map { "auto \($0.rawValue)" } ?? "auto"
        case .watching: "watching"
        case let .taking(level): "taking \(level.rawValue)"
        case let .holding(level): "holding \(level.rawValue)" + (c.boosted ? " boosted" : "")
        case .releasing: "releasing"
        }
    }

    public static func withAddress<T>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: path.utf8) }
        return withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    public static func limit(_ fd: Int32, milliseconds: Int32) {
        var time = timeval(tv_sec: 0, tv_usec: milliseconds * 1000)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    public static func receive(_ fd: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 256)
        let n = read(fd, &buffer, buffer.count)
        return n > 0 ? String(decoding: buffer[..<n], as: UTF8.self) : nil
    }

    public static func send(_ fd: Int32, _ line: String) {
        let bytes = Array((line + "\n").utf8)
        _ = write(fd, bytes, bytes.count)
    }

    /// Asks the helper; nil where it does not run.
    public static func ask(_ line: String, at path: String = path) -> [String]? {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        limit(fd, milliseconds: 500)
        guard withAddress(path, { connect(fd, $0, $1) }) == 0 else { return nil }
        send(fd, line)
        return receive(fd)?.split(whereSeparator: \.isWhitespace).map(String.init)
    }
}
