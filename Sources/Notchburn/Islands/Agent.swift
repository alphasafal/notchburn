import AppKit
import Bridge
import SwiftUI

/// One agent turn as seen through its hooks: what it is doing now, and what it did.
struct AgentRun: Equatable {
  var session: String
  var agent: String
  var cwd: URL?
  var started: Date
  var lastEvent: Date
  var finished: Date?
  var steps = 0
  var icon = "sparkles"
  var current = "Thinking…"
  /// Files edited or written, with how many times, in first-touched order.
  var files: [(path: String, edits: Int)] = []
  var commands: [String] = []
  var reads = 0
  var web = 0
  var tools: [String: Int] = [:]
  var approved = 0
  var denied = 0
  var dangerStopped: [String] = []
  var alwaysRules = 0
  var lastMessage = ""

  static func == (a: AgentRun, b: AgentRun) -> Bool {
    a.session == b.session && a.steps == b.steps && a.finished == b.finished
      && a.current == b.current
      && a.approved == b.approved && a.denied == b.denied
  }
  var duration: TimeInterval { (finished ?? lastEvent).timeIntervalSince(started) }
  var elapsed: String { Self.format(duration) }
  static func format(_ t: TimeInterval) -> String {
    let s = max(0, Int(t))
    return s >= 3600 ? "\(s / 3600)h \(s / 60 % 60)m" : s >= 60 ? "\(s / 60)m \(s % 60)s" : "\(s)s"
  }

  /// Applies one hook event. Returns false for events that don't belong to this run.
  mutating func apply(event: String, tool: String, input: [String: Any], now: Date) {
    lastEvent = now
    guard event == "PreToolUse" else { return }
    steps += 1
    tools[tool, default: 0] += 1
    func text(_ key: String) -> String? { (input[key] as? String)?.nonempty }
    let file = text("file_path") ?? text("notebook_path")
    switch tool {
    case "Edit", "MultiEdit", "Write", "NotebookEdit":
      icon = "pencil"
      let name = file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "a file"
      current = (tool == "Write" ? "Writing " : "Editing ") + name
      if let file {
        if let i = files.firstIndex(where: { $0.path == file }) {
          files[i].edits += 1
        } else if files.count < 40 {
          files.append((file, 1))
        }
      }
    case "Bash":
      icon = "terminal"
      let command = text("command") ?? "a command"
      current = "Running " + String(command.prefix(60))
      if commands.count < 60 { commands.append(String(command.prefix(200))) }
    case "Read", "Grep", "Glob", "LS":
      icon = "doc.text.magnifyingglass"
      reads += 1
      current =
        "Reading "
        + (file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? text("pattern") ?? "files")
    case "WebFetch", "WebSearch":
      icon = "globe"
      web += 1
      current =
        tool == "WebSearch"
        ? "Searching the web"
        : "Reading " + (text("url").flatMap { URL(string: $0)?.host } ?? "the web")
    case "Task", "Agent":
      icon = "person.2"
      current = "Delegating to a sub-agent"
    case "TodoWrite":
      icon = "checklist"
      current = "Planning"
    default:
      icon = "sparkles"
      current = "Using " + tool
    }
  }

  /// The receipt as an OpenUI Lang program, rendered by the OpenUI runtime like any answer.
  /// All untrusted text (paths, commands, messages) goes through `literal`.
  var receipt: String {
    var ui: [String] = []
    ui.append("Heading(\(literal("\(agent) finished · \(elapsed)")))")
    let edits = files.reduce(0) { $0 + $1.edits }
    ui.append(
      "Row([Stat(\"Steps\",\(literal(String(steps)))),Stat(\"Files changed\",\(literal(String(files.count)))),"
        + "Stat(\"Commands\",\(literal(String(commands.count)))),Stat(\"You approved\",\(literal(String(approved))))])"
    )
    if !dangerStopped.isEmpty {
      let list = dangerStopped.prefix(3).map { "• " + $0 }.joined(separator: "\n")
      ui.append(
        "Card([Text(\(literal("🛡 Notchburn stopped \(dangerStopped.count) dangerous command\(dangerStopped.count == 1 ? "" : "s")"))),Text(\(literal(list)))])"
      )
    }
    if !files.isEmpty {
      ui.append("Text(\(literal("Files changed · \(edits) edit\(edits == 1 ? "" : "s")")))")
      for f in files.prefix(8) {
        let name = URL(fileURLWithPath: f.path).lastPathComponent
        let label = name + (f.edits > 1 ? " · \(f.edits) edits" : "")
        ui.append("Button(\(literal(label)),@OpenInEditor(\(literal(f.path)),1))")
      }
      if files.count > 8 { ui.append("Text(\(literal("and \(files.count - 8) more")))") }
    }
    if !commands.isEmpty {
      let shown = commands.suffix(6).map { "$ " + $0 }.joined(separator: "\n")
      ui.append(
        "Card([Text(\(literal("Commands · \(commands.count)"))),Text(\(literal(shown)))])")
    }
    let mix = tools.sorted { $0.value > $1.value }.prefix(6)
    if mix.count > 1 {
      ui.append(
        "Chart(\(literal(mix.map(\.key))),\(literal(mix.map { Double($0.value) })),\"bar\")")
    }
    if !lastMessage.isEmpty {
      ui.append("Text(\(literal(String(lastMessage.prefix(400)))))")
    }
    ui.append(
      "Row([Button(\"Share card\",@ShareCard()),Button(\"Copy summary\",@CopyText(\(literal(summary)))),Button(\"Pin\",@PinToNotch())])"
    )
    ui.append("IslandCompact(\(literal("✓ \(agent)")),\(literal("\(steps) steps · \(elapsed)")))")
    return "root = Stack([" + ui.joined(separator: ",") + "])"
  }
  /// Plain-text summary for the clipboard.
  var summary: String {
    var lines = [
      "\(agent) finished in \(elapsed): \(steps) steps, \(files.count) files changed, \(commands.count) commands."
    ]
    if approved + denied > 0 {
      lines.append("Approved \(approved), denied \(denied) from the notch.")
    }
    if !dangerStopped.isEmpty {
      lines.append("Notchburn stopped \(dangerStopped.count) dangerous command(s).")
    }
    for f in files.prefix(10) { lines.append("- \(f.path)") }
    return lines.joined(separator: "\n")
  }
}

extension Store {
  /// Handles an `nb --activity` hook event (UserPromptSubmit, PreToolUse, Stop).
  func receiveActivity(_ packet: Packet) {
    guard let data = packet.body.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return }
    let event = obj["event"] as? String ?? ""
    let session = obj["session"] as? String ?? ""
    let now = Date.now
    let fresh =
      agent == nil || agent?.session != session || agent?.finished != nil
      || now.timeIntervalSince(agent?.lastEvent ?? .distantPast) > 600
    if fresh && event != "Stop" {
      agent = AgentRun(
        session: session, agent: (obj["agent"] as? String)?.nonempty ?? "Claude Code",
        cwd: (obj["cwd"] as? String)?.nonempty.map { URL(fileURLWithPath: $0) }, started: now,
        lastEvent: now)
    }
    guard var run = agent else {
      if event == "Stop" { showAlert("Agent finished") }
      return
    }
    if event == "Stop" {
      guard run.finished == nil else { return }
      run.finished = now
      run.icon = "checkmark.circle.fill"
      run.current = "Finished"
      run.lastMessage = (obj["message"] as? String) ?? ""
      agent = run
      if !expanded && mode != .approval { mode = .island }
      NSSound(named: "Glass")?.play()
      pulse()
      return
    }
    run.apply(
      event: event, tool: obj["tool"] as? String ?? "",
      input: obj["input"] as? [String: Any] ?? [:],
      now: now)
    agent = run
    if !expanded && mode == .idle { mode = .island }
  }
  /// Records a notch decision in the running agent turn.
  func recordDecision(_ item: Approval, _ verdict: Approval.Verdict) {
    guard var run = agent, run.finished == nil else { return }
    switch verdict {
    case .allow, .always:
      run.approved += 1
      if verdict == .always { run.alwaysRules += 1 }
    case .deny:
      run.denied += 1
      if item.risk.level == .danger { run.dangerStopped.append(String(item.summary.prefix(80))) }
    case .ask: break
    }
    agent = run
  }
  func openReceipt() {
    guard let run = agent, run.finished != nil else { return }
    lastReceipt = run
    agent = nil
    play(run.receipt, "\(run.agent) receipt", directory: run.cwd)
    show()
  }
  func showAlert(_ text: String) {
    alert = text
    notice = text
    if !expanded && mode != .approval { mode = .island }
    pulse()
    alertTimer?.cancel()
    alertTimer = Task { [weak self] in
      try? await Task.sleep(for: .seconds(15))
      guard let self, !Task.isCancelled, self.alert == text else { return }
      self.dismissAlert()
    }
  }
  /// Renders the share card and copies it to the clipboard as an image, ready to paste.
  func shareCard() {
    guard let run = lastReceipt ?? agent else {
      notice = "Finish an agent turn first"
      return
    }
    let renderer = ImageRenderer(content: AgentShareCard(run: run))
    renderer.scale = 2
    guard let image = renderer.nsImage else {
      notice = "Couldn’t make the share card"
      return
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.writeObjects([image])
    notice = "Share card copied. Paste it into X or LinkedIn"
  }
}

/// A branded image summarising an agent turn, designed to be posted.
struct AgentShareCard: View {
  let run: AgentRun
  var body: some View {
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 8) {
        Image(systemName: "flame.fill").foregroundStyle(Color.ember.gradient)
        Text("Notchburn").font(.system(size: 17, weight: .bold, design: .rounded))
        Spacer()
        Text(run.agent).font(.system(size: 14, weight: .medium)).foregroundStyle(
          .white.opacity(0.6))
      }
      Text("\(run.agent) worked for \(run.elapsed)")
        .font(.system(size: 30, weight: .bold, design: .rounded))
      HStack(spacing: 12) {
        tile("\(run.steps)", "steps")
        tile("\(run.files.count)", "files changed")
        tile("\(run.commands.count)", "commands")
        tile("\(run.approved)", "approvals")
      }
      if !run.dangerStopped.isEmpty {
        Label(
          "Notchburn stopped \(run.dangerStopped.count) dangerous command\(run.dangerStopped.count == 1 ? "" : "s")",
          systemImage: "shield.lefthalf.filled"
        )
        .font(.system(size: 16, weight: .semibold))
        .foregroundStyle(Color(red: 1, green: 0.35, blue: 0.35))
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(Color(red: 1, green: 0.27, blue: 0.27).opacity(0.15), in: Capsule())
      }
      Text("Approve AI agents from your MacBook notch · github.com/alphasafal/notchburn")
        .font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.55))
    }
    .padding(32)
    .frame(width: 720, alignment: .leading)
    .foregroundStyle(.white)
    .background(
      LinearGradient(
        colors: [Color(white: 0.06), Color(red: 0.16, green: 0.06, blue: 0.02)],
        startPoint: .topLeading, endPoint: .bottomTrailing)
    )
    .environment(\.colorScheme, .dark)
  }
  private func tile(_ value: String, _ label: String) -> some View {
    VStack(alignment: .leading, spacing: 4) {
      Text(value).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit()
        .foregroundStyle(Color.ember)
      Text(label).font(.system(size: 13, weight: .medium)).foregroundStyle(.white.opacity(0.65))
        .lineLimit(2)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
  }
}
