import AppKit
import Bridge
import SwiftUI

/// What an agent did in one turn. Kept twice: tool calls it started (PreToolUse) and tool
/// calls that finished (PostToolUse); the receipt uses finished ones when that hook is set up.
struct AgentTally: Equatable {
  var steps = 0
  /// Files edited or written, with how many times, in first-touched order.
  var files: [String] = []
  var edits: [String: Int] = [:]
  var commands: [String] = []
  var reads = 0
  var web = 0
  var tools: [String: Int] = [:]

  mutating func add(tool: String, file: String?, command: String?) {
    steps += 1
    tools[tool, default: 0] += 1
    switch tool {
    case "Edit", "MultiEdit", "Write", "NotebookEdit":
      if let file {
        if edits[file] == nil && files.count < 40 { files.append(file) }
        edits[file, default: 0] += 1
      }
    case "Bash":
      if let command, commands.count < 60 { commands.append(String(command.prefix(200))) }
    case "Read", "Grep", "Glob", "LS": reads += 1
    case "WebFetch", "WebSearch": web += 1
    default: break
    }
  }
  /// Undoes the latest matching call (used when the user denies it in the notch).
  mutating func remove(tool: String, summary: String) {
    guard steps > 0 else { return }
    steps -= 1
    tools[tool, default: 1] -= 1
    if tool == "Bash", let i = commands.lastIndex(where: { summary.hasPrefix($0.prefix(60)) }) {
      commands.remove(at: i)
    } else if let file = files.last(where: {
      summary.contains(URL(fileURLWithPath: $0).lastPathComponent)
    }) {
      edits[file, default: 1] -= 1
      if edits[file] == 0 {
        edits[file] = nil
        files.removeAll { $0 == file }
      }
    }
  }
}

/// One agent turn as seen through its hooks: what it is doing now, and what it did.
struct AgentRun: Equatable {
  /// After this long without events an unfinished turn counts as idle (interrupted turns
  /// send no Stop), and its timer stops.
  static let idleAfter: TimeInterval = 120
  var session: String
  var agent: String
  var cwd: URL?
  var started: Date
  var lastEvent: Date
  var finished: Date?
  var icon = "sparkles"
  var current = "Thinking…"
  var attempted = AgentTally()
  var done = AgentTally()
  var sawPostToolUse = false
  var approved = 0
  var denied = 0
  var dangerStopped: [String] = []
  var alwaysRules = 0
  var lastMessage = ""

  /// The tally to report: finished calls when PostToolUse is hooked up, else attempted ones.
  var tally: AgentTally { sawPostToolUse ? done : attempted }
  var steps: Int { tally.steps }
  var files: [String] { tally.files }
  var commands: [String] { tally.commands }
  /// The current step without its verb ("Store.swift", "swift build"), for the narrow space
  /// beside a hardware notch; the icon already says what kind of step it is.
  var brief: String {
    let parts = current.split(separator: " ", maxSplits: 1)
    guard parts.count == 2, ["Editing", "Writing", "Running", "Reading"].contains(String(parts[0]))
    else { return current }
    return String(parts[1])
  }
  func idle(at now: Date) -> Bool {
    finished == nil && now.timeIntervalSince(lastEvent) > Self.idleAfter
  }
  var duration: TimeInterval { (finished ?? lastEvent).timeIntervalSince(started) }
  var elapsed: String { Self.format(duration) }
  static func format(_ t: TimeInterval) -> String {
    let s = max(0, Int(t))
    return s >= 3600 ? "\(s / 3600)h \(s / 60 % 60)m" : s >= 60 ? "\(s / 60)m \(s % 60)s" : "\(s)s"
  }
  /// A path as shown to others: relative to the project, else just the file name.
  func display(_ path: String) -> String {
    if let cwd, path.hasPrefix(cwd.path + "/") { return String(path.dropFirst(cwd.path.count + 1)) }
    return URL(fileURLWithPath: path).lastPathComponent
  }

  mutating func apply(event: String, tool: String, input: [String: Any], now: Date) {
    lastEvent = now
    func text(_ key: String) -> String? { (input[key] as? String)?.nonempty }
    let file = text("file_path") ?? text("notebook_path")
    let command = tool == "Bash" ? text("command") : nil
    if event == "PostToolUse" {
      sawPostToolUse = true
      done.add(tool: tool, file: file, command: command)
      return
    }
    guard event == "PreToolUse" else { return }
    attempted.add(tool: tool, file: file, command: command)
    switch tool {
    case "Edit", "MultiEdit", "Write", "NotebookEdit":
      icon = "pencil"
      current =
        (tool == "Write" ? "Writing " : "Editing ")
        + (file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "a file")
    case "Bash":
      icon = "terminal"
      current = "Running " + String((command ?? "a command").prefix(60))
    case "Read", "Grep", "Glob", "LS":
      icon = "doc.text.magnifyingglass"
      current =
        "Reading "
        + (file.map { URL(fileURLWithPath: $0).lastPathComponent } ?? text("pattern") ?? "files")
    case "WebFetch", "WebSearch":
      icon = "globe"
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

  /// Numbers for the share card, carried inside the receipt so sharing never mixes turns.
  var shareStats: String {
    literal([
      "agent": agent, "elapsed": elapsed, "steps": String(steps), "files": String(files.count),
      "commands": String(commands.count), "approved": String(approved),
      "stopped": String(dangerStopped.count),
    ])
  }

  /// The receipt as an OpenUI Lang program, rendered by the OpenUI runtime like any answer.
  /// All untrusted text (paths, commands, messages) goes through `literal`.
  var receipt: String {
    let t = tally
    var ui: [String] = []
    ui.append("Heading(\(literal("\(agent) finished · \(elapsed)")))")
    ui.append(
      "Row([Stat(\"Steps\",\(literal(String(t.steps)))),Stat(\"Files changed\",\(literal(String(t.files.count)))),"
        + "Stat(\"Commands\",\(literal(String(t.commands.count)))),Stat(\"You approved\",\(literal(String(approved))))])"
    )
    if !dangerStopped.isEmpty {
      let list = dangerStopped.prefix(3).map { "• " + $0 }.joined(separator: "\n")
      ui.append(
        "Card([Text(\(literal("🛡 Notchburn stopped \(dangerStopped.count) dangerous command\(dangerStopped.count == 1 ? "" : "s")"))),Text(\(literal(list)))])"
      )
    }
    if !t.files.isEmpty {
      let edits = t.edits.values.reduce(0, +)
      ui.append("Text(\(literal("Files changed · \(edits) edit\(edits == 1 ? "" : "s")")))")
      for f in t.files.prefix(8) {
        let n = t.edits[f] ?? 1
        let label = display(f) + (n > 1 ? " · \(n) edits" : "")
        ui.append("Button(\(literal(label)),@OpenInEditor(\(literal(f)),1))")
      }
      if t.files.count > 8 { ui.append("Text(\(literal("and \(t.files.count - 8) more")))") }
    }
    if !t.commands.isEmpty {
      let shown = t.commands.suffix(6).map { "$ " + $0 }.joined(separator: "\n")
      ui.append(
        "Card([Text(\(literal("Commands · \(t.commands.count)"))),Text(\(literal(shown)))])")
    }
    let mix = t.tools.filter { $0.value > 0 }.sorted { $0.value > $1.value }.prefix(6)
    if mix.count > 1 {
      ui.append(
        "Chart(\(literal(mix.map(\.key))),\(literal(mix.map { Double($0.value) })),\"bar\")")
    }
    if !lastMessage.isEmpty {
      ui.append("Text(\(literal(String(lastMessage.prefix(400)))))")
    }
    ui.append(
      "Row([Button(\"Share card\",@ShareCard(\(literal(shareStats)))),Button(\"Copy summary\",@CopyText(\(literal(summary)))),Button(\"Pin\",@PinToNotch())])"
    )
    ui.append("IslandCompact(\(literal("✓ \(agent)")),\(literal("\(t.steps) steps · \(elapsed)")))")
    return "root = Stack([" + ui.joined(separator: ",") + "])"
  }
  /// Plain-text summary for the clipboard: project-relative paths only, no username.
  var summary: String {
    let t = tally
    var lines = [
      "\(agent) finished in \(elapsed): \(t.steps) steps, \(t.files.count) files changed, \(t.commands.count) commands."
    ]
    if approved + denied > 0 {
      lines.append("Approved \(approved), denied \(denied) from the notch.")
    }
    if !dangerStopped.isEmpty {
      lines.append("Notchburn stopped \(dangerStopped.count) dangerous command(s).")
    }
    for f in t.files.prefix(10) { lines.append("- \(display(f))") }
    return lines.joined(separator: "\n")
  }
}

extension Store {
  /// Handles an `nb --activity` hook event (UserPromptSubmit, PreToolUse, PostToolUse, Stop).
  /// Each Claude Code session has its own run; the island shows the most recent one.
  func receiveActivity(_ packet: Packet) {
    guard let data = packet.body.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return }
    let event = obj["event"] as? String ?? ""
    let session = (obj["session"] as? String)?.nonempty ?? "default"
    let now = Date.now
    var run = agentRuns[session]
    if event == "UserPromptSubmit" || run == nil || run?.finished != nil {
      guard event != "Stop" else {
        if agentRuns.isEmpty && agent == nil { showAlert("Agent finished") }
        return
      }
      // Keep an unopened receipt reachable before starting the next turn.
      if let old = run, old.finished != nil { lastReceipt = old }
      run = AgentRun(
        session: session, agent: (obj["agent"] as? String)?.nonempty ?? "Claude Code",
        cwd: (obj["cwd"] as? String)?.nonempty.map { URL(fileURLWithPath: $0) }, started: now,
        lastEvent: now)
    }
    guard var current = run else { return }
    if event == "Stop" {
      current.finished = now
      current.icon = "checkmark.circle.fill"
      current.current = "Finished"
      current.lastMessage = (obj["message"] as? String) ?? ""
      NSSound(named: "Glass")?.play()
      pulse()
    } else {
      current.apply(
        event: event, tool: obj["tool"] as? String ?? "",
        input: obj["input"] as? [String: Any] ?? [:], now: now)
    }
    agentRuns[session] = current
    refreshAgent()
    if agent != nil && !expanded && mode == .idle { mode = .island }
    scheduleAgentExpiry()
  }
  /// Picks the run to show: the newest unfinished one, else the newest unopened receipt.
  func refreshAgent() {
    let runs = agentRuns.values
    agent =
      runs.filter { $0.finished == nil }.max { $0.lastEvent < $1.lastEvent }
      ?? runs.filter { $0.finished != nil }.max { $0.lastEvent < $1.lastEvent }
  }
  /// Unopened receipts fade after 10 minutes and idle turns after 30; the island then rests.
  func scheduleAgentExpiry() {
    agentExpiry?.cancel()
    agentExpiry = Task { [weak self] in
      try? await Task.sleep(for: .seconds(60))
      guard let self, !Task.isCancelled else { return }
      let now = Date.now
      for (key, run) in self.agentRuns {
        let age = now.timeIntervalSince(run.finished ?? run.lastEvent)
        if run.finished != nil && age > 600 {
          self.lastReceipt = run
          self.agentRuns[key] = nil
        } else if run.finished == nil && age > 1800 {
          self.agentRuns[key] = nil
        }
      }
      self.refreshAgent()
      if self.agent == nil && self.mode == .island && !self.busy {
        self.mode = .rest(
          !self.pins.isEmpty || self.run != nil || self.cliPending != nil || self.alert != nil)
      }
      if !self.agentRuns.isEmpty { self.scheduleAgentExpiry() }
    }
  }
  /// Records a notch decision in the run of the session that asked.
  func recordDecision(_ item: Approval, _ verdict: Approval.Verdict) {
    let key = item.session ?? agent?.session ?? ""
    guard var run = agentRuns[key], run.finished == nil else { return }
    switch verdict {
    case .allow, .always:
      run.approved += 1
      if verdict == .always { run.alwaysRules += 1 }
    case .deny:
      run.denied += 1
      run.attempted.remove(tool: item.tool, summary: item.summary)
      if item.risk.level == .danger { run.dangerStopped.append(String(item.summary.prefix(80))) }
    case .ask: break
    }
    agentRuns[key] = run
    refreshAgent()
  }
  func openReceipt() {
    guard let run = agent, run.finished != nil else { return }
    lastReceipt = run
    agentRuns[run.session] = nil
    refreshAgent()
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
  /// Renders the share card for the receipt's own numbers and copies it as a PNG image.
  func shareCard(_ json: String) {
    guard let data = json.data(using: .utf8),
      let stats = try? JSONDecoder().decode([String: String].self, from: data)
    else {
      notice = "Couldn’t read this receipt"
      return
    }
    let renderer = ImageRenderer(content: AgentShareCard(stats: stats))
    renderer.scale = 2
    guard let tiff = renderer.nsImage?.tiffRepresentation,
      let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
    else {
      notice = "Couldn’t make the share card"
      return
    }
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setData(png, forType: .png)
    NSPasteboard.general.setData(tiff, forType: .tiff)
    notice = "Share card copied. Paste it into X or LinkedIn"
  }
}

/// A branded image summarising an agent turn, designed to be posted.
struct AgentShareCard: View {
  let stats: [String: String]
  init(stats: [String: String]) { self.stats = stats }
  init(run: AgentRun) {
    let data = run.shareStats.data(using: .utf8) ?? Data()
    self.stats = (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
  }
  private func value(_ key: String) -> String { stats[key] ?? "0" }
  var body: some View {
    let agent = stats["agent"] ?? "Claude Code"
    let stopped = Int(value("stopped")) ?? 0
    VStack(alignment: .leading, spacing: 18) {
      HStack(spacing: 8) {
        Image(systemName: "flame.fill").foregroundStyle(Color.ember.gradient)
        Text("Notchburn").font(.system(size: 17, weight: .bold, design: .rounded))
        Spacer()
        Text(agent).font(.system(size: 14, weight: .medium)).foregroundStyle(.white.opacity(0.6))
      }
      Text("\(agent) worked for \(stats["elapsed"] ?? "a while")")
        .font(.system(size: 30, weight: .bold, design: .rounded))
      HStack(spacing: 12) {
        tile(value("steps"), "steps")
        tile(value("files"), "files changed")
        tile(value("commands"), "commands")
        tile(value("approved"), "approvals")
      }
      if stopped > 0 {
        Label(
          "Notchburn stopped \(stopped) dangerous command\(stopped == 1 ? "" : "s")",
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
        .lineLimit(1)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(14)
    .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 16))
  }
}
