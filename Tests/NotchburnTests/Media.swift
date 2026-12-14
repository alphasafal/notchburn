import AppKit
import Bridge
import SwiftUI

#if SWIFT_PACKAGE
  @testable import Notchburn
#endif

/// Renders README screenshots and the frames of the demo GIF from the real app views.
/// Run with: MEDIA_DIR=docs/media swift test --filter testRenderMedia
/// then `bash Scripts/make-readme-gif.sh` to assemble the GIF.
@MainActor enum Media {
  static let size = CGSize(width: 900, height: 560)

  /// A Mac-like backdrop: wallpaper, a translucent menu bar, and the island at the top.
  struct Stage: View {
    let model: Store
    var body: some View {
      ZStack(alignment: .top) {
        LinearGradient(
          colors: [
            Color(red: 0.13, green: 0.10, blue: 0.27), Color(red: 0.42, green: 0.17, blue: 0.32),
            Color(red: 0.93, green: 0.45, blue: 0.27),
          ], startPoint: .topLeading, endPoint: .bottomTrailing)
        RadialGradient(
          colors: [Color.white.opacity(0.16), .clear], center: .init(x: 0.75, y: 0.85),
          startRadius: 10, endRadius: 420)
        HStack(spacing: 18) {
          Image(systemName: "apple.logo")
          Text("Terminal").bold()
          Text("File")
          Text("Edit")
          Text("View")
          Spacer()
          Image(systemName: "flame.fill").foregroundStyle(Color.ember)
          Image(systemName: "wifi")
          Image(systemName: "battery.75percent")
          Text("Mon 9:41")
        }
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 18).frame(height: 32)
        .background(Color.black.opacity(0.28))
        NotchView(model: model)
      }
      .frame(width: Media.size.width, height: Media.size.height)
      .environment(\.colorScheme, .dark)
    }
  }

  static func render(to dir: URL) async throws {
    let fm = FileManager.default
    let frames = dir.appendingPathComponent("frames", isDirectory: true)
    try? fm.removeItem(at: frames)
    try fm.createDirectory(at: frames, withIntermediateDirectories: true)
    _ = NSApplication.shared
    let s = NotchStore.shared
    s.cutout = Cutout(safe: 32, gap: 186)  // a 14" MacBook Pro notch
    s.mode = .idle
    let window = NSPanel(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
      defer: false)
    let host = NSHostingView(rootView: Stage(model: s))
    host.sizingOptions = []
    window.contentView = host
    window.alphaValue = 0
    window.orderBack(nil)

    func capture() -> Data? {
      host.layoutSubtreeIfNeeded()
      guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
      host.cacheDisplay(in: host.bounds, to: rep)
      return rep.representation(using: .png, properties: [:])
    }
    var list = ""
    var index = 0
    func frame(_ hold: Double, still: String? = nil, settle: Int = 700) async throws {
      try await Task.sleep(for: .milliseconds(settle))
      guard let png = capture() else { return }
      let name = String(format: "%02d.png", index)
      try png.write(to: frames.appendingPathComponent(name))
      if let still { try png.write(to: dir.appendingPathComponent(still)) }
      list += "file '\(name)'\nduration \(hold)\n"
      index += 1
    }

    // 1. The notch at rest.
    try await frame(1.0)
    // 2. Live Activity while Claude Code works.
    var run = AgentRun(
      session: "demo", agent: "Claude Code", cwd: URL(fileURLWithPath: "/Users/you/notchburn"),
      started: .now.addingTimeInterval(-74), lastEvent: .now)
    let steps: [(String, [String: Any])] = [
      ("Read", ["file_path": "/Users/you/notchburn/Sources/Store.swift"]),
      ("Edit", ["file_path": "/Users/you/notchburn/Sources/Store.swift"]),
      ("Bash", ["command": "swift build"]),
    ]
    for (n, (tool, input)) in steps.enumerated() {
      run.apply(event: "PreToolUse", tool: tool, input: input, now: .now)
      run.apply(event: "PostToolUse", tool: tool, input: input, now: .now)
      s.agent = run
      s.mode = .island
      try await frame(1.1, still: n == 1 ? "live-activity.png" : nil)
    }
    // 3. Permission requests: danger, a code edit, and a safe one.
    func ask(_ body: String) -> Approval? {
      guard var card = Approval.parse(Packet(token: "t", id: UUID(), type: "ask", body: body))
      else {
        return nil
      }
      card.armed = .distantPast
      return card
    }
    let edit = LineDiff.make(
      old: "func total(items: [Item]) -> Double {\n  items.reduce(0) { $0 + $1.price }\n}",
      new:
        "func total(items: [Item]) -> Double {\n  let sum = items.reduce(0) { $0 + $1.price * $1.qty }\n  return sum * 1.18  // incl. tax\n}"
    )
    let wire = String(
      decoding: (try? JSONSerialization.data(withJSONObject: edit.wire)) ?? Data(), as: UTF8.self)
    let cards: [(String, String, Double)] = [
      (
        #"{"agent":"Claude Code","tool":"Bash","summary":"rm -rf ~/Projects/old-site","command":"rm -rf ~/Projects/old-site","cwd":"/Users/you/notchburn"}"#,
        "approval-danger.png", 2.4
      ),
      (
        #"{"agent":"Claude Code","tool":"Edit","summary":"/Users/you/notchburn/Sources/Cart.swift","file":"/Users/you/notchburn/Sources/Cart.swift","cwd":"/Users/you/notchburn","always_rule":"Sources/Cart.swift","added":"#
          + "\(edit.added),\"removed\":\(edit.removed),\"diff\":" + wire + "}",
        "approval-edit.png", 2.4
      ),
      (
        #"{"agent":"Claude Code","tool":"Bash","summary":"npm test","command":"npm test","cwd":"/Users/you/notchburn","always_rule":"npm test"}"#,
        "approval-safe.png", 2.0
      ),
    ]
    for (body, still, hold) in cards {
      guard let card = ask(body) else { continue }
      s.approvals = [card]
      s.mode = .approval
      try await frame(hold, still: still, settle: 900)
    }
    s.approvals = []
    // 4. The turn finishes: the island glows, then the OpenUI receipt.
    run.approved = 2
    run.dangerStopped = ["rm -rf ~/Projects/old-site"]
    run.apply(
      event: "PreToolUse", tool: "Edit",
      input: ["file_path": "/Users/you/notchburn/Sources/Cart.swift"], now: .now)
    run.apply(
      event: "PostToolUse", tool: "Edit",
      input: ["file_path": "/Users/you/notchburn/Sources/Cart.swift"], now: .now)
    run.apply(event: "PreToolUse", tool: "Bash", input: ["command": "swift test"], now: .now)
    run.apply(event: "PostToolUse", tool: "Bash", input: ["command": "swift test"], now: .now)
    run.finished = .now
    s.agent = run
    s.mode = .island
    try await frame(1.2, still: "island-done.png")
    s.agent = nil
    s.lastReceipt = run
    s.title = "Claude Code receipt"
    s.program = run.receipt
    s.offline = true
    s.renderID = UUID()
    s.mode = .answer
    try await frame(3.2, still: "receipt.png", settle: 1400)
    // Repeat the last frame so ffmpeg's concat demuxer honours its duration.
    list += "file '\(String(format: "%02d.png", index - 1))'\n"
    try list.write(
      to: frames.appendingPathComponent("frames.txt"), atomically: true, encoding: .utf8)

    // The share card, as people would post it.
    let card = ImageRenderer(content: AgentShareCard(run: run))
    card.scale = 2
    if let tiff = card.nsImage?.tiffRepresentation,
      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    {
      try png.write(to: dir.appendingPathComponent("share-card.png"))
    }
    s.lastReceipt = nil
    s.program = ""
    s.mode = .idle
    window.orderOut(nil)
  }
}
