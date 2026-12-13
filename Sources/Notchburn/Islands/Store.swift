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
  @ObservationIgnored var flashID = UUID()
  /// An answer finished (or failed) while collapsed and has not been opened yet.
  var ready = false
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
  /// Full source of a local program being revealed, so it can finish instantly on collapse.
  @ObservationIgnored var revealing: String?
  /// Streamed text not yet published to `program`; flushed in small batches to avoid
  /// re-parsing and re-laying out the whole answer on every token.
  @ObservationIgnored var pendingDelta = ""
  @ObservationIgnored var lastFlush = ContinuousClock.now
  var cliPending: Run?
  /// A short message pushed by `nb --notify`, e.g. from an AI agent hook.
  var alert: String?
  /// The agent turn currently reported by `nb --activity` hooks, shown as a Live Activity.
  var agent: AgentRun?
  /// Runs by Claude Code session; `agent` is the one the island shows.
  @ObservationIgnored var agentRuns: [String: AgentRun] = [:]
  @ObservationIgnored var agentExpiry: Task<Void, Never>?
  /// The last finished turn, for the share card.
  @ObservationIgnored var lastReceipt: AgentRun?
  /// Pending agent permission requests, oldest first.
  var approvals: [Approval] = []
  @ObservationIgnored var modeBeforeApproval = Mode.idle
  @ObservationIgnored var focusBeforeApproval = false
  /// The height input for the island shape: answer height, or a diff preview's height.
  /// Measured height of the permission card's content, so the island always fits it.
  var approvalHeight: CGFloat = 150
  var shapeBody: CGFloat {
    mode == .approval ? approvalHeight : bodyHeight
  }
  @ObservationIgnored var alertTimer: Task<Void, Never>?
  /// The app that was in front before a dialog activated us, to hand focus back afterwards.
  @ObservationIgnored var previousApp: NSRunningApplication?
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
    do {
      // FIFO delivery keeps chunks and the final "end" packet in order.
      server = try Listener { event in
        DispatchQueue.main.async { MainActor.assumeIsolated { Store.shared.receive(event) } }
      }
    } catch BridgeError.busy {
      notice = "Another copy of Notchburn is running. Quit it to use nb here."
    } catch {
      notice = "Command bridge unavailable."
    }
    if !UserDefaults.standard.bool(forKey: "welcomed") {
      UserDefaults.standard.set(true, forKey: "welcomed")
      show()
    }
  }
  func show(focus: Bool = true) {
    // Answer the waiting agent first; the panel would hide its request.
    guard mode != .approval else { return }
    hover?.cancel()
    ready = false
    if !expanded { mode = program.isEmpty ? .prompt : .answer }
    surface.position(self, focus: focus)
  }
  func togglePanel() { if expanded && surface.panel.isKeyWindow { collapse() } else { show() } }
  func hoverChange(_ inside: Bool) {
    guard mode != .approval else { return }
    hover?.cancel()
    if inside && mode == .idle {
      mode = .peek
      // "Click to open" mode: hovering only previews; a click or the shortcut opens the panel.
      guard UserDefaults.standard.bool(forKey: "hoverOpens") else { return }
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
    // A permission request stays until it is answered or expires.
    guard !confirming, mode != .approval else { return }
    hover?.cancel()
    guard mode != .idle && mode != .island else { return }
    if busy {
      if let source = revealing {
        // Local programs are already complete: show all of it rather than a truncated widget.
        work?.cancel()
        program = source
        revealing = nil
        busy = false
      } else {
        // A live answer keeps streaming in the island; it glows when it is ready.
        mode = .island
        return
      }
    }
    persist()
    if let pin = current, active != pin.id {
      remember()
      restore(pin)
    }
    mode = .rest(!pins.isEmpty || run != nil || cliPending != nil || alert != nil || agent != nil)
  }
  func dismissAlert() {
    alert = nil
    alertTimer?.cancel()
    if mode == .island && !busy {
      mode = .rest(!pins.isEmpty || run != nil || cliPending != nil || agent != nil)
    }
  }
  func recordTimer(_ seconds: Double, _ label: String) {
    guard seconds > 0, seconds < 32_503_680_000, !busy || seconds >= 1_000_000_000 else { return }
    if let t = firstToken, widgetLatency == nil { widgetLatency = t.duration(to: .now) }
    guard original != seconds else { return }
    // Models sometimes emit a duration ("Countdown(1500, …)") instead of a Unix time.
    let absolute = seconds < 1_000_000_000 ? Date.now.timeIntervalSince1970 + seconds : seconds
    original = seconds
    paused = nil
    target = Date(timeIntervalSince1970: absolute)
    duration = max(1, ceil(absolute - Date.now.timeIntervalSince1970))
    left = label
  }
  /// Schedules a single completion chime for the visible timer. Absolute targets mean the
  /// alarm still fires at the right moment after sleep, pause/resume or a restart.
  func scheduleAlarm() {
    alarm?.cancel()
    alarm = nil
    guard let date = target, paused == nil, date > .now, date.timeIntervalSinceNow < 2_678_400
    else {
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
    notice = (left.nonempty ?? "Timer") + " complete"
    pulse()
  }
  /// Glow the island briefly and tap the trackpad, to draw the eye without stealing focus.
  func pulse() {
    NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
    let id = UUID()
    flashID = id
    flash = true
    Task { [weak self] in
      try? await Task.sleep(for: .milliseconds(1600))
      if self?.flashID == id { self?.flash = false }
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
    // Never switch pins under a streaming or unopened answer: it would be lost or mixed in.
    guard mode != .approval else { return }
    guard !pins.isEmpty, !busy, !ready else {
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
    // A waiting permission request owns the island until it is answered or expires.
    guard mode != .approval else { return }
    guard let last = history.popLast() else { return }
    stop()
    persist()
    // A pinned answer may have changed since it entered history; prefer its live state.
    restore(pins.first { $0.id == last.pin.id } ?? last.pin)
    file = last.file
    cwd = last.cwd
    offline = last.offline
    mode = .answer
  }
  func clear() {
    // A waiting permission request owns the island until it is answered or expires.
    guard mode != .approval else { return }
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
    fields = OpenUIState([:])
    offline = true
    left = ""
    right = ""
    review = false
    notice = ""
    mode = .prompt
    show()
  }
  func stop() {
    work?.cancel()
    work = nil
    revealing = nil
    pendingDelta = ""
    if busy {
      busy = false
      notice = "Stopped"
    }
  }
  func open(_ url: URL) {
    // A waiting permission request owns the island until it is answered or expires.
    guard mode != .approval else { return }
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
    // Field values can hold data copied from local-only tools (calendar, location, files),
    // so they are only sent back when the previous answer used none of them.
    let local = ["\"calendar\"", "\"eta\"", "\"file\"", "\"system\""].contains {
      program.contains($0)
    }
    let previous =
      cwd == nil && !offline && !program.isEmpty
      ? String(program.prefix(6000)) + (local ? "" : "\n" + fields.json.prefix(2500)) : ""
    let context = Client.context(q, file: file, previous: previous)
    startTurn(q.isEmpty ? "Review file" : q, file, false)
    work = Task {
      do {
        try await Client.stream(context, endpoint: endpoint) { part in
          if self.program.isEmpty && self.pendingDelta.isEmpty { self.firstToken = .now }
          self.pendingDelta += part
          // First token shows immediately; afterwards publish about 15 times a second.
          if self.program.isEmpty || self.lastFlush.duration(to: .now) > .milliseconds(66) {
            self.flushDelta()
          }
        }
        try Task.checkCancellation()
        flushDelta()
        finished()
      } catch {
        if !Task.isCancelled {
          flushDelta()
          busy = false
          notice = error.localizedDescription
          if !expanded {
            ready = true
            pulse()
          }
        }
      }
    }
  }
  func flushDelta() {
    guard !pendingDelta.isEmpty else { return }
    program += pendingDelta
    pendingDelta = ""
    lastFlush = .now
  }
  /// Called when an answer completes. If the user moved on, the island glows to say it is ready.
  func finished() {
    busy = false
    revealing = nil
    if !expanded {
      notice = "Answer ready"
      ready = true
      pulse()
    }
  }
  /// Opens a command result that finished while the user was busy.
  func openLastCommand() {
    // A waiting permission request owns the island until it is answered or expires.
    guard mode != .approval else { return }
    guard let r = cliPending else { return }
    cliPending = nil
    play(r.result(pendingStatus), r.name, directory: r.directory)
    show()
  }
  func startTurn(_ name: String, _ attachment: Extract?, _ isLocal: Bool) {
    // A waiting permission request owns the island until it is answered or expires.
    guard mode != .approval else { return }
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
    revealing = source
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
      if !Task.isCancelled { finished() }
    }
  }
}
