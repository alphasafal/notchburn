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
  let id = UUID()
  let packet: Packet
  let agent: String
  let tool: String
  let summary: String
  let detail: String
  let folder: String
  let deadline: Date
  /// Buttons ignore clicks until this moment, so a click already in flight when the island
  /// appears can never approve a command by accident.
  let armed: Date
  /// Parses an `nb --ask` packet body. All text is untrusted and shown verbatim.
  static func parse(_ packet: Packet, now: Date = .now) -> Approval? {
    guard let data = packet.body.data(using: .utf8),
      let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    else { return nil }
    func text(_ key: String, _ limit: Int) -> String? {
      (obj[key] as? String).map { String($0.prefix(limit)) }?.nonempty
    }
    let timeout = min(600, max(5, obj["timeout"] as? Double ?? 50))
    return Approval(
      packet: packet, agent: text("agent", 40) ?? "Agent", tool: text("tool", 60) ?? "a tool",
      summary: text("summary", 400) ?? "(no details)", detail: text("detail", 4000) ?? "",
      folder: text("cwd", 300).map { URL(fileURLWithPath: $0).lastPathComponent } ?? "",
      deadline: now.addingTimeInterval(timeout), armed: now.addingTimeInterval(0.7))
  }
}

extension Store {
  func receiveAsk(_ packet: Packet) {
    guard let item = Approval.parse(packet) else { return }
    if approvals.count >= 5 {
      // Don't queue an unbounded backlog; the oldest falls back to the terminal prompt.
      decide(approvals[0], .ask)
    }
    approvals.append(item)
    if mode != .approval {
      modeBeforeApproval = mode
      mode = .approval
    }
    NSSound(named: "Tink")?.play()
    pulse()
    AccessibilityNotification.Announcement(
      "\(item.agent) wants to use \(item.tool): \(item.summary)"
    ).post()
    let id = item.id
    Task { [weak self] in
      try? await Task.sleep(for: .seconds(item.deadline.timeIntervalSinceNow))
      // The requester has stopped waiting; drop the card without answering.
      guard let self, let expired = self.approvals.first(where: { $0.id == id }) else { return }
      self.remove(expired)
    }
  }
  func decide(_ item: Approval, _ verdict: Approval.Verdict) {
    guard approvals.contains(where: { $0.id == item.id }) else { return }
    if verdict != .ask {
      // Only a real pointer click may allow or deny, never a keystroke that happened to land
      // in the island while the user was typing elsewhere, and never within the arming delay.
      let pointer: Set<NSEvent.EventType> = [.leftMouseDown, .leftMouseUp]
      guard Date.now >= item.armed, let event = NSApp.currentEvent, pointer.contains(event.type)
      else { return }
    }
    server?.reply(to: item.packet, verdict.rawValue)
    switch verdict {
    case .allow: notice = "Allowed \(item.tool)"
    case .deny: notice = "Denied \(item.tool)"
    case .ask: notice = "Answer \(item.tool) in the terminal"
    }
    remove(item)
  }
  private func remove(_ item: Approval) {
    approvals.removeAll { $0.id == item.id }
    guard approvals.isEmpty, mode == .approval else { return }
    mode =
      modeBeforeApproval.expanded
      ? modeBeforeApproval
      : .rest(!pins.isEmpty || run != nil || cliPending != nil || alert != nil || ready)
  }
}

/// The expanded "permission" island: what the agent wants to do, and three clear choices.
struct ApprovalView: View {
  let model: Store
  let item: Approval
  @Environment(\.accessibilityReduceMotion) private var reduced
  var body: some View {
    TimelineView(.periodic(from: .now, by: 0.5)) { t in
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
        Text(verbatim: item.summary)
          .font(.system(size: 12, design: .monospaced)).lineLimit(3).truncationMode(.middle)
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .leading)
          .padding(.horizontal, 10).padding(.vertical, 7)
          .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
          .help(item.detail.nonempty ?? item.summary)
        HStack(spacing: 8) {
          if !item.folder.isEmpty {
            Label(item.folder, systemImage: "folder").font(.caption).foregroundStyle(.secondary)
              .lineLimit(1)
          }
          Spacer(minLength: 4)
          Button("Terminal") { model.decide(item, .ask) }
            .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
            .help("Answer this one in the terminal instead")
          Button("Deny") { model.decide(item, .deny) }
            .buttonStyle(.bordered).controlSize(.regular).disabled(!armed)
          Button("Allow") { model.decide(item, .allow) }
            .buttonStyle(EmberButton()).disabled(!armed).opacity(armed ? 1 : 0.55)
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
