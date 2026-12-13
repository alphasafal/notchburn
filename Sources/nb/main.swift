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
    """)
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
