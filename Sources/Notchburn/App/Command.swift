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
    // Runners print per-file lines before the summary; prefer the last line that reads like
    // a summary (mentions passed or failed together with a count) and read every term from it.
    let summary =
      lines.last { line in
        let l = line.lowercased()
        return (l.contains("passed") || l.contains("failed") || l.contains("test result"))
          && line.range(of: #"[0-9]"#, options: .regularExpression) != nil
          && (l.contains("tests") || l.contains("test result") || l.contains("passed,")
            || l.contains("failed,") || l.contains("passing") || l.contains("failing"))
      } ?? clean
    func count(_ term: String, in text: String? = nil) -> Int? {
      let source = text ?? summary
      let regex = try? NSRegularExpression(
        pattern: "(?i)(?:([0-9]{1,8}) +" + term + "\\b|(?:# +)?" + term + "[: ]+([0-9]{1,8}))")
      guard
        let match = regex?.matches(in: source, range: NSRange(source.startIndex..., in: source))
          .last
      else { return text == nil && summary != clean ? count(term, in: clean) : nil }
      return [1, 2].compactMap {
        Range(match.range(at: $0), in: source).flatMap { Int(source[$0]) }
      }
      .first
    }
    // XCTest: "Executed 12 tests, with 1 failure"
    func xctest() -> (Int, Int)? {
      guard
        let re = try? NSRegularExpression(
          pattern: #"Executed ([0-9]{1,8}) tests?, with ([0-9]{1,8}) failures?"#),
        let m = re.matches(in: clean, range: NSRange(clean.startIndex..., in: clean)).last,
        let a = Range(m.range(at: 1), in: clean), let b = Range(m.range(at: 2), in: clean),
        let total = Int(clean[a]), let failed = Int(clean[b])
      else { return nil }
      return (total, failed)
    }
    let errors = Array(
      lines.filter {
        $0.localizedCaseInsensitiveContains("fail") || $0.localizedCaseInsensitiveContains("error")
          || $0.contains("✕")
      }.suffix(8))
    if let (total, failed) = xctest() {
      ui.append("TestRun(\(total),\(total - min(total, failed)),\(failed),\(literal(errors)))")
    } else if name.contains("test") || count("passed") != nil {
      let passed = count("passed") ?? count("passing") ?? count("pass")
      let failed = count("failed") ?? count("failing") ?? count("fail")
      if passed != nil || failed != nil {
        let p = passed ?? 0
        let f = failed ?? 0
        ui.append("TestRun(\(count("total") ?? p+f),\(p),\(f),\(literal(errors)))")
      } else {
        ui.append("Text(\"Test counts unavailable\")")
      }
    }
    // file:line locations, but not URLs or host:port pairs such as 192.168.1.5:5173.
    let re = try? NSRegularExpression(
      pattern:
        #"(?<![:/\w])((?:[A-Za-z0-9_@.-]+/)*[A-Za-z0-9_@-][A-Za-z0-9_@.-]*\.[A-Za-z][A-Za-z0-9]{0,9}):([0-9]{1,7})\b"#
    )
    var seen = Set<String>()
    for line in lines where seen.count < 8 {
      guard let m = re?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
        let a = Range(m.range(at: 1), in: line), let b = Range(m.range(at: 2), in: line),
        let number = Int(line[b]), number > 0
      else { continue }
      let path = String(line[a])
      if seen.insert(path).inserted {
        ui.append("Text(\(literal(line)))")
        ui.append(
          "Button(\(literal("Open \(path) · \(number)")),@OpenInEditor(\(literal(path)),\(number)))"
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
    case "notify":
      let text = String(p.body.prefix(140))
      alert = text
      notice = text
      if !expanded { mode = .island }
      pulse()
      alertTimer?.cancel()
      alertTimer = Task { [weak self] in
        try? await Task.sleep(for: .seconds(12))
        guard let self, !Task.isCancelled, self.alert == text else { return }
        self.dismissAlert()
      }
    case "chunk":
      guard var r = run, r.id == p.id else { return }
      r.log = String((r.log + p.body).suffix(40000))
      run = r
    case "end":
      guard let r = run, r.id == p.id, Int(p.body) != nil else { return }
      run = nil
      // Only replace what is on screen when the user is idle in an empty panel.
      if expanded && !(review || busy || confirming || !question.isEmpty || !program.isEmpty) {
        play(r.result(p.body), r.name, directory: r.directory)
        return
      }
      // Otherwise park the result in the island, like a Live Activity, and never cover the screen.
      cliPending = r
      pendingStatus = p.body
      if expanded {
        notice = "\(r.name) finished · exit \(p.body). Open it from the island or menu."
      } else {
        mode = .island
        pulse()
      }
    default: break
    }
  }
}
