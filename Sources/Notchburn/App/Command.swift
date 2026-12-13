import Bridge
import Foundation

struct Run {
  let id: UUID
  let name: String
  let started = Date()
  let directory: URL
  var log = ""
  var progress: String {
    let tail = String(log.suffix(1400))
    guard let r = tail.range(of: #"\b\d+\s*/\s*\d+\b"#, options: [.regularExpression, .backwards])
    else { return "Running" }
    return String(tail[r])
  }
  func result(_ code: String) -> String {
    let clean = log.replacingOccurrences(
      of: "\u{1b}\\[[0-9;]*[A-Za-z]", with: "", options: .regularExpression)
    let lines = clean.split(whereSeparator: \.isNewline).map { String($0.prefix(230)) }
    var ui = ["Heading(\(literal(name+" · exit "+code)))"]
    func count(_ term: String) -> Int? {
      let regex = try? NSRegularExpression(
        pattern: "(?i)(?:([0-9]+) +" + term + "\\b|(?:# +)?" + term + "[: ]+([0-9]+))")
      guard
        let match = regex?.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).last
      else { return nil }
      return [1, 2].compactMap { Range(match.range(at: $0), in: clean).flatMap { Int(clean[$0]) } }
        .first.map { min($0, 10_000_000) }
    }
    let errors = Array(
      lines.filter {
        $0.localizedCaseInsensitiveContains("fail") || $0.localizedCaseInsensitiveContains("error")
          || $0.contains("✕")
      }.suffix(8))
    if name.contains("test") || count("passed") != nil {
      let passed = count("passed") ?? count("pass")
      let failed = count("failed") ?? count("fail")
      if passed != nil || failed != nil {
        let p = passed ?? 0
        let f = failed ?? 0
        ui.append("TestRun(\(count("total") ?? p+f),\(p),\(f),\(literal(errors)))")
      } else {
        ui.append("Text(\"Test counts unavailable\")")
      }
    }
    let re = try? NSRegularExpression(pattern: #"([A-Za-z0-9_./@-]+\.[a-zA-Z0-9]+):(\d+)"#)
    var seen = Set<String>()
    for line in lines where seen.count < 8 {
      guard let m = re?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let a = Range(m.range(at: 1), in: line), let b = Range(m.range(at: 2), in: line)
      else { continue }
      let path = String(line[a])
      if seen.insert(path).inserted {
        ui.append("Text(\(literal(line)))")
        ui.append(
          "Button(\(literal("Open "+path+" · "+line[b])),@OpenInEditor(\(literal(path)),\(line[b])))"
        )
      }
    }
    if seen.isEmpty {
      ui.append(
        "Card([Text(\(literal((errors.isEmpty ? Array(lines.suffix(6)):errors).joined(separator:"\n").nonempty ?? "No output")))])"
      )
    }
    return "root = Stack([" + ui.joined(separator: ",") + "])"
  }
}
extension String { var nonempty: String? { isEmpty ? nil : self } }
extension Store {
  func receive(_ p: Packet) {
    switch p.type {
    case "start":
      guard let dir = p.directory, dir.hasPrefix("/") else { return }
      run = Run(id: p.id, name: p.body, directory: URL(fileURLWithPath: dir))
      if !expanded { mode = .island }
    case "chunk":
      guard var r = run, r.id == p.id else { return }
      r.log = String((r.log + p.body).suffix(40000))
      run = r
    case "end":
      guard let r = run, r.id == p.id, Int(p.body) != nil else { return }
      run = nil
      if review || busy || confirming || !question.isEmpty {
        cliPending = r
        notice = "Command complete. Open from the menu."
        pendingStatus = p.body
        return
      }
      play(r.result(p.body), r.name, directory: r.directory)
    default: break
    }
  }
}
