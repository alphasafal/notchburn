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
if name == "--notify" {
  var text = arguments.dropFirst().joined(separator: " ")
  if text.isEmpty, isatty(STDIN_FILENO) == 0 {
    let input = FileHandle.standardInput.readData(ofLength: 65536)
    if let hook = try? JSONSerialization.jsonObject(with: input) as? [String: Any] {
      let event = hook["hook_event_name"] as? String ?? ""
      text =
        (hook["message"] as? String)
        ?? (event == "Stop" ? "Agent finished" : event.isEmpty ? "" : event)
    } else {
      text = String(decoding: input, as: UTF8.self)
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
// Like `time` and `env`: let the child decide how to handle Ctrl-C, and forward termination
// signals, so we always outlive it long enough to send the final "end" packet.
var handlers: [DispatchSourceSignal] = []
for sig in [SIGINT, SIGQUIT] { signal(sig, SIG_IGN) }
for sig in [SIGTERM, SIGHUP] {
  signal(sig, SIG_IGN)
  let source = DispatchSource.makeSignalSource(signal: sig, queue: .main)
  source.setEventHandler { kill(task.processIdentifier, sig) }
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
