import Bridge
import Darwin
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
guard let name = arguments.first else {
  FileHandle.standardError.write(Data("Usage: nb <command> [arguments…]\n".utf8))
  exit(64)
}
if name == "--help" || name == "-h" {
  print(
    """
    nb — run a command and show its result in the Notchburn island.

    Usage: nb <command> [arguments…]
      nb npm test
      nb swift build

    Output, errors and the exit status are passed through unchanged.

    Usage: nb --ask [--timeout seconds]
      Claude Code permission hook. Shows the tool call in the island with Allow and
      Deny buttons and prints the decision. With no answer it prints nothing, so the
      normal terminal prompt appears:
      "PermissionRequest": [{"matcher": "*", "hooks": [{"type": "command", "command": "nb --ask"}]}]

    Usage: nb --activity
      Claude Code hook (UserPromptSubmit, PreToolUse, PostToolUse, Stop) that shows what the agent is
      doing as a Live Activity in the island, and a receipt when it finishes.

    Usage: nb --notify [message]
      Make the island glow with a message. Without a message, reads a JSON hook
      payload from stdin (Claude Code, Codex and similar agents), for example:
      "Stop": [{"hooks": [{"type": "command", "command": "nb --notify"}]}]
    """)
  exit(0)
}
/// Reads a short message out of an agent hook payload (Claude Code on stdin, Codex as argv).
func hookMessage(_ data: Data) -> String? {
  guard let hook = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
    return nil
  }
  let event = hook["hook_event_name"] as? String ?? hook["type"] as? String ?? ""
  if let message = hook["message"] as? String ?? hook["last-assistant-message"] as? String {
    return message
  }
  if event == "Stop" || event == "agent-turn-complete" { return "Agent finished" }
  return event.isEmpty ? "" : event
}
/// Masks values that look like secrets (tokens, keys, passwords) before anything is shown.
func masked(_ text: String) -> String {
  var out = text
  let rules: [(String, String)] = [
    (#"(?i)\b(bearer|basic|token)\s+[A-Za-z0-9._~+/=-]{6,}"#, "$1 •••"),
    (
      #"(?i)((api[_-]?key|access[_-]?token|token|secret|password|passwd|authorization)["']?\s*[:=]\s*["']?)[^\s"'&]+"#,
      "$1•••"
    ),
    (#"sk-[A-Za-z0-9_-]{10,}"#, "•••"), (#"gh[pousr]_[A-Za-z0-9_]{10,}"#, "•••"),
    (#"xox[abprs]-[A-Za-z0-9-]+"#, "•••"), (#"AKIA[0-9A-Z]{16}"#, "•••"),
    (#"eyJ[\w-]+\.[\w-]+\.[\w-]+"#, "•••"), (#"(?i)://[^/\s:@]+:[^@\s]+@"#, "://•••@"),
  ]
  for (pattern, template) in rules {
    out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
  }
  return out
}
/// Cuts a string to at most `limit` UTF-8 bytes on a character boundary.
func capped(_ text: String, _ limit: Int) -> String {
  var out = ""
  for ch in text {
    if out.utf8.count + String(ch).utf8.count > limit { break }
    out.append(ch)
  }
  return out
}
if name == "--activity" {
  // A Claude Code hook (UserPromptSubmit, PreToolUse, PostToolUse, Stop) that reports what the
  // agent is doing to the island. It never prints anything and always exits 0, so it can't
  // change a decision or slow the agent down. It sends no file contents, only the first line
  // of a command (before any heredoc), with secret-looking values masked.
  var ready = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
  guard isatty(STDIN_FILENO) == 0, poll(&ready, 1, 300) > 0,
    let hook = try? JSONSerialization.jsonObject(
      with: FileHandle.standardInput.readData(ofLength: 1 << 20)) as? [String: Any]
  else { exit(0) }
  var input: [String: Any] = [:]
  for (key, value) in hook["tool_input"] as? [String: Any] ?? [:] {
    guard ["file_path", "notebook_path", "command", "pattern", "url", "query"].contains(key),
      var text = value as? String
    else { continue }
    if key == "command" {
      text = String(text.split(separator: "\n", omittingEmptySubsequences: false).first ?? "")
      if let heredoc = text.range(of: "<<") { text = String(text[..<heredoc.lowerBound]) + "<<…" }
    }
    input[key] = capped(masked(text), 300)
  }
  var event: [String: Any] = [
    "event": hook["hook_event_name"] as? String ?? "",
    "session": capped(hook["session_id"] as? String ?? "", 100),
    "tool": capped(hook["tool_name"] as? String ?? "", 100), "input": input,
    "cwd": capped(hook["cwd"] as? String ?? "", 512),
    "message": capped(masked(hook["last_assistant_message"] as? String ?? ""), 400),
    "agent": "Claude Code",
  ]
  let bridge = ProcessInfo.processInfo.environment["NB_BRIDGE_DIR"].map { URL(fileURLWithPath: $0) }
  if let sender = Sender(folder: bridge) {
    func send() -> Bool {
      guard
        let body = try? JSONSerialization.data(
          withJSONObject: event, options: .withoutEscapingSlashes)
      else { return false }
      return sender.publish("activity", String(decoding: body, as: UTF8.self))
    }
    if !send() {
      // Too big after escaping: always deliver the event itself, without its details.
      event["input"] = [String: Any]()
      event["message"] = ""
      _ = send()
    }
  }
  exit(0)
}
if name == "--notify" {
  var text = arguments.dropFirst().joined(separator: " ")
  if text.hasPrefix("{"), let message = hookMessage(Data(text.utf8)) { text = message }
  if text.isEmpty, isatty(STDIN_FILENO) == 0 {
    // Never hang a hook: only read stdin if data (or EOF) arrives within half a second.
    var ready = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
    if poll(&ready, 1, 500) > 0 {
      let input = FileHandle.standardInput.readData(ofLength: 65536)
      text = hookMessage(input) ?? String(decoding: input, as: UTF8.self)
    }
  }
  text = text.trimmingCharacters(in: .whitespacesAndNewlines)
  guard !text.isEmpty else {
    if isatty(STDIN_FILENO) == 0 { exit(0) }  // empty hook payload: nothing to show
    FileHandle.standardError.write(Data("nb: nothing to notify\n".utf8))
    exit(64)
  }
  // Hooks must never fail the agent: exit 0 even if Notchburn is not running.
  Sender()?.publish("notify", String(text.prefix(280)))
  exit(0)
}
if name == "--ask" {
  // A Claude Code hook (PermissionRequest or PreToolUse): show the tool call in the island
  // and print the user's decision. Without an answer we print nothing and exit 0, so the
  // agent falls back to its normal prompt in the terminal. Never fails the agent.
  var timeout = 45.0
  if let i = arguments.firstIndex(of: "--timeout"), arguments.indices.contains(i + 1),
    let value = Double(arguments[i + 1])
  {
    timeout = min(590, max(5, value))
  }
  var ready = pollfd(fd: STDIN_FILENO, events: Int16(POLLIN), revents: 0)
  guard isatty(STDIN_FILENO) == 0, poll(&ready, 1, 2000) > 0,
    let hook = try? JSONSerialization.jsonObject(
      with: FileHandle.standardInput.readData(ofLength: 1 << 20)) as? [String: Any],
    let tool = hook["tool_name"] as? String
  else { exit(0) }
  let event = hook["hook_event_name"] as? String ?? "PermissionRequest"
  let input = hook["tool_input"] as? [String: Any] ?? [:]
  func field(_ keys: String...) -> String? {
    keys.lazy.compactMap { input[$0] as? String }.first { !$0.isEmpty }
  }
  var detail = ""
  if let data = try? JSONSerialization.data(
    withJSONObject: input, options: [.sortedKeys, .withoutEscapingSlashes])
  {
    detail = String(decoding: data, as: UTF8.self)
  }
  // Show what will actually run. Agent-written descriptions are never used as the summary.
  let summary: String
  switch tool {
  case "Bash": summary = field("command") ?? detail
  case "Edit", "MultiEdit", "Write", "Read", "NotebookEdit":
    summary = field("file_path", "notebook_path") ?? detail
  case "WebFetch": summary = field("url") ?? detail
  case "WebSearch": summary = field("query") ?? detail
  default: summary = detail.isEmpty ? tool : detail
  }
  // Structured fields let the app rate the risk and preview the change.
  let command = tool == "Bash" ? field("command") : nil
  // Read/Edit/Write use file_path; Grep, Glob and LS use path (Glob may only have a pattern).
  let file =
    field("file_path", "notebook_path", "path") ?? (tool == "Glob" ? field("pattern") : nil)
  let url = field("url")
  // The diff is made here, on the full edit, before anything is cut to fit the datagram.
  var diff: LineDiff?
  switch tool {
  case "Edit": diff = LineDiff.make(old: field("old_string") ?? "", new: field("new_string") ?? "")
  case "Write": diff = LineDiff.make(old: "", new: field("content") ?? "")
  case "MultiEdit":
    let edits = input["edits"] as? [[String: Any]] ?? []
    diff = LineDiff.make(
      old: edits.compactMap { $0["old_string"] as? String }.joined(separator: "\n"),
      new: edits.compactMap { $0["new_string"] as? String }.joined(separator: "\n"))
  default: break
  }
  // "Always allow": only ever echo one of Claude Code's own suggestions, and only when it is a
  // single, exact allow rule for this tool, kept on this Mac (never a whole tool, a wildcard
  // or prefix rule, a mode change, new directories, or the shared project settings file).
  var always: [String: Any]?
  var alwaysRule = ""
  var alwaysSession = false
  for entry in hook["permission_suggestions"] as? [[String: Any]] ?? [] {
    guard entry["type"] as? String == "addRules", entry["behavior"] as? String == "allow",
      let destination = entry["destination"] as? String,
      ["session", "localSettings"].contains(destination),
      let rules = entry["rules"] as? [[String: Any]], rules.count == 1,
      rules[0]["toolName"] as? String == tool,
      let content = rules[0]["ruleContent"] as? String, !content.isEmpty, content.count <= 200,
      !content.contains("*"), !content.contains("\n")
    else { continue }
    always = entry
    alwaysRule = content
    alwaysSession = destination == "session"
    break
  }
  // NB_BRIDGE_DIR points at another bridge folder (used by the test suite).
  let bridge = ProcessInfo.processInfo.environment["NB_BRIDGE_DIR"].map { URL(fileURLWithPath: $0) }
  guard let sender = Sender(folder: bridge) else { exit(0) }
  // Fit the request into one datagram by its encoded size. Cutting the tooltip or the diff
  // preview is fine; cutting the command itself marks the request unsafe, and the app then
  // refuses to allow it from the notch (only Deny or the terminal).
  var shownSummary = summary
  var shownDetail = String(detail.prefix(3000))
  var diffLines =
    diff.map { Array($0.wire.prefix(120)).map { [$0[0], String($0[1].prefix(400))] } } ?? []
  var diffCut = (diff?.partial ?? false) || (diff.map { $0.lines.count > 120 } ?? false)
  var truncated = false
  func encode() -> String? {
    var request: [String: Any] = [
      "agent": "Claude Code", "tool": tool, "summary": shownSummary, "detail": shownDetail,
      "cwd": hook["cwd"] as? String ?? "", "timeout": timeout, "truncated": truncated,
      "session": hook["session_id"] as? String ?? "",
    ]
    if let command {
      request["command"] = command.count <= shownSummary.count ? command : shownSummary
    }
    if let file { request["file"] = file }
    if let url { request["url"] = url }
    if let diff {
      request["diff"] = diffLines
      request["added"] = diff.added
      request["removed"] = diff.removed
      request["diff_cut"] = diffCut
      request["write"] = tool == "Write"
    }
    if always != nil {
      request["always_rule"] = alwaysRule
      request["always_session"] = alwaysSession
    }
    return (try? JSONSerialization.data(withJSONObject: request, options: .withoutEscapingSlashes))
      .map { String(decoding: $0, as: UTF8.self) }
  }
  var body = encode()
  while let current = body, !sender.fits(ask: current) {
    if !shownDetail.isEmpty {
      shownDetail = shownDetail.count < 128 ? "" : String(shownDetail.prefix(shownDetail.count / 2))
    } else if diffLines.count > 4 {
      diffCut = true
      diffLines = Array(diffLines.prefix(diffLines.count / 2))  // drop whole lines from the end
    } else if shownSummary.count > 64 {
      truncated = true
      shownSummary = String(shownSummary.prefix(shownSummary.count / 2)) + " …(cut)"
    } else {
      body = nil
      break
    }
    body = encode()
  }
  // If Claude Code gives up on the hook, remove our reply socket on the way out.
  var stops: [DispatchSourceSignal] = []
  for sig in [SIGTERM, SIGINT, SIGHUP] {
    signal(sig, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
    source.setEventHandler { @Sendable in
      // Runs on a background queue while the main thread waits in recv().
      if let path = Sender.pendingReply { unlink(path) }
      _exit(0)
    }
    source.resume()
    stops.append(source)
  }
  guard let body, let verdict = sender.ask(body, timeout: timeout) else { exit(0) }
  let reason = "Decided in the Notchburn notch"
  var output: [String: Any]?
  switch (event, verdict) {
  case ("PreToolUse", "allow"), ("PreToolUse", "deny"), ("PreToolUse", "ask"):
    output = [
      "hookEventName": "PreToolUse", "permissionDecision": verdict,
      "permissionDecisionReason": reason,
    ]
  case (_, "allow"):
    output = ["hookEventName": "PermissionRequest", "decision": ["behavior": "allow"]]
  case ("PermissionRequest", "always") where always != nil:
    // Echo Claude Code's own suggestion back, as documented, to save the allow rule.
    output = [
      "hookEventName": "PermissionRequest",
      "decision": ["behavior": "allow", "updatedPermissions": [always!]],
    ]
  case (_, "deny"):
    output = [
      "hookEventName": "PermissionRequest",
      "decision": ["behavior": "deny", "message": "The user denied this in the Notchburn notch."],
    ]
  default:
    output = nil  // "ask": let the terminal prompt handle it
  }
  if let output,
    let data = try? JSONSerialization.data(withJSONObject: ["hookSpecificOutput": output])
  {
    FileHandle.standardOutput.write(data + Data("\n".utf8))
  }
  exit(0)
}
// Writing to a closed pipe (e.g. `nb cmd | head`) must not kill us before we report the end.
signal(SIGPIPE, SIG_IGN)
let sender = Sender()
let command = URL(fileURLWithPath: name).lastPathComponent
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
task.arguments = ["--"] + arguments
task.standardInput = FileHandle.standardInput
let group = DispatchGroup()
let streams = [(Pipe(), FileHandle.standardOutput), (Pipe(), FileHandle.standardError)]
if let sender {
  let suffix =
    ["test", "build", "run", "check", "lint"].contains(arguments.dropFirst().first ?? "")
    ? " " + arguments[1] : ""
  sender.publish("start", command + suffix, directory: FileManager.default.currentDirectoryPath)
  task.standardOutput = streams[0].0
  task.standardError = streams[1].0
}
do { try task.run() } catch {
  sender?.publish("end", "127")
  FileHandle.standardError.write(Data("nb: unable to launch \(name)\n".utf8))
  exit(127)
}
// Foundation starts the child in its own process group, so the terminal's Ctrl-C reaches
// only us. Forward every interrupt to the child's group and keep running until it exits,
// so the final "end" packet is always sent.
var handlers: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGQUIT, SIGTERM, SIGHUP] {
  signal(sig, SIG_IGN)
  let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
  source.setEventHandler {
    let pid = task.processIdentifier
    if kill(-pid, sig) != 0 { kill(pid, sig) }
  }
  source.resume()
  handlers.append(source)
}
if let sender {
  for (pipe, output) in streams {
    group.enter()
    DispatchQueue.global().async {
      defer { group.leave() }
      let handle = pipe.fileHandleForReading
      var carry = UTF8Carry()
      while true {
        let bytes = handle.availableData
        if bytes.isEmpty { break }
        output.write(bytes)
        sender.publishOutput(carry.feed(bytes))
      }
      let tail = carry.flush()
      if !tail.isEmpty { sender.publishOutput(tail) }
    }
  }
}
task.waitUntilExit()
group.wait()
let status =
  task.terminationReason == .uncaughtSignal
  ? 128 + task.terminationStatus : task.terminationStatus
sender?.publish("end", String(status))
exit(status)
