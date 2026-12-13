import Darwin
import Foundation

public struct Packet: Codable, Sendable {
  public let token: String
  public let id: UUID
  public let type: String
  public let body: String
  public let directory: String?
  public init(token: String, id: UUID, type: String, body: String, directory: String? = nil) {
    self.token = token
    self.id = id
    self.type = type
    self.body = body
    self.directory = directory
  }
  public static func check(_ bytes: Data, token: String) -> Packet? {
    guard !token.isEmpty, bytes.count <= 8192,
      let p = try? JSONDecoder().decode(Self.self, from: bytes), p.token == token,
      ["start", "chunk", "end"].contains(p.type)
    else { return nil }
    return p
  }
}
enum Failure: Error { case socket }
private func address(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> Int32) throws {
  var a = sockaddr_un()
  let bytes = Array(path.utf8) + [UInt8(0)]
  guard bytes.count <= MemoryLayout.size(ofValue: a.sun_path) else { throw Failure.socket }
  a.sun_family = sa_family_t(AF_UNIX)
  let size = socklen_t(bytes.count + 2)
  a.sun_len = UInt8(size)
  withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
  let status = withUnsafePointer(to: &a) {
    $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, size) }
  }
  guard status == 0 else { throw Failure.socket }
}
private let defaultFolder = FileManager.default.urls(
  for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Notchburn")

public final class Listener: Sendable {
  private let descriptor: Int32
  public init(folder custom: URL? = nil, receive: @escaping @Sendable (Packet) -> Void) throws {
    let folder = custom ?? defaultFolder
    let socketPath = folder.appendingPathComponent("nb.sock").path
    let auth = folder.appendingPathComponent("session")
    let fm = FileManager.default
    try fm.createDirectory(
      at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    guard chmod(folder.path, 0o700) == 0 else { throw Failure.socket }
    let fd = socket(AF_UNIX, SOCK_DGRAM, 0)
    guard fd >= 0 else { throw Failure.socket }
    descriptor = fd
    let token = UUID().uuidString + UUID().uuidString
    do {
      unlink(socketPath)
      try address(socketPath) { bind(fd, $0, $1) }
      guard chmod(socketPath, 0o600) == 0 else { throw Failure.socket }
      try Data(token.utf8).write(to: auth, options: .atomic)
      guard chmod(auth.path, 0o600) == 0 else { throw Failure.socket }
    } catch {
      close(fd)
      throw error
    }
    DispatchQueue.global(qos: .utility).async {
      var buffer = [UInt8](repeating: 0, count: 8193)
      while true {
        let n = recv(fd, &buffer, buffer.count, 0)
        if n < 0 {
          if errno == EINTR { continue }
          break
        }
        if let p = Packet.check(Data(buffer.prefix(n)), token: token) { receive(p) }
      }
    }
  }
  deinit { close(descriptor) }
}
public final class Sender: Sendable {
  private let descriptor: Int32
  private let token: String
  private let id = UUID()
  public init?(folder custom: URL? = nil) {
    let folder = custom ?? defaultFolder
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
    _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
  }
  public func publish(_ type: String, _ body: String, directory: String? = nil) {
    let packet = Packet(token: token, id: id, type: type, body: body, directory: directory)
    guard let bytes = try? JSONEncoder().encode(packet), bytes.count <= 8192 else { return }
    _ = bytes.withUnsafeBytes { send(descriptor, $0.baseAddress, $0.count, 0) }
  }
  deinit { close(descriptor) }
}
