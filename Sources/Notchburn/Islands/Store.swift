import AppKit
import Bridge
import OpenUI
import SwiftUI

#if SWIFT_PACKAGE
  typealias NotchStore = Store
#endif
struct Pin: Identifiable, Codable {
  var id = UUID()
  var title: String
  var program: String
  var state: String
  var target: Date?
  var paused: Double? = nil
  var duration: Double? = nil
  var original: Double? = nil
  var right: String
  var left: String
}
struct Turn {
  let pin: Pin
  let file: Extract?
  let cwd: URL?
  let offline: Bool
}
@MainActor @Observable final class Store {
  static let shared = Store()
  let surface = Surface()
  let data = Sources()
  var cutout = Cutout(safe: 0, gap: nil)
  var mode = Mode.idle { didSet { surface.position(self) } }
  @ObservationIgnored var openSettings: (() -> Void)?
  var bodyHeight: CGFloat = 172 { didSet { if mode.expanded { surface.position(self) } } }
  var focusID = 0
  var confirming = false
  var question = ""
  var title = ""
  var program = ""
  var notice = ""
  var busy = false
  var review = false
  var offline = true
  var drag = false
  var file: Extract?
  var cwd: URL?
  var fields = OpenUIState([:])
  var history: [Turn] = []
  var active: UUID?
  var renderID = UUID()
  var target: Date? { didSet { if target != oldValue { scheduleAlarm() } } }
  var paused: Double? = nil { didSet { if paused != oldValue { scheduleAlarm() } } }
  /// Briefly true when a timer completes; the island glows and chimes.
  var flash = false
  @ObservationIgnored var alarm: Task<Void, Never>?
  var duration: Double? = nil
  var original: Double? = nil
  var left = ""
  var right = ""
  var pins: [Pin] = []
  var run: Run?
  var current: Pin? { pins.first { $0.id == active } ?? pins.first }
  var keyPresent = false
  var endpoint = Config.endpoint
  var live: Bool { keyPresent || Config.local(endpoint) }
  @ObservationIgnored var work: Task<Void, Never>?
  @ObservationIgnored var hover: Task<Void, Never>?
  @ObservationIgnored var lastCycle = Date.distantPast
  @ObservationIgnored var server: Listener?
  @ObservationIgnored var firstToken: ContinuousClock.Instant?
  @ObservationIgnored var widgetLatency: Duration?
  var cliPending: Run?
  var pendingStatus = "?"
  var snapshot: Pin {
    Pin(
      id: active ?? UUID(), title: title, program: program, state: fields.json, target: target,
      paused: paused, duration: duration, original: original, right: right, left: left)
  }
  var expanded: Bool { mode.expanded }
  func start() {
    if let raw = UserDefaults.standard.data(forKey: "pins"),
      let saved = try? JSONDecoder().decode([Pin].self, from: raw)
    {
      pins = Array(saved.prefix(3))
    }
    if let pin = pins.first {
      restore(pin)
      mode = .island
    }
    keyPresent = Keyring.exists(endpoint)
    surface.setup(self)
    server = try? Listener { event in Task { @MainActor in Store.shared.receive(event) } }
    if server == nil { notice = "Command bridge unavailable." }
    if !UserDefaults.standard.bool(forKey: "welcomed") {
      UserDefaults.standard.set(true, forKey: "welcomed")
      show()
    }
  }
  func show(focus: Bool = true) {
    hover?.cancel()
    if !expanded { mode = program.isEmpty ? .prompt : .answer }
    surface.position(self, focus: focus)
  }
  func togglePanel() { if expanded && surface.panel.isKeyWindow { collapse() } else { show() } }
  func hoverChange(_ inside: Bool) {
    hover?.cancel()
    if inside && mode == .idle {
      mode = .peek
      NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
      hover = Task {
        try? await Task.sleep(for: .milliseconds(320))
        if !Task.isCancelled && mode == .peek && !drag { show(focus: false) }
      }
    } else if !inside && !drag
      && (mode == .peek || (mode == .prompt && !surface.panel.isKeyWindow && file == nil))
    {
      collapse()
    }
  }
  func savePins() { UserDefaults.standard.set(try? JSONEncoder().encode(pins), forKey: "pins") }
  func persist() {
    if let i = pins.firstIndex(where: { $0.id == active }), !busy {
      pins[i] = snapshot
      savePins()
    }
  }
  func collapse() {
    guard !confirming else { return }
    hover?.cancel()
    if busy { stop() }
    guard mode != .idle && mode != .island else { return }
    persist()
    if let pin = current, active != pin.id {
      remember()
      restore(pin)
    }
    mode = .rest(!pins.isEmpty || run != nil)
  }
  func recordTimer(_ seconds: Double, _ label: String) {
    guard seconds > 0, seconds < 32_503_680_000, !busy || seconds >= 1_000_000_000 else { return }
    if let t = firstToken, widgetLatency == nil { widgetLatency = t.duration(to: .now) }
    guard original != seconds else { return }
    original = seconds
    paused = nil
    target = Date(timeIntervalSince1970: seconds)
    duration = max(1, ceil(seconds - Date.now.timeIntervalSince1970))
    left = label
  }
  /// Schedules a single completion chime for the visible timer. Absolute targets mean the
  /// alarm still fires at the right moment after sleep, pause/resume or a restart.
  func scheduleAlarm() {
    alarm?.cancel()
    alarm = nil
    guard let date = target, paused == nil, date > .now, date.timeIntervalSinceNow < 2_678_400 else {
      return
    }
    alarm = Task { [weak self] in
      try? await Task.sleep(for: .seconds(date.timeIntervalSinceNow))
      guard let self, !Task.isCancelled, self.target == date, self.paused == nil else { return }
      self.ring()
    }
  }
  func ring() {
    NSSound(named: "Glass")?.play()
    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    notice = (left.nonempty ?? "Timer") + " complete"
    flash = true
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(1600))
      self?.flash = false
    }
  }
  func remainingText(_ date: Date, at now: Date) -> String {
    if let paused { return clock(now.addingTimeInterval(paused), at: now) }
    return clock(date, at: now)
  }
  func toggleTimer(at now: Date = .now) {
    guard let date = target else { return }
    if let paused {
      target = now.addingTimeInterval(paused)
      self.paused = nil
    } else if date > now {
      paused = date.timeIntervalSince(now)
    } else {
      restart(at: now)
    }
    persist()
  }
  func restart(at now: Date = .now) {
    guard let duration else { return }
    paused = nil
    target = now.addingTimeInterval(duration)
    persist()
  }
  func recordCompact(_ a: String, _ b: String) {
    left = String(a.prefix(32))
    right = String(b.prefix(80))
  }
  func pin() {
    guard !busy, !program.isEmpty else { return }
    if active != nil {
      unpin()
      return
    }
    guard pins.count < 3 else {
      notice = "Three pins already saved. Remove one first."
      return
    }
    guard program.utf8.count < 300000,
      confirm("Pin this answer?", "Its content and controls will be saved locally on this Mac.")
    else { return }
    let item = snapshot
    pins.append(item)
    active = item.id
    savePins()
    collapse()
  }
  func unpin() {
    guard let id = active, confirm("Remove this pin?", title) else { return }
    pins.removeAll { $0.id == id }
    active = nil
    savePins()
  }
  func cycle(throttle: Bool = false) {
    guard !pins.isEmpty else {
      show()
      return
    }
    if throttle && Date.now.timeIntervalSince(lastCycle) < 0.7 { return }
    lastCycle = .now
    if pins.count == 1 {
      show()
      return
    }
    persist()
    let i = pins.firstIndex(where: { $0.id == active }) ?? -1
    restore(pins[(i + 1) % pins.count])
  }
  func wake() {
    renderID = UUID()
    surface.position(self)
  }
  func remember() {
    persist()
    guard !program.isEmpty else { return }
    history.append(Turn(pin: snapshot, file: file, cwd: cwd, offline: offline))
    history = Array(history.suffix(6))
  }
  func restore(_ pin: Pin) {
    program = pin.program
    title = pin.title
    paused = pin.paused
    duration = pin.duration ?? pin.target.map { max(1, ceil($0.timeIntervalSinceNow)) }
    original = pin.original ?? pin.target?.timeIntervalSince1970
    target = pin.target
    right = pin.right
    left = pin.left
    active = pins.contains { $0.id == pin.id } ? pin.id : nil
    fields = (try? OpenUIState(json: pin.state)) ?? OpenUIState([:])
    file = nil
    cwd = nil
    offline = true
    renderID = UUID()
    notice = ""
    review = false
  }
  func back() {
    guard let last = history.popLast() else { return }
    stop()
    persist()
    restore(last.pin)
    file = last.file
    cwd = last.cwd
    offline = last.offline
    mode = .answer
  }
  func clear() {
    stop()
    remember()
    program = ""
    question = ""
    title = ""
    file = nil
    active = nil
    paused = nil
    duration = nil
    original = nil
    target = nil
    cwd = nil
    review = false
    notice = ""
    mode = .prompt
    show()
  }
  func stop() {
    work?.cancel()
    work = nil
    if busy {
      busy = false
      notice = "Stopped"
    }
  }
  func open(_ url: URL) {
    clear()
    notice = "Reading on this Mac…"
    work = Task {
      do {
        let item = try await Task.detached(priority: .userInitiated) { try await Extract.read(url) }
          .value
        try Task.checkCancellation()
        file = item
        notice = ""
        review = true
      } catch { if !Task.isCancelled { notice = error.localizedDescription } }
    }
  }
  func ask(_ text: String, example: Int? = nil, local: Bool = false, approved: Bool = false) {
    let q = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(3000))
    if example == nil && !local && live && file != nil && !approved {
      question = q
      review = true
      show()
      return
    }
    if let example {
      play(Examples.program(example), Examples.titles[example])
      return
    }
    if local || !live {
      if let file {
        play(file.local, file.name, attachment: file)
        return
      }
      guard let result = Examples.match(q) else {
        notice = "Offline examples only. Choose a shortcut or connect a model in Settings."
        return
      }
      play(result, q)
      return
    }
    guard !q.isEmpty || file != nil else { return }
    let previous =
      cwd == nil && !offline ? String(program.prefix(6000)) + "\n" + fields.json.prefix(2500) : ""
    let context = Client.context(q, file: file, previous: previous)
    startTurn(q.isEmpty ? "Review file" : q, file, false)
    work = Task {
      do {
        try await Client.stream(context, endpoint: endpoint) { part in
          if self.program.isEmpty { self.firstToken = .now }
          self.program += part
        }
        try Task.checkCancellation()
        busy = false
      } catch {
        if !Task.isCancelled {
          busy = false
          notice = error.localizedDescription
        }
      }
    }
  }
  func startTurn(_ name: String, _ attachment: Extract?, _ isLocal: Bool) {
    stop()
    remember()
    active = nil
    file = attachment
    cwd = nil
    fields = OpenUIState([:])
    question = ""
    notice = ""
    title = name
    left = ""
    right = ""
    paused = nil
    duration = nil
    original = nil
    target = nil
    program = ""
    offline = isLocal
    renderID = UUID()
    busy = true
    review = false
    mode = .answer
    firstToken = nil
    widgetLatency = nil
  }
  func play(_ source: String, _ name: String, attachment: Extract? = nil, directory: URL? = nil) {
    startTurn(name, attachment, true)
    cwd = directory
    work = Task {
      var rest = source[...]
      let step = max(6, source.count / 32)
      while !rest.isEmpty {
        if Task.isCancelled { return }
        if program.isEmpty { firstToken = .now }
        program += rest.prefix(step)
        rest = rest.dropFirst(step)
        try? await Task.sleep(for: .milliseconds(34))
      }
      if !Task.isCancelled { busy = false }
    }
  }
}
