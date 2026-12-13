import AppKit
import Bridge
import SwiftUI

/// A tool call an AI agent wants to make, waiting for the user's decision in the island.
struct Approval: Identifiable {
  enum Verdict: String {
    case allow, deny
    /// Allow, and save Claude Code's suggested allow rule so it stops asking.
    case always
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
  /// How risky the call is, rated on this Mac, with a plain-English reason.
  let risk: Risk
  /// A preview of the file change, for edits and writes.
  let diff: LineDiff?
  /// True for Write: the content may replace a whole file.
  let replaces: Bool
  let file: String?
  /// The rule "Always allow" would save, e.g. "Bash(npm test)". Nil when not offered.
  let alwaysLabel: String?
  /// The Claude Code session that asked, to count the decision in the right turn.
  let session: String?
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
    let tool = String((text("tool") ?? "a tool").prefix(60))
    let command = text("command")
    let file = text("file")
    let risk = Risk.assess(tool: tool, command: command, file: file, url: text("url"))
    // nb diffs the full edit; the app only shows the lines it was sent.
    var diff: LineDiff?
    if let wire = obj["diff"] as? [[String]] {
      var d = LineDiff(
        wire: Array(wire.prefix(120)), added: obj["added"] as? Int ?? 0,
        removed: obj["removed"] as? Int ?? 0, partial: obj["diff_cut"] as? Bool ?? false)
      d.lines = d.lines.map {
        LineDiff.Line(kind: $0.kind, text: reveal(String($0.text.prefix(400))).0)
      }
      diff = d
    }
    let unsafe =
      hidden || rawSummary.count > 2000 || (obj["truncated"] as? Bool ?? false)
      || (command.map { reveal($0).1 } ?? false)
    return Approval(
      packet: packet, agent: String((text("agent") ?? "Agent").prefix(40)),
      tool: tool, summary: summary,
      detail: reveal(String((text("detail") ?? "").prefix(4000))).0,
      folder: text("cwd").map { URL(fileURLWithPath: $0).lastPathComponent } ?? "",
      // Expire a second before the requester gives up, so a late click can't be "lost".
      deadline: now.addingTimeInterval(timeout - 1),
      unsafe: unsafe, risk: risk, diff: diff, replaces: obj["write"] as? Bool ?? false,
      file: file.map { URL(fileURLWithPath: $0).lastPathComponent },
      // Never offer a permanent rule for risky, disguised or hard-to-read requests.
      alwaysLabel: unsafe || risk.level == .danger || risk.opaque
        ? nil
        : text("always_rule").flatMap { rule in
          rule.count <= 120 && !reveal(rule).1
            ? "“\(rule)”" + ((obj["always_session"] as? Bool ?? false) ? " this session" : "") : nil
        },
      session: text("session"),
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
    unsafe: Bool, danger: Bool = false, held: Bool = false, now: Date = .now
  ) -> Bool {
    if verdict == .ask { return true }
    if (verdict == .allow || verdict == .always) && unsafe { return false }
    // Dangerous calls need a deliberate press-and-hold, and are never allowed permanently.
    if verdict == .always && danger { return false }
    if verdict == .allow && danger && !held && !accessibility { return false }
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
    NSSound(named: item.risk.level == .danger ? "Sosumi" : "Tink")?.play()
    pulse()
    AccessibilityNotification.Announcement(
      "\(item.risk.level == .danger ? "Warning. " : "")\(item.agent): \(item.risk.reason)"
    ).post()
    let id = item.id
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(max(0, item.deadline.timeIntervalSinceNow)))
      // The requester has stopped waiting; drop the card without answering.
      guard let self, let expired = self.approvals.first(where: { $0.id == id }) else { return }
      self.remove(expired)
    }
  }
  func decide(
    _ item: Approval, _ verdict: Approval.Verdict, accessibility: Bool = false, held: Bool = false
  ) {
    // Judge the stored copy, not the view's snapshot: arming is reset when a card moves up.
    guard let current = approvals.first(where: { $0.id == item.id }),
      Approval.mayDecide(
        verdict, front: approvals.first?.id == current.id, armed: current.armed,
        event: NSApp.currentEvent, accessibility: accessibility, unsafe: current.unsafe,
        danger: current.risk.level == .danger, held: held)
    else { return }
    let delivered = server?.reply(to: current.packet, verdict.rawValue) ?? false
    if delivered { recordDecision(current, verdict) }
    if !delivered && verdict != .ask {
      notice = "That \(current.tool) request had already ended. Answer it in the terminal."
    } else {
      switch verdict {
      case .allow: notice = "Allowed \(current.tool)"
      case .always: notice = "Allowed. Won’t ask again for \(current.alwaysLabel ?? current.tool)"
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
      mode = .rest(
        !pins.isEmpty || run != nil || cliPending != nil || alert != nil || ready || agent != nil)
    }
  }
}

/// The permission island: a risk badge, a plain-English reason, the exact command or a diff,
/// and the choices. Dangerous calls turn red and need a press-and-hold to allow.
struct ApprovalView: View {
  let model: Store
  let item: Approval
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var tint: Color {
    switch item.risk.level {
    case .safe: Color(red: 0.32, green: 0.84, blue: 0.48)
    case .changes: Color.ember
    case .danger: Color(red: 1, green: 0.27, blue: 0.27)
    }
  }
  private var badge: String {
    switch item.risk.level {
    case .safe: "SAFE"
    case .changes: "CHANGES"
    case .danger: "DANGER"
    }
  }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.25)) { t in
      let left = max(0, Int(item.deadline.timeIntervalSince(t.date).rounded(.up)))
      let armed = t.date >= item.armed
      VStack(alignment: .leading, spacing: 8) {
        HStack(spacing: 7) {
          Text(badge).font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(0.6)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(tint.opacity(0.18), in: Capsule()).foregroundStyle(tint)
            .overlay(Capsule().strokeBorder(tint.opacity(0.5), lineWidth: 1))
            .symbolEffect(.pulse, isActive: item.risk.level == .danger && !reduced)
          Text("\(item.agent) · \(item.tool)").font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary).lineLimit(1)
          Spacer(minLength: 6)
          if model.approvals.count > 1 {
            Text("+\(model.approvals.count - 1) more").font(.caption).foregroundStyle(.secondary)
          }
          Text("\(left)s").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            .accessibilityLabel("\(left) seconds left")
        }
        Text(item.risk.reason)
          .font(.system(size: 15, weight: .semibold)).lineLimit(2)
          .foregroundStyle(item.risk.level == .danger ? tint : .primary)
          .fixedSize(horizontal: false, vertical: true)
        if let diff = item.diff {
          DiffPreview(diff: diff, file: item.file ?? item.summary, replaces: item.replaces)
        } else {
          ScrollView {
            Text(verbatim: item.summary)
              .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
              .frame(maxWidth: .infinity, alignment: .leading)
          }
          .frame(height: 34)
          .padding(.horizontal, 10).padding(.vertical, 4)
          .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
          .help(item.detail.nonempty ?? item.summary)
        }
        HStack(spacing: 8) {
          if item.unsafe {
            Label(
              "Hidden or cut text. Review in the terminal",
              systemImage: "eye.trianglebadge.exclamationmark"
            )
            .font(.caption).foregroundStyle(tint).lineLimit(1)
          } else if let rule = item.alwaysLabel {
            Button {
              model.decide(item, .always)
            } label: {
              Label("Always allow \(rule)", systemImage: "checkmark.seal")
                .lineLimit(1).truncationMode(.middle)
            }
            .buttonStyle(.plain).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .disabled(!armed).help("Allow and save the rule \(rule) so Claude Code stops asking")
            .accessibilityAction { model.decide(item, .always, accessibility: true) }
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
          if item.risk.level == .danger {
            HoldToAllow(tint: tint, enabled: armed && !item.unsafe, hint: "Runs: \(item.summary)") {
              model.decide(item, .allow, held: true)
            }
            .accessibilityAction { model.decide(item, .allow, accessibility: true) }
          } else {
            Button("Allow") { model.decide(item, .allow) }
              .buttonStyle(EmberButton()).disabled(!armed || item.unsafe)
              .opacity(armed && !item.unsafe ? 1 : 0.45)
              .accessibilityAction { model.decide(item, .allow, accessibility: true) }
          }
        }
        // Keyboard focus could let Return or Space approve while typing elsewhere.
        .focusable(false).focusEffectDisabled()
      }
      // Measure the natural height so the island grows to fit, never clipping the buttons.
      .fixedSize(horizontal: false, vertical: true)
      .onGeometryChange(for: CGFloat.self) {
        ceil($0.size.height)
      } action: { height in
        if abs(model.approvalHeight - height) >= 1 { model.approvalHeight = height }
      }
      .padding(.horizontal, 16).padding(.top, model.cutout.height + 6).padding(.bottom, 12)
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
    .accessibilityElement(children: .contain)
    .accessibilityLabel("Permission request, \(badge.lowercased()): \(item.risk.reason)")
  }
}

/// Red/green diff lines with a +/- summary. Changed lines wrap so nothing hides past the
/// edge; long previews scroll.
struct DiffPreview: View {
  let diff: LineDiff
  let file: String
  let replaces: Bool
  static let green = Color(red: 0.32, green: 0.84, blue: 0.48)
  static let red = Color(red: 1, green: 0.4, blue: 0.4)
  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      HStack(spacing: 6) {
        Image(systemName: "doc.text").foregroundStyle(.secondary)
        Text(file).lineLimit(1).truncationMode(.middle)
        Spacer(minLength: 4)
        Text("+\(diff.added)").foregroundStyle(Self.green)
        Text("−\(diff.removed)").foregroundStyle(Self.red)
        if replaces { Text("· whole file").foregroundStyle(.secondary) }
        if diff.partial { Text("· preview").foregroundStyle(.secondary) }
      }.font(.system(size: 11, weight: .medium, design: .monospaced))
      Group {
        if diff.lines.count <= 7 {
          rows
        } else {
          ScrollView { rows }.frame(height: 132)
        }
      }
      .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
      .clipShape(RoundedRectangle(cornerRadius: 8))
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Change to \(file): \(diff.added) lines added, \(diff.removed) removed")
    .accessibilityValue(
      diff.lines.filter { $0.kind != .gap }.prefix(40).map {
        ($0.kind == .added ? "added: " : $0.kind == .removed ? "removed: " : "") + $0.text
      }.joined(separator: "\n"))
  }
  private var rows: some View {
    VStack(alignment: .leading, spacing: 0) {
      ForEach(Array(diff.lines.prefix(120).enumerated()), id: \.offset) { _, line in row(line) }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  @ViewBuilder private func row(_ line: LineDiff.Line) -> some View {
    switch line.kind {
    case .gap:
      Text("⋯").font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
        .padding(.horizontal, 8).padding(.vertical, 1)
    default:
      let changed = line.kind != .same
      let (mark, color): (String, Color) =
        line.kind == .added
        ? ("+", Self.green) : line.kind == .removed ? ("−", Self.red) : (" ", .secondary)
      HStack(alignment: .top, spacing: 6) {
        Text(mark).foregroundStyle(color).frame(width: 8)
        Text(verbatim: line.text.isEmpty ? " " : line.text)
          .lineLimit(changed ? 4 : 1)
          .fixedSize(horizontal: false, vertical: changed)
          .foregroundStyle(changed ? Color.primary : Color.secondary)
      }
      .font(.system(size: 11, design: .monospaced))
      .padding(.horizontal, 8).padding(.vertical, 1)
      .frame(maxWidth: .infinity, alignment: .leading)
      .background(changed ? color.opacity(0.13) : Color.clear)
    }
  }
}

/// Allow for dangerous calls: press and hold until the ring fills (0.9 s), then release.
/// The decision happens in the mouse-up handler, so the same pointer-only gate applies;
/// dragging off the button cancels.
struct HoldToAllow: View {
  let tint: Color
  let enabled: Bool
  let hint: String
  let action: () -> Void
  static let duration: TimeInterval = 0.9
  @State private var pressing = false
  @State private var cancelled = false
  @State private var ready = false
  @State private var progress: CGFloat = 0
  @State private var timer: Task<Void, Never>?
  var body: some View {
    HStack(spacing: 6) {
      ZStack {
        Circle().stroke(.black.opacity(0.25), lineWidth: 2.5)
        Circle().trim(from: 0, to: progress)
          .stroke(.black, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
          .rotationEffect(.degrees(-90))
      }.frame(width: 14, height: 14)
      Text(ready ? "Release to allow" : "Hold to allow")
    }
    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.black)
    .padding(.horizontal, 12).frame(height: 32)
    .background(tint, in: Capsule())
    .opacity(enabled ? 1 : 0.45)
    .contentShape(Capsule())
    .gesture(
      DragGesture(minimumDistance: 0)
        .onChanged { value in
          guard enabled else { return }
          if !pressing {
            pressing = true
            cancelled = false
            withAnimation(.linear(duration: Self.duration)) { progress = 1 }
            timer = Task {
              try? await Task.sleep(for: .seconds(Self.duration))
              if !Task.isCancelled { ready = true }
            }
          }
          // Moving well away from the button cancels the hold.
          if abs(value.translation.width) > 40 || abs(value.translation.height) > 24 {
            cancelled = true
            reset()
          }
        }
        .onEnded { _ in
          let go = enabled && pressing && ready && !cancelled
          pressing = false
          reset()
          if go { action() }
        }
    )
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Allow (dangerous)")
    .accessibilityHint(hint)
    .accessibilityAddTraits(.isButton)
    .help("Dangerous: press and hold to allow")
  }
  private func reset() {
    timer?.cancel()
    timer = nil
    ready = false
    withAnimation(.easeOut(duration: 0.15)) { progress = 0 }
  }
}
