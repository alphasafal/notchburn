import Darwin
import Foundation

public struct Packet: Codable, Sendable {
  /// Largest encoded datagram either side accepts.
  public static let limit = 8192
  public let token: String
  public let id: UUID
  public let type: String
  public let body: String
  public let directory: String?
  /// For "ask" packets: the requester's private reply socket inside the bridge folder.
  public let reply: String?
  public init(
    token: String, id: UUID, type: String, body: String, directory: String? = nil,
    reply: String? = nil
  ) {
    self.token = token
    self.id = id
    self.type = type
    self.body = body
    self.directory = directory
    self.reply = reply
  }
  public static func check(_ bytes: Data, token: String) -> Packet? {
    guard !token.isEmpty, bytes.count <= limit,
      let p = try? JSONDecoder().decode(Self.self, from: bytes), p.token == token,
      ["start", "chunk", "end", "notify", "ask", "activity"].contains(p.type)
    else { return nil }
    return p
  }
}
public enum BridgeError: Error, Equatable {
  case socket
  /// Another Notchburn instance already owns the bridge.
  case busy
}
private func address(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws {
  var a = sockaddr_un()
  let bytes = Array(path.utf8) + [UInt8(0)]
  guard bytes.count <= MemoryLayout.size(ofValue: a.sun_path) else { throw BridgeError.socket }
  a.sun_family = sa_family_t(AF_UNIX)
  let size = socklen_t(bytes.count + 2)
  a.sun_len = UInt8(size)
  withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
  let status = withUnsafePointer(to: &a) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, size) }
  }
  guard status == 0 else { throw BridgeError.socket }
}
private let defaultFolder = FileManager.default.urls(
  for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Notchburn")

/// Names `nb --ask` uses for its private reply sockets: "r" followed by six hex digits.
func isReplyName(_ name: String) -> Bool {
  name.count == 7 && name.hasPrefix("r")
    && name.dropFirst().allSatisfy { $0.isHexDigit && !$0.isUppercase }
}
private func setBuffer(_ fd: Int32, _ option: Int32, _ bytes: Int32) {
  var value = bytes
  _ = setsockopt(fd, SOL_SOCKET, option, &value, socklen_t(MemoryLayout<Int32>.size))
}

public final class Listener: @unchecked Sendable {
  private let descriptor: Int32
  private let lock: Int32
  private let source: DispatchSourceRead
  private let token: String
  private let folder: URL
  public init(folder custom: URL? = nil, receive: @escaping @Sendable (Packet) -> Void) throws {
    let folder = custom ?? defaultFolder
    let socketPath = folder.appendingPathComponent("nb.sock").path
    let auth = folder.appendingPathComponent("session")
    let fm = FileManager.default
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard chmod(folder.path, 0o700) == 0 else { throw BridgeError.socket }
    // Only one app instance may own the bridge; a second copy must not silently steal it.
    let lockFD = open(
      folder.appendingPathComponent("lock").path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
    guard lockFD >= 0 else { throw BridgeError.socket }
    guard flock(lockFD, LOCK_EX | LOCK_NB) == 0 else {
      close(lockFD)
      throw BridgeError.busy
    }
    let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
    guard fd >= 0 else {
      close(lockFD)
      throw BridgeError.socket
    }
    let token = UUID().uuidString + UUID().uuidString
    // Reply sockets left behind by `nb --ask` processes that were killed.
    for name in (try? fm.contentsOfDirectory(atPath: folder.path)) ?? [] where isReplyName(name) {
      unlink(folder.appendingPathComponent(name).path)
    }
    do {
      unlink(socketPath)
      try address(socketPath) { bind(fd, $0, $1) }
      guard chmod(socketPath, 0o600) == 0 else { throw BridgeError.socket }
      try Data(token.utf8).write(to: auth, options: .atomic)
      guard chmod(auth.path, 0o600) == 0 else { throw BridgeError.socket }
    } catch {
      close(fd)
      close(lockFD)
      throw error
    }
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
    _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
    // macOS defaults AF_UNIX datagram receive space to a few KB; bursts of output overflow it.
    setBuffer(fd, SO_RCVBUF, 1 << 20)
    descriptor = fd
    lock = lockFD
    self.token = token
    self.folder = folder.standardizedFileURL
    source = DispatchSource.makeReadSource(
      fileDescriptor: fd, queue: DispatchQueue(label: "notchburn.bridge", qos: .utility))
    source.setEventHandler {
      var buffer = [UInt8](repeating: 0, count: Packet.limit + 1)
      while true {
        let n = recv(fd, &buffer, buffer.count, 0)
        if n < 0 {
          if errno == EINTR { continue }
          return  // EAGAIN: drained.
        }
        if let p = Packet.check(Data(buffer.prefix(n)), token: token) { receive(p) }
      }
    }
    source.setCancelHandler {
      close(fd)
      unlink(socketPath)
      flock(lockFD, LOCK_UN)
      close(lockFD)
    }
    source.resume()
  }
  deinit { source.cancel() }
  /// Answers an "ask" packet. The reply socket must be one an `nb` process created: inside
  /// the owner-only bridge folder, named r-*.sock, a socket, and owned by this user. The
  /// app never writes to any other path, whatever a packet claims.
  @discardableResult
  public func reply(to ask: Packet, _ body: String) -> Bool {
    guard ask.type == "ask", let path = ask.reply else { return false }
    let url = URL(fileURLWithPath: path).standardizedFileURL
    let name = url.lastPathComponent
    var info = stat()
    guard url.deletingLastPathComponent().path == folder.path, isReplyName(name),
      lstat(url.path, &info) == 0,
      info.st_mode & S_IFMT == S_IFSOCK, info.st_uid == getuid()
    else { return false }
    let answer = Packet(token: token, id: ask.id, type: "answer", body: body)
    guard let bytes = try? JSONEncoder().encode(answer), bytes.count <= Packet.limit else {
      return false
    }
    let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    guard (try? address(url.path) { connect(fd, $0, $1) }) != nil else { return false }
    return bytes.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) } == bytes.count
  }
}
public final class Sender: Sendable {
  private static let encoder: JSONEncoder = {
    let e = JSONEncoder()
    e.outputFormatting = .withoutEscapingSlashes
    return e
  }()
  private let descriptor: Int32
  private let token: String
  private let id = UUID()
  private let folder: URL
  public init?(folder custom: URL? = nil) {
    let folder = custom ?? defaultFolder
    self.folder = folder
    let socketPath = folder.appendingPathComponent("nb.sock").path
    let auth = folder.appendingPathComponent("session")
    guard let key = try? String(contentsOf: auth, encoding: .utf8), key.count == 72 else {
      return nil
    }
    let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
    guard fd >= 0 else { return nil }
    do { try address(socketPath) { connect(fd, $0, $1) } } catch {
      close(fd)
      return nil
    }
    token = key
    descriptor = fd
    var timeout = timeval(tv_sec: 0, tv_usec: 50000)
    setsockopt(
      fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, socklen_t(MemoryLayout.size(ofValue: timeout)))
    // The default 2 KB send buffer is also the maximum datagram size for AF_UNIX on macOS.
    setBuffer(fd, SO_SNDBUF, Int32(Packet.limit * 2))
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
  }
  /// Encodes and sends one packet, retrying briefly if the receiver's queue is full.
  /// Returns false if the packet is too large or could not be delivered.
  @discardableResult
  public func publish(_ type: String, _ body: String, directory: String? = nil) -> Bool {
    let packet = Packet(token: token, id: id, type: type, body: body, directory: directory)
    guard let bytes = try? Self.encoder.encode(packet), bytes.count <= Packet.limit else {
      return false
    }
    var delay: useconds_t = 500
    for _ in 0..<12 {
      let sent = bytes.withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, 0) }
      if sent == bytes.count { return true }
      guard sent < 0, [ENOBUFS, EAGAIN, EINTR].contains(errno) else { return false }
      usleep(delay)
      delay = min(delay * 2, 40_000)
    }
    return false
  }
  /// Splits raw output into packets whose encoded size fits the datagram limit.
  /// JSON escaping can grow control characters six-fold, so sizes are checked after encoding.
  public func publishOutput(_ text: String) {
    var rest = Substring(text)
    while !rest.isEmpty {
      var take = min(rest.count, 1200)
      while take > 1 {
        let part = String(rest.prefix(take))
        let size =
          (try? Self.encoder.encode(Packet(token: token, id: id, type: "chunk", body: part)))?.count
          ?? .max
        if size <= Packet.limit { break }
        take /= 2
      }
      publish("chunk", String(rest.prefix(take)))
      rest = rest.dropFirst(take)
    }
  }
  /// Whether an "ask" with this body fits in one datagram (with a worst-case reply path).
  public func fits(ask body: String) -> Bool {
    let probe = Packet(
      token: token, id: id, type: "ask", body: body,
      reply: folder.appendingPathComponent("r000000").path)
    return ((try? Self.encoder.encode(probe))?.count ?? .max) <= Packet.limit
  }
  /// Path of the reply socket while an ask is waiting, so a signal handler can remove it.
  nonisolated(unsafe) public static var pendingReply: String?
  /// Sends an "ask" packet and waits for the app's answer on a private reply socket.
  /// Returns the answer body, or nil if there is no answer before the deadline.
  public func ask(_ body: String, timeout: TimeInterval) -> String? {
    // "r" + 6 characters: no longer than "nb.sock", so if the bridge fits sun_path, so does this.
    let name =
      "r"
      + String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(6))
      .lowercased()
    let path = folder.appendingPathComponent(name).path
    let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
    guard fd >= 0 else { return nil }
    defer {
      close(fd)
      unlink(path)
    }
    let previous = umask(0o077)
    let bound = (try? address(path) { bind(fd, $0, $1) }) != nil
    umask(previous)
    guard bound, chmod(path, 0o600) == 0 else { return nil }
    Self.pendingReply = path
    defer { Self.pendingReply = nil }
    setBuffer(fd, SO_RCVBUF, Int32(Packet.limit * 4))
    let packet = Packet(token: token, id: id, type: "ask", body: body, reply: path)
    guard let bytes = try? Self.encoder.encode(packet), bytes.count <= Packet.limit,
      bytes.withUnsafeBytes({ send(descriptor, $0.baseAddress, $0.count, 0) }) == bytes.count
    else { return nil }
    let deadline = Date().addingTimeInterval(max(1, timeout))
    var buffer = [UInt8](repeating: 0, count: Packet.limit + 1)
    while true {
      let left = deadline.timeIntervalSinceNow
      guard left > 0 else { return nil }
      var wait = timeval(tv_sec: Int(left), tv_usec: Int32((left - floor(left)) * 1_000_000))
      setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
      let n = recv(fd, &buffer, buffer.count, 0)
      if n < 0 {
        if errno == EINTR { continue }
        return nil  // timed out
      }
      guard let reply = try? JSONDecoder().decode(Packet.self, from: Data(buffer.prefix(n))),
        reply.token == token, reply.type == "answer", reply.id == id
      else { continue }
      return reply.body
    }
  }
  deinit { close(descriptor) }
}

/// Splits a byte stream into valid UTF-8 text, carrying an incomplete trailing scalar
/// over to the next read so multi-byte characters are never cut in half.
public struct UTF8Carry: Sendable {
  private var pending: [UInt8] = []
  public init() {}
  public mutating func feed(_ bytes: Data) -> String {
    let all = pending + [UInt8](bytes)
    var keep = 0
    var i = all.count - 1
    var continuation = 0
    while i >= 0, continuation < 3, all[i] & 0xC0 == 0x80 {
      i -= 1
      continuation += 1
    }
    if i >= 0 {
      let lead = all[i]
      let need = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1
      if all.count - i < need { keep = all.count - i }
    }
    pending = Array(all.suffix(keep))
    return String(decoding: all.dropLast(keep), as: UTF8.self)
  }
  public mutating func flush() -> String {
    defer { pending = [] }
    return String(decoding: pending, as: UTF8.self)
  }
}
