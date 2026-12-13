import AppKit
import Bridge
import SwiftUI

/// A tool call an AI agent wants to make, waiting for the user's decision in the island.
struct Approval: Identifiable {
  enum Verdict: String {
    case allow, deny
    /// Let the agent's own prompt (in the terminal) handle it.
    case ask
  }
  /// How long the buttons stay inert after a card comes to the front.
  static let arming: TimeInterval = 0.7
  let id = UUID()
  let packet: Packet
  let agent: String
  let tool: String
  /// The text to judge, with control, format and bidi characters made visible.
  let summary: String
  let detail: String
  let folder: String
  let deadline: Date
  /// True when the requester cut the input or it contained hidden characters. Such requests
  /// can't be allowed from the notch: what you see might not be what runs.
  let unsafe: Bool
  /// Buttons ignore clicks until this moment. Reset each time the card comes to the front,
  /// so a click aimed at the previous card can never land on this one.
  var armed: Date
  /// Parses an `nb --ask` packet body. All text is untrusted and shown verbatim.
  static func parse(_ packet: Packet, now: Date = .now) -> Approval? {
    guard let data = packet.body.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    func text(_ key: String) -> String? { (obj[key] as? String)?.nonempty }
    let rawSummary = text("summary") ?? "(no details)"
    let (summary, hidden) = reveal(String(rawSummary.prefix(2000)))
    let timeout = min(600, max(5, obj["timeout"] as? Double ?? 45))
    return Approval(
      packet: packet, agent: String((text("agent") ?? "Agent").prefix(40)),
      tool: String((text("tool") ?? "a tool").prefix(60)), summary: summary,
      detail: reveal(String((text("detail") ?? "").prefix(4000))).0,
      folder: text("cwd").map { URL(fileURLWithPath: $0).lastPathComponent } ?? "",
      // Expire a second before the requester gives up, so a late click can't be "lost".
      deadline: now.addingTimeInterval(timeout - 1),
      unsafe: hidden || rawSummary.count > 2000 || (obj["truncated"] as? Bool ?? false),
      armed: now.addingTimeInterval(arming))
  }
  /// Replaces characters that render invisibly or reorder text (newlines, tabs, ANSI escapes,
  /// zero-width and bidi controls) with visible markers. Returns whether any were found.
  static func reveal(_ text: String) -> (String, Bool) {
    var out = ""
    var found = false
    for scalar in text.unicodeScalars {
      switch scalar {
      case "\n":
        out += "⏎"
        found = true
      case "\t":
        out += "⇥"
        found = true
      default:
        let category = scalar.properties.generalCategory
        if category == .control || category == .format || category == .lineSeparator
          || category == .paragraphSeparator
        {
          out += String(format: "\\u{%04X}", scalar.value)
          found = true
        } else {
          out.unicodeScalars.append(scalar)
        }
      }
    }
    return (out, found)
  }
  /// The safety gate for Allow and Deny: only the front card, only after it has been armed,
  /// and only a single real pointer click (or an assistive-technology press).
  static func mayDecide(
    _ verdict: Verdict, front: Bool, armed: Date, event: NSEvent?, accessibility: Bool,
    unsafe: Bool, now: Date = .now
  ) -> Bool {
    if verdict == .ask { return true }
    if verdict == .allow && unsafe { return false }
    guard front, now >= armed else { return false }
    if accessibility { return true }
    guard let event, [.leftMouseDown, .leftMouseUp].contains(event.type) else { return false }
    return event.clickCount <= 1  // the second half of a double-click is never a decision
  }
}

extension Store {
  func receiveAsk(_ packet: Packet) {
    guard var item = Approval.parse(packet) else { return }
    if approvals.count >= 5 {
      // Don't queue an unbounded backlog; the oldest falls back to the terminal prompt.
      decide(approvals[0], .ask)
    }
    if approvals.isEmpty { item.armed = .now.addingTimeInterval(Approval.arming) }
    approvals.append(item)
    if mode != .approval {
      modeBeforeApproval = mode
      focusBeforeApproval = surface.panel.isKeyWindow
      mode = .approval
    }
    NSSound(named: "Tink")?.play()
    pulse()
    AccessibilityNotification.Announcement(
      "\(item.agent) wants to use \(item.tool): \(item.summary)"
    ).post()
    let id = item.id
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0, item.deadline.timeIntervalSinceNow)))
      // The requester has stopped waiting; drop the card without answering.
      guard let self, let expired = self.approvals.first(where: { $0.id == id }) else { return }
      self.remove(expired)
    }
  }
  func decide(_ item: Approval, _ verdict: Approval.Verdict, accessibility: Bool = false) {
    // Judge the stored copy, not the view's snapshot: arming is reset when a card moves up.
    guard let current = approvals.first(where: { $0.id == item.id }),
      Approval.mayDecide(
        verdict, front: approvals.first?.id == current.id, armed: current.armed,
        event: NSApp.currentEvent, accessibility: accessibility, unsafe: current.unsafe)
    else { return }
    let delivered = server?.reply(to: current.packet, verdict.rawValue) ?? false
    if !delivered && verdict != .ask {
      notice = "That \(current.tool) request had already ended. Answer it in the terminal."
    } else {
      switch verdict {
      case .allow: notice = "Allowed \(current.tool)"
      case .deny: notice = "Denied \(current.tool)"
      case .ask: notice = "Answer \(current.tool) in the terminal"
      }
    }
    remove(current)
  }
  func remove(_ item: Approval) {
    let wasFront = approvals.first?.id == item.id
    approvals.removeAll { $0.id == item.id }
    if wasFront, !approvals.isEmpty {
      approvals[0].armed = .now.addingTimeInterval(Approval.arming)
    }
    guard approvals.isEmpty, mode == .approval else { return }
    if modeBeforeApproval.expanded {
      ready = false
      mode = modeBeforeApproval
      surface.position(self, focus: focusBeforeApproval)
    } else {
      mode = .rest(!pins.isEmpty || run != nil || cliPending != nil || alert != nil || ready)
    }
  }
}

/// The expanded "permission" island: what the agent wants to do, and three clear choices.
struct ApprovalView: View {
  let model: Store
  let item: Approval
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.25)) { t in
      let left = max(0, Int(item.deadline.timeIntervalSince(t.date).rounded(.up)))
      let armed = t.date >= item.armed
      VStack(alignment: .leading, spacing: 9) {
        HStack(spacing: 7) {
          Image(systemName: "hand.raised.fill").foregroundStyle(Color.ember)
            .symbolEffect(.pulse, isActive: !reduced)
          Text("\(item.agent) wants to use \(item.tool)")
            .font(.system(size: 13, weight: .semibold)).lineLimit(1)
          Spacer(minLength: 6)
          if model.approvals.count > 1 {
            Text("+\(model.approvals.count - 1) more").font(.caption).foregroundStyle(.secondary)
          }
          Text("\(left)s").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .accessibilityLabel("\(left) seconds left")
        }
        // The whole request, scrollable, never truncated in the middle.
        ScrollView {
          Text(verbatim: item.summary)
            .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 44)
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
        .help(item.detail.nonempty ?? item.summary)
        HStack(spacing: 8) {
          if item.unsafe {
            Label(
              "Hidden or cut text, so review in the terminal",
              systemImage: "eye.trianglebadge.exclamationmark"
            )
            .font(.caption).foregroundStyle(Color.ember).lineLimit(1)
          } else if !item.folder.isEmpty {
            Label(item.folder, systemImage: "folder").font(.caption).foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          Button("Terminal") { model.decide(item, .ask) }
            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            .help("Answer this one in the terminal instead")
          Button("Deny") { model.decide(item, .deny) }
            .buttonStyle(.bordered).controlSize(.regular).disabled(!armed)
            .accessibilityAction { model.decide(item, .deny, accessibility: true) }
          Button("Allow") { model.decide(item, .allow) }
            .buttonStyle(EmberButton()).disabled(!armed || item.unsafe)
            .opacity(armed && !item.unsafe ? 1 : 0.45)
            .accessibilityAction { model.decide(item, .allow, accessibility: true) }
        }
        // Keyboard focus could let Return or Space approve while typing elsewhere.
        .focusable(false).focusEffectDisabled()
      }
      .padding(.horizontal, 16).padding(.top, model.cutout.height + 6).padding(.bottom, 12)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Permission request")
  }
}
