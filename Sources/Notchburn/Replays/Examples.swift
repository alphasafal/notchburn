import Foundation

struct Problem: LocalizedError {
  var message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
/// Encodes a value as an OpenUI Lang literal. Always use this for untrusted text: JSON string
/// escaping keeps file contents, terminal output and model text from becoming program code.
func literal<T: Encodable>(_ value: T) -> String {
  let encoder = JSONEncoder()
  encoder.outputFormatting = .withoutEscapingSlashes
  return (try? String(decoding: encoder.encode(value), as: UTF8.self)) ?? "null"
}
enum Examples {
  static let titles = ["Focus timer", "Split a bill", "Weekly sales", "Mac status", "Plan dinner"]
  static let icons = ["timer", "person.2", "chart.bar", "cpu", "fork.knife"]
  static func timer(_ seconds: Int, label: String, at now: Date = .now) -> String {
    "root = Stack([Countdown(\(Int(now.timeIntervalSince1970)+seconds), \(literal(label)))])"
  }
  static func program(_ index: Int, at now: Date = .now) -> String {
    switch index {
    case 1:
      return "root = Stack([Split(2460, $people)])\n$people = 4"
    case 2:
      return
        "root = Stack([Spreadsheet([\"Day\",\"Orders\",\"Revenue\"], [[\"Mon\",\"15\",\"2100\"],[\"Tue\",\"26\",\"3520\"],[\"Wed\",\"18\",\"3120\"],[\"Thu\",\"39\",\"4260\"],[\"Fri\",\"33\",\"3820\"],[\"Sat\",\"44\",\"6340\"],[\"Sun\",\"37\",\"5980\"]], $column)])\n$column = \"Revenue\""
    case 3:
      return
        "root = Stack([Heading(\"Your Mac\"), Card([Text(status)]), IslandCompact(\"Mac\",status)])\nstatus = Query(\"system\", {}, \"Reading…\", 5)"
    case 4:
      return
        "root = Stack([Text(\"Toit   ·   28 min drive   ·   24°C   ·   Sample trip\"),Countdown(\(Int(now.timeIntervalSince1970)+1740),\"Leave in\")])"
    default: return timer(1500, label: "Deep focus", at: now)
    }
  }
  /// Parses durations such as "90 seconds", "1.5 min", "1h 30m" or "25 minute timer".
  static func duration(_ q: String) -> Int? {
    guard
      let re = try? NSRegularExpression(
        pattern: #"(\d+(?:\.\d+)?)\s*(hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)\b"#)
    else { return nil }
    var total = 0.0
    for m in re.matches(in: q, range: NSRange(q.startIndex..., in: q)) {
      guard let a = Range(m.range(at: 1), in: q), let b = Range(m.range(at: 2), in: q),
        let value = Double(q[a])
      else { continue }
      let unit = q[b]
      total += value * (unit.hasPrefix("h") ? 3600 : unit.hasPrefix("m") ? 60 : 1)
    }
    return total > 0 ? Int(min(86400, total.rounded())) : nil
  }
  static func match(_ question: String) -> String? {
    let q = question.lowercased()
    let words = ["timer", "focus", "pomodoro", "countdown", "break", "remind"]
    let timerWords = words.contains { q.contains($0) }
    // "25 min", "90 seconds": the whole question is just a duration.
    let onlyDuration =
      q.trimmingCharacters(in: .whitespaces).range(
        of: #"^(?:\d+(?:\.\d+)?\s*[a-z]+\s*)+$"#, options: .regularExpression) != nil
    let label = q.contains("focus") ? "Focus" : q.contains("break") ? "Break" : "Timer"
    if let seconds = duration(q), timerWords || onlyDuration {
      return timer(max(1, seconds), label: label)
    }
    if timerWords, let n = q.split(whereSeparator: { !$0.isNumber }).first.flatMap({ Int($0) }) {
      return timer(min(86400, max(1, n * 60)), label: label)  // "focus for 45" means minutes
    }
    if q.contains("bill") || q.contains("split") { return program(1) }
    if q.contains("sales") || q.contains("chart") { return program(2) }
    if q.contains("mac") || q.contains("cpu") || q.contains("system") { return program(3) }
    if q.contains("dinner") || q.contains("toit") || q.contains("leave") { return program(4) }
    if q.contains("timer") || q.contains("focus") || q.contains("pomodoro") {
      return timer(1500, label: "Focus")
    }
    return nil
  }
}
