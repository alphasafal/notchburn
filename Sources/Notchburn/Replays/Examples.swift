import Foundation

struct Problem: LocalizedError {
  var message: String
  init(_ message: String) { self.message = message }
  var errorDescription: String? { message }
}
func literal<T: Encodable>(_ value: T) -> String {
  (try? String(decoding: JSONEncoder().encode(value), as: UTF8.self)) ?? "null"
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
  static func match(_ question: String) -> String? {
    let q = question.lowercased()
    if q.contains("bill") || q.contains("split") { return program(1) }
    if q.contains("sales") || q.contains("chart") { return program(2) }
    if q.contains("mac") || q.contains("cpu") || q.contains("system") { return program(3) }
    if q.contains("dinner") || q.contains("toit") || q.contains("leave") { return program(4) }
    if q.contains("timer") || q.contains("focus") || q.contains("minute") {
      let n = min(86400, Int(q.split(whereSeparator: { !$0.isNumber }).first ?? "25") ?? 25)
      return timer(min(86400, max(1, n * (q.contains("second") ? 1 : 60))), label: "Focus")
    }
    return nil
  }
}
