import AppKit
import Bridge
import SwiftUI

#if SWIFT_PACKAGE
  @testable import Notchburn
#endif

/// Renders the stills of the narrated story video (docs/video) from the real app views.
/// Run: STORY_DIR=docs/video/scenes swift test --filter testRenderStory
/// then: bash Scripts/make-story-video.sh
@MainActor enum Story {
  static let size = CGSize(width: 1280, height: 720)
  static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

  enum Layer {
    case none, before(front: Bool), title(String, String), stats, end
    case image([(String, String)])  // file paths with labels, side by side
  }

  struct Stage: View {
    let model: Store
    let layer: Layer
    let caption: String
    var body: some View {
      ZStack(alignment: .top) {
        LinearGradient(
          colors: [
            Color(red: 0.11, green: 0.09, blue: 0.24), Color(red: 0.40, green: 0.16, blue: 0.31),
            Color(red: 0.92, green: 0.44, blue: 0.26),
          ], startPoint: .topLeading, endPoint: .bottomTrailing)
        RadialGradient(
          colors: [Color.white.opacity(0.14), .clear], center: .init(x: 0.78, y: 0.86),
          startRadius: 10, endRadius: 560)
        if case .before(let front) = layer { Desk(terminalFront: front).padding(.top, 70) }
        MenuBar()
        if case .image(let items) = layer { Gallery(items: items) }
        NotchView(model: model)
        overlay
        VStack {
          Spacer()
          if !caption.isEmpty {
            Text(caption)
              .font(.system(size: 26, weight: .semibold, design: .rounded))
              .foregroundStyle(.white).multilineTextAlignment(.center)
              .padding(.horizontal, 26).padding(.vertical, 13)
              .background(.black.opacity(0.62), in: Capsule())
              .overlay(Capsule().strokeBorder(.white.opacity(0.12)))
              .padding(.bottom, 44)
          }
        }
      }
      .frame(width: Story.size.width, height: Story.size.height)
      .environment(\.colorScheme, .dark)
    }
    @ViewBuilder private var overlay: some View {
      switch layer {
      case .title(let big, let small):
        VStack(spacing: 14) {
          if big == "Notchburn" {
            Image(systemName: "flame.fill").font(.system(size: 72)).foregroundStyle(
              Color.ember.gradient)
          }
          Text(big).font(.system(size: 64, weight: .bold, design: .rounded))
          if !small.isEmpty {
            Text(small).font(.system(size: 26, weight: .medium)).foregroundStyle(
              .white.opacity(0.8))
          }
        }
        .foregroundStyle(.white).multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      case .stats:
        HStack(spacing: 18) {
          stat("On-device", "risk rules, no AI call", "lock.shield.fill")
          stat("~8 ms", "per agent step", "bolt.fill")
          stat("0 files", "ever sent anywhere", "doc.badge.ellipsis")
          stat("Click-only", "approvals", "cursorarrow.click.2")
        }
        .padding(.horizontal, 60).frame(maxHeight: .infinity)
      case .end:
        VStack(spacing: 16) {
          Image(systemName: "flame.fill").font(.system(size: 80)).foregroundStyle(
            Color.ember.gradient)
          Text("Notchburn").font(.system(size: 66, weight: .bold, design: .rounded))
          Text("Free & open source for macOS").font(.system(size: 26, weight: .medium))
            .foregroundStyle(.white.opacity(0.85))
          Text("github.com/alphasafal/notchburn")
            .font(.system(size: 30, weight: .semibold, design: .monospaced))
            .padding(.horizontal, 22).padding(.vertical, 10)
            .background(Color.ember, in: Capsule()).foregroundStyle(.black)
          Text("Built with OpenUI · #BurnTheChat").font(.system(size: 20, weight: .medium))
            .foregroundStyle(.white.opacity(0.7))
        }
        .foregroundStyle(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.55))
      default: EmptyView()
      }
    }
    private func stat(_ value: String, _ label: String, _ icon: String) -> some View {
      VStack(alignment: .leading, spacing: 10) {
        Image(systemName: icon).font(.system(size: 30)).foregroundStyle(Color.ember)
        Text(value).font(.system(size: 38, weight: .bold, design: .rounded))
        Text(label).font(.system(size: 19, weight: .medium)).foregroundStyle(.white.opacity(0.75))
      }
      .foregroundStyle(.white).frame(maxWidth: .infinity, alignment: .leading).padding(22)
      .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 22))
    }
  }

  struct MenuBar: View {
    var body: some View {
      HStack(spacing: 20) {
        Image(systemName: "apple.logo")
        Text("Code").bold()
        Text("File")
        Text("Edit")
        Text("Selection")
        Text("View")
        Spacer()
        Image(systemName: "flame.fill").foregroundStyle(Color.ember)
        Image(systemName: "wifi")
        Image(systemName: "battery.75percent")
        Text("Mon 9:41")
      }
      .font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.92))
      .padding(.horizontal, 20).frame(height: 34).background(Color.black.opacity(0.3))
    }
  }

  /// The "before" desktop: an editor you're working in, and the agent's terminal.
  struct Desk: View {
    let terminalFront: Bool
    var body: some View {
      ZStack(alignment: .topLeading) {
        if terminalFront {
          Editor().offset(x: 60, y: 20).opacity(0.55)
          Terminal(wall: true).offset(x: 250, y: 0)
        } else {
          Terminal(wall: false).offset(x: 690, y: 210)
          Editor().offset(x: 60, y: 20)
        }
      }
      .frame(width: Story.size.width, height: Story.size.height - 70, alignment: .topLeading)
    }
  }
  struct Window<Content: View>: View {
    let title: String
    let dark: Bool
    @ViewBuilder let content: Content
    var body: some View {
      VStack(spacing: 0) {
        HStack(spacing: 7) {
          ForEach([Color.red, .yellow, .green], id: \.self) {
            Circle().fill($0.opacity(0.85)).frame(width: 12)
          }
          Spacer()
          Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(
            .white.opacity(0.7))
          Spacer()
        }.padding(.horizontal, 12).frame(height: 30).background(Color(white: dark ? 0.12 : 0.17))
        content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
          .background(Color(white: dark ? 0.06 : 0.11))
      }
      .clipShape(RoundedRectangle(cornerRadius: 12))
      .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.12)))
      .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    }
  }
  struct Editor: View {
    var body: some View {
      Window(title: "Cart.swift — my-shop", dark: false) {
        HStack(alignment: .top, spacing: 0) {
          VStack(alignment: .leading, spacing: 7) {
            ForEach(
              [
                "my-shop", "  Sources", "    Cart.swift", "    Store.swift", "    Checkout.swift",
                "  Tests", "  README.md",
              ], id: \.self
            ) {
              Text($0).font(.system(size: 13, design: .monospaced)).foregroundStyle(
                .white.opacity(0.65))
            }
          }.padding(14).frame(width: 190, alignment: .leading).frame(
            maxHeight: .infinity, alignment: .top
          )
          .background(Color(white: 0.09))
          VStack(alignment: .leading, spacing: 6) {
            code("struct Cart {", .pink)
            code("  var items: [Item] = []", .white)
            code("", .white)
            code("  func total() -> Double {", .pink)
            code("    items.reduce(0) { $0 + $1.price }", .white)
            code("  }", .white)
            code("", .white)
            code("  mutating func add(_ item: Item) {", .pink)
            code("    items.append(item)", .white)
            code("  }", .white)
            code("}", .pink)
          }.padding(18)
        }
      }.frame(width: 860, height: 470)
    }
    private func code(_ s: String, _ c: Color) -> some View {
      Text(s.isEmpty ? " " : s).font(.system(size: 15, design: .monospaced)).foregroundStyle(
        c.opacity(0.85))
    }
  }
  struct Terminal: View {
    let wall: Bool
    var body: some View {
      Window(title: "Terminal — agent", dark: true) {
        VStack(alignment: .leading, spacing: 5) {
          if wall {
            ForEach(0..<9, id: \.self) { i in
              line(
                [
                  "▸ read Sources/Cart.swift (148 lines)", "▸ edit Sources/Cart.swift  +3 −1",
                  "▸ run swift build", "  Compiling Store.swift, Cart.swift, Checkout.swift…",
                  "  Build complete (4.1s)", "▸ read Sources/Checkout.swift (212 lines)",
                  "▸ edit Sources/Checkout.swift  +11 −6", "▸ run swift test",
                  "  Executed 48 tests, with 0 failures",
                ][i], .white.opacity(0.55))
            }
          }
          line("Agent wants to run:", .white)
          line("  rm -rf ~/Projects/old-site", .orange)
          line("Proceed? [y/N]  y▍", .white)
        }.padding(16)
      }.frame(width: wall ? 780 : 520, height: wall ? 430 : 230)
    }
    private func line(_ s: String, _ c: Color) -> some View {
      Text(s).font(.system(size: 15, design: .monospaced)).foregroundStyle(c)
    }
  }
  struct Gallery: View {
    let items: [(String, String)]
    var body: some View {
      HStack(alignment: .top, spacing: 26) {
        ForEach(items.indices, id: \.self) { i in
          VStack(spacing: 12) {
            Text(items[i].1).font(.system(size: 22, weight: .bold, design: .rounded))
              .foregroundStyle(items[i].1 == "BEFORE" ? Color(white: 0.85) : Color.ember)
            if let image = NSImage(contentsOfFile: items[i].0) {
              Image(nsImage: image).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.15)))
                .shadow(color: .black.opacity(0.5), radius: 18, y: 10)
            }
          }
        }
      }
      .padding(.horizontal, 50).padding(.top, 90).padding(.bottom, 120)
      .frame(width: Story.size.width, height: Story.size.height)
    }
  }

  static func render(to dir: URL) async throws {
    let fm = FileManager.default
    try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    var captions: [String: String] = [:]
    let captionFile = repo.appendingPathComponent("docs/video/captions.tsv")
    for line in (try? String(contentsOf: captionFile, encoding: .utf8))?.split(separator: "\n")
      ?? []
    {
      let parts = line.split(separator: "\t", maxSplits: 1)
      if parts.count == 2 { captions[String(parts[0])] = String(parts[1]) }
    }
    _ = NSApplication.shared
    let s = NotchStore.shared
    s.cutout = Cutout(safe: 32, gap: 186)
    s.mode = .idle
    s.agent = nil
    s.approvals = []
    let window = NSPanel(
      contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered,
      defer: false)
    let host = NSHostingView(rootView: AnyView(EmptyView()))
    host.sizingOptions = []
    window.contentView = host
    window.alphaValue = 0
    window.orderBack(nil)
    func shot(_ name: String, _ layer: Layer = .none, caption: String? = nil, settle: Int = 800)
      async throws
    {
      let key = String(name.prefix(3))
      host.rootView = AnyView(
        Stage(model: s, layer: layer, caption: caption ?? captions[key] ?? ""))
      try await Task.sleep(for: .milliseconds(settle))
      host.layoutSubtreeIfNeeded()
      guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
      host.cacheDisplay(in: host.bounds, to: rep)
      try rep.representation(using: .png, properties: [:])?
        .write(to: dir.appendingPathComponent(name + ".png"))
    }
    func ask(_ body: String) -> Approval? {
      guard var card = Approval.parse(Packet(token: "t", id: UUID(), type: "ask", body: body))
      else {
        return nil
      }
      card.armed = .distantPast
      return card
    }

    // Hook and "before".
    try await shot("s01", .title("Would you notice?", ""))
    try await shot("s02", .before(front: false))
    try await shot("s03", .before(front: true))
    // Meet Notchburn.
    try await shot("s04", .title("Notchburn", "A control room for your AI agent, in your notch"))
    // Live Activity.
    var run = AgentRun(
      session: "story", agent: "Claude Code", cwd: URL(fileURLWithPath: "/Users/you/my-shop"),
      started: .now.addingTimeInterval(-38), lastEvent: .now)
    for (i, (tool, input)) in [
      ("Read", ["file_path": "/Users/you/my-shop/Sources/Cart.swift"]),
      ("Edit", ["file_path": "/Users/you/my-shop/Sources/Cart.swift"]),
      ("Bash", ["command": "swift build"]),
    ].enumerated() {
      run.apply(event: "PreToolUse", tool: tool, input: input, now: .now)
      run.apply(event: "PostToolUse", tool: tool, input: input, now: .now)
      s.agent = run
      s.mode = .island
      try await shot("s05" + ["a", "b", "c"][i])
    }
    // Approvals.
    let edit = LineDiff.make(
      old: "func total() -> Double {\n  items.reduce(0) { $0 + $1.price }\n}",
      new:
        "func total() -> Double {\n  let sum = items.reduce(0) { $0 + $1.price * $1.qty }\n  return sum * 1.18  // incl. tax\n}"
    )
    let wire = String(
      decoding: (try? JSONSerialization.data(withJSONObject: edit.wire)) ?? Data(), as: UTF8.self)
    let cards = [
      (
        "s06",
        #"{"agent":"Claude Code","tool":"Bash","summary":"rm -rf ~/Projects/old-site","command":"rm -rf ~/Projects/old-site","cwd":"/Users/you/my-shop"}"#
      ),
      (
        "s07",
        #"{"agent":"Claude Code","tool":"Edit","summary":"/Users/you/my-shop/Sources/Cart.swift","file":"/Users/you/my-shop/Sources/Cart.swift","cwd":"/Users/you/my-shop","always_rule":"Sources/Cart.swift","added":"#
          + "\(edit.added),\"removed\":\(edit.removed),\"diff\":" + wire + "}"
      ),
      (
        "s08",
        #"{"agent":"Claude Code","tool":"Bash","summary":"swift test","command":"swift test","cwd":"/Users/you/my-shop","always_rule":"swift test"}"#
      ),
    ]
    for (name, body) in cards {
      guard let card = ask(body) else { continue }
      s.approvals = [card]
      s.mode = .approval
      try await shot(name, settle: 1000)
    }
    s.approvals = []
    // Receipt and share card.
    run.approved = 2
    run.dangerStopped = ["rm -rf ~/Projects/old-site"]
    for (tool, input) in [
      ("Edit", ["file_path": "/Users/you/my-shop/Sources/Cart.swift"]),
      ("Bash", ["command": "swift test"]),
    ] {
      run.apply(event: "PreToolUse", tool: tool, input: input, now: .now)
      run.apply(event: "PostToolUse", tool: tool, input: input, now: .now)
    }
    run.finished = .now
    s.agent = run
    s.mode = .island
    try await shot("s09a")
    s.agent = nil
    s.title = "Claude Code receipt"
    s.program = run.receipt
    s.offline = true
    s.renderID = UUID()
    s.mode = .answer
    try await shot("s09b", settle: 1500)
    let card = ImageRenderer(content: AgentShareCard(run: run))
    card.scale = 2
    let sharePath = dir.appendingPathComponent("share.png")
    if let tiff = card.nsImage?.tiffRepresentation,
      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    {
      try png.write(to: sharePath)
    }
    s.program = ""
    s.mode = .idle
    try await shot("s09c", .image([(sharePath.path, "")]))
    // Before vs after, from the stills just rendered.
    try await shot(
      "s10",
      .image([
        (dir.appendingPathComponent("s03.png").path, "BEFORE"),
        (dir.appendingPathComponent("s06.png").path, "AFTER"),
      ]))
    // More uses, from the app's own renders.
    try await shot(
      "s11",
      .image([
        (repo.appendingPathComponent("docs/Bill.png").path, "Split a bill"),
        (repo.appendingPathComponent("docs/Chart.png").path, "Chart a CSV"),
        (repo.appendingPathComponent("docs/Timer.png").path, "Focus timer"),
      ]))
    try await shot("s12", .stats)
    try await shot("s13", .end)
    try? fm.removeItem(at: sharePath)
    window.orderOut(nil)
  }
}
