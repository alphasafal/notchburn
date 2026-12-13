import Bridge
import Foundation
import OpenUILang
import SwiftUI

#if SWIFT_PACKAGE
  @testable import Notchburn
#endif
#if !SWIFT_PACKAGE
  typealias NotchStore = Store
#endif
@MainActor enum Checks {
  static func run() async throws {
    let library = try Library(json: LangText(Catalog.library.specJSON))
    var count = 0
    func check(_ condition: Bool, _ name: String) throws {
      if !condition { throw Problem("Failed: " + name) }
      count += 1
    }
    try check(Mode.rest(false) == .idle && Mode.rest(true) == .island, "Resting states")
    let fallback = Cutout(safe: 0, gap: nil)
    let notch = Cutout(safe: 36, gap: 180)
    try check(fallback.width == 114 && notch.size(.idle, body: 0).width == 180, "Cutouts")
    try check(notch.size(.answer, body: 600).height <= 420, "Bounded panel")
    try check(
      Config.url("http://example.org/v1") == nil && Config.url("http://localhost:11434/v1") != nil,
      "Endpoint isolation")
    try check(Config.url("https://secret@host.com") == nil, "URL credentials")
    try check(
      Client.delta(#"data: {"choices":[{"delta":{"content":"abc"}}]}"#) == "abc", "Streaming data")
    try check(Client.delta("data: [DONE]") == nil, "Stream end")
    try check(
      Extract.parse("a,b\r\n1,\"two, three\"\r\n4,\"a\"\"b\"", separator: ",") == [
        ["a", "b"], ["1", "two, three"], ["4", "a\"b"],
      ], "Quoted CSV")
    try check(Extract.parse("a\tb\n1\t2", separator: "\t").count == 2, "TSV")
    let root = FileManager.default.temporaryDirectory.appendingPathComponent(
      UUID().uuidString, isDirectory: true)
    let fm = FileManager.default
    try fm.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let folder = root.appendingPathComponent("project", isDirectory: true)
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let csv = folder.appendingPathComponent("values.csv")
    try Data("month,orders,sales\nJan,10,1200\nFeb,15,2400".utf8).write(to: csv)
    let table = try await Extract.read(csv)
    try check(table.rows.count == 3 && table.text.contains("sum 3600"), "CSV statistics")
    let receipt = root.appendingPathComponent("bill.pdf")
    var page = CGRect(x: 0, y: 0, width: 420, height: 360)
    guard let pdf = CGContext(receipt as CFURL, mediaBox: &page, nil) else {
      throw Problem("PDF creation")
    }
    pdf.beginPDFPage(nil)
    for (label, y, size) in [
      ("NOTCHBURN   /   SAMPLE BILL", 300, 16), ("Dinner for four", 250, 24),
      ("Subtotal   INR 1,200", 190, 16), ("Service and tax   INR 140", 160, 16),
      ("Grand Total: INR 1,340.00", 95, 22),
    ] {
      pdf.textPosition = CGPoint(x: 32, y: y)
      let text = NSAttributedString(
        string: label,
        attributes: [.font: NSFont.systemFont(ofSize: CGFloat(size), weight: .medium)])
      CTLineDraw(CTLineCreateWithAttributedString(text), pdf)
    }
    pdf.endPDFPage()
    pdf.closePDF()
    let bill = try await Extract.read(receipt)
    if let output = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
      try Data(contentsOf: receipt).write(
        to: URL(fileURLWithPath: output).appendingPathComponent("dinner-bill.pdf"))
    }
    try check(bill.total == 1340, "Bill amount")
    let escape = root.appendingPathComponent("outside")
    try Data().write(to: escape)
    try fm.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: escape)
    try check(Access.resolve("values.csv", in: folder) != nil, "File inside project")
    try check(
      Access.resolve("../outside", in: folder) == nil && Access.resolve("link", in: folder) == nil
        && Access.resolve("values.csv", in: nil) == nil, "Path traversal and symlinks")
    let p = Packet(token: "test", id: UUID(), type: "start", body: "npm test")
    let bytes = try JSONEncoder().encode(p)
    try check(
      Packet.check(bytes, token: "test")?.body == "npm test"
        && Packet.check(bytes, token: "other") == nil, "Authentication")
    try check(Packet.check(Data(repeating: 0, count: 8193), token: "test") == nil, "Packet cap")
    let run = Run(
      id: p.id, name: p.body, directory: folder,
      log: "42/120\nFAIL src/demo.ts:12:4\nTests: 1 failed, 41 passed, 42 total")
    try check(
      run.progress == "42/120" && run.result("1").contains("TestRun(42,41,1"), "Test summary")
    let date = Date(timeIntervalSince1970: 2_000_000_000)
    let item = Pin(
      title: "Focus", program: Examples.timer(30, label: "Focus", at: date), state: "{}",
      target: date.addingTimeInterval(30), right: "", left: "")
    let loaded = try JSONDecoder().decode(Pin.self, from: JSONEncoder().encode(item))
    try check(
      clock(loaded.target ?? date, at: date) == "00:30" && clock(date, at: date) == "Done",
      "Persisted target")
    try check(
      Examples.program(3).contains(", 5)") && Examples.program(3).contains("Query("), "Refresh")
    let cases =
      Examples.titles.indices.map { Examples.program($0) } + [
        table.local, bill.local, run.result("1"),
      ]
    for source in cases {
      let parsed = library.parse(LangText(source))
      try check(
        parsed.meta.errors.isEmpty && parsed.meta.unresolved.isEmpty
          && parsed.root?.typeName == "Stack", "Program: " + String(describing: parsed.meta.errors))
      for width in [1, 3, 11, Int.random(in: 12...30)] {
        var stream = library.stream()
        var rest = source[...]
        while !rest.isEmpty {
          _ = stream.push(LangText(String(rest.prefix(width))))
          rest = rest.dropFirst(width)
        }
        let result = stream.finish()
        try check(
          result.root?.typeName == parsed.root?.typeName && result.meta.errors.isEmpty
            && result.meta.statementCount == parsed.meta.statementCount, "Chunking")
      }
    }
    try check(
      !library.parse("root = Stack([Unsupported(123)])").meta.errors.isEmpty, "Unknown component")
    let tall = Cutout(safe: 60, gap: 245)
    try check(
      tall.size(.answer, body: 800).height == 420 && tall.header > tall.height, "Tall cutout")
    _ = NSApplication.shared
    let timer = NotchStore()
    timer.restore(loaded)
    timer.duration = 30
    timer.toggleTimer(at: date.addingTimeInterval(8))
    try check(
      timer.paused == 22 && timer.remainingText(date, at: date.addingTimeInterval(200)) == "00:22",
      "Pause remains stable")
    let saved = try JSONDecoder().decode(Pin.self, from: JSONEncoder().encode(timer.snapshot))
    timer.restore(saved)
    timer.recordTimer(date.timeIntervalSince1970 + 30, "Focus")
    try check(timer.paused == 22 && timer.duration == 30, "Reload paused pin")
    timer.toggleTimer(at: date.addingTimeInterval(200))
    try check(timer.paused == nil && timer.target == date.addingTimeInterval(222), "Resume")
    timer.restart(at: date)
    try check(timer.target == date.addingTimeInterval(30), "Restart")
    timer.toggleTimer(at: date.addingTimeInterval(50))
    try check(timer.target == date.addingTimeInterval(80), "Replay expired timer")
    try check(Plot.nearest(x: 336, width: 420, count: 7) == 5, "Saturday chart selection")
    try check(
      Plot.nearest(x: 420, width: 420, count: 7) == 6
        && Plot.nearest(x: 0, width: 420, count: 7) == 0, "Chart edges")
    try check(
      Plot.nearest(x: 30, width: 420, count: 0) == nil
        && Plot.nearest(x: 100, width: 420, count: 1) == 0, "Sparse chart")
    print("Passed", count, "checks")
  }
  static func render() async throws {
    _ = NSApplication.shared
    let s = NotchStore.shared
    s.mode = .prompt
    let window = NSPanel(
      contentRect: NSRect(x: 0, y: 0, width: 520, height: 418),
      styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isOpaque = false
    window.backgroundColor = .clear
    let host = NSHostingView(rootView: NotchView(model: s))
    host.sizingOptions = []
    window.contentView = host
    window.alphaValue = 0
    window.orderBack(nil)
    for i in -1..<6 {
      s.mode = i < 0 ? .prompt : .answer
      if i == 5 {
        s.mode = .island
        s.left = "Deep focus"
        s.target = Date.now.addingTimeInterval(1500)
      } else if i >= 0 {
        s.title = Examples.titles[i]
        s.program = Examples.program(i)
        s.renderID = UUID()
      }
      try await Task.sleep(for: .milliseconds(450))
      window.setContentSize(s.cutout.size(s.mode, body: s.bodyHeight))
      try await Task.sleep(for: .milliseconds(150))
      host.layoutSubtreeIfNeeded()
      guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else {
        throw Problem("Cannot render")
      }
      host.cacheDisplay(in: host.bounds, to: rep)
      guard let png = rep.representation(using: .png, properties: [:]) else {
        throw Problem("No snapshot")
      }
      print(i, host.bounds, s.bodyHeight, png.count)
      guard png.count > (i == 5 ? 600 : 5000), host.bounds.height <= 420 else {
        throw Problem("Empty or oversized snapshot \(i)")
      }
      if let output = ProcessInfo.processInfo.environment["SNAPSHOT_DIR"] {
        try png.write(to: URL(fileURLWithPath: output).appendingPathComponent("native\(i).png"))
      }
    }
    s.mode = .prompt
    s.program = ""
    s.target = nil
    window.setContentSize(CGSize(width: 520, height: 260))
    s.play(Examples.program(0), "Focus timer")
    try await Task.sleep(for: .milliseconds(1600))
    if let latency = s.widgetLatency { print("Time to first countdown:", latency) }
    print("Stream diagnostics", s.busy, s.program.count, s.target as Any)
    guard !s.busy, s.target != nil else { throw Problem("No streamed countdown") }
    window.orderOut(nil)
  }
}
