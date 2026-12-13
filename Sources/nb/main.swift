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
