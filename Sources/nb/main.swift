import Bridge
import Darwin
import Foundation

let arguments = Array(CommandLine.arguments.dropFirst())
guard let name = arguments.first else {
  FileHandle.standardError.write(Data("Usage: nb <command> [arguments…]\n".utf8))
  exit(64)
}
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
    ["test", "build", "run", "check"].contains(arguments.dropFirst().first ?? "")
    ? " " + arguments[1] : ""
  sender.publish("start", command + suffix, directory: FileManager.default.currentDirectoryPath)
  task.standardOutput = streams[0].0
  task.standardError = streams[1].0
}
do { try task.run() } catch {
  sender?.publish("end", "127")
  FileHandle.standardError.write(Data("nb: unable to launch command\n".utf8))
  exit(127)
}
if let sender {
  for (pipe, output) in streams {
    group.enter()
    DispatchQueue.global().async {
      defer { group.leave() }
      let handle = pipe.fileHandleForReading
      while true {
        let bytes = handle.availableData
        if bytes.isEmpty { break }
        output.write(bytes)
        for offset in stride(from: 0, to: bytes.count, by: 900) {
          sender.publish(
            "chunk", String(decoding: bytes.dropFirst(offset).prefix(900), as: UTF8.self))
        }
      }
    }
  }
}
task.waitUntilExit()
group.wait()
let status = task.terminationStatus + (task.terminationReason == .uncaughtSignal ? 128 : 0)
sender?.publish("end", String(status))
exit(status)
