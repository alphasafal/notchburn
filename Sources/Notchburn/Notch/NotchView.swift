import SwiftUI
import UniformTypeIdentifiers

struct NotchView: View {
  @Bindable var model: Store
  @FocusState private var typing: Bool
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  @State private var details = false
  @State private var height: CGFloat = 162
  /// One spring drives every morph so size, shoulders and corners stay in lockstep.
  private var morph: Animation? {
    reduced ? nil : .spring(response: 0.42, dampingFraction: model.expanded ? 0.8 : 0.9)
  }
  var body: some View {
    let mode = model.mode
    let size = model.cutout.outer(mode, body: model.shapeBody)
    let ears = model.cutout.ears(mode)
    let shape = NotchShape(top: ears, bottom: model.cutout.corner(mode))
    let danger = mode == .approval && model.approvals.first?.risk.level == .danger
    ZStack(alignment: .top) {
      if model.expanded {
        // Keep text at its final width while the island grows around it.
        VStack(spacing: 0) {
          header.frame(height: model.cutout.header)
          composer.padding(.top, 5).padding(.bottom, 14)
          ScrollView {
            contents.frame(maxWidth: .infinity, alignment: .leading)
              .onGeometryChange(for: CGFloat.self) {
                ceil($0.size.height)
              } action: {
                height = $0
                resize()
              }
          }.scrollBounceBehavior(.basedOnSize)
            .frame(height: min(model.cutout.limit, max(1, model.bodyHeight)))
          Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .frame(width: 520, alignment: .top)
        .fixedSize(horizontal: true, vertical: true)
        .transition(reduced ? .opacity : .notchContent)
      } else {
        if model.mode == .approval, let item = model.approvals.first {
          ApprovalView(model: model, item: item).padding(.horizontal, ears).id(item.id)
            .transition(reduced ? .opacity : .notchContent)
        } else {
          compact.padding(.horizontal, ears)
            .transition(reduced ? .opacity : .notchContent)
        }
        if model.mode == .island && model.active != nil && model.program.contains("Query(") {
          RenderedAnswer(model: model).id(model.renderID).frame(width: 480, height: 0).hidden()
            .accessibilityHidden(true)
        }
      }
    }
    .frame(width: size.width, height: size.height, alignment: .top)
    // Shadows live on the background shape only, so streaming content never re-blurs.
    .background(
      shape.fill(Color.black)
        .shadow(color: .black.opacity(model.expanded ? 0.5 : 0), radius: 22, y: 10)
    )
    .overlay(
      NotchShape(top: ears, bottom: model.cutout.corner(mode), closed: false).stroke(
        model.drag
          ? Color.ember
          : danger
            ? Color(red: 1, green: 0.27, blue: 0.27)
            : .white.opacity(contrast == .increased ? 0.66 : model.expanded ? 0.13 : 0),
        lineWidth: model.drag || danger ? 2 : 1)
    )
    .clipShape(shape).contentShape(shape)
    // The completion glow animates on its own layer so it never repeats other changes.
    .background(
      shape.fill(Color.clear)
        .shadow(color: Color.ember.opacity(model.flash ? 0.6 : 0), radius: 16)
        .overlay(
          NotchShape(top: ears, bottom: model.cutout.corner(mode), closed: false)
            .stroke(Color.ember.opacity(model.flash ? 0.9 : 0), lineWidth: 2)
        )
        .animation(reduced ? nil : .easeInOut(duration: 0.5).repeatCount(3), value: model.flash)
        .allowsHitTesting(false)
    )
    .dropDestination(for: URL.self) { items, _ in
      guard let first = items.first, model.mode != .approval else { return false }
      model.drag = false
      model.open(first)
      return true
    } isTargeted: { inside in
      guard model.mode != .approval else { return }
      model.drag = inside
      if inside && !model.expanded { model.mode = .peek }
      if !inside && model.mode == .peek { model.collapse() }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    .animation(morph, value: size)
    .animation(morph, value: mode)
    .animation(morph, value: model.ready)
    .animation(morph, value: model.alert)
    .onChange(of: model.focusID) { _, _ in typing = true }
    .onAppear { if model.expanded { typing = true } }
    .onChange(of: model.mode) { _, mode in
      if mode.expanded && model.surface.panel.isKeyWindow { typing = true }
      if !mode.expanded { typing = false }
    }
    .onChange(of: model.busy) { _, busy in if !busy { resize() } }
    .onChange(of: model.review) { _, _ in details = false }
    .tint(.ember).preferredColorScheme(.dark).environment(\.colorScheme, .dark)
  }
  private func resize() {
    let measured = min(model.cutout.limit, height)
    let next = model.busy ? max(model.bodyHeight, measured) : measured
    if model.expanded && abs(model.bodyHeight - next) >= 1 { model.bodyHeight = next }
  }
  private var compact: some View {
    HStack(spacing: 0) {
      if model.mode == .island {
        if let alert = model.alert {
          Button {
            model.dismissAlert()
          } label: {
            HStack(spacing: 7) {
              Image(systemName: "sparkles").symbolEffect(.pulse, isActive: !reduced)
              Text(alert).lineLimit(1).truncationMode(.tail)
              Spacer(minLength: 4)
              Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).opacity(0.7)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 8)
              .contentShape(Rectangle())
          }.accessibilityLabel("\(alert). Dismiss")
        } else if let run = model.agent, run.finished == nil, model.run == nil, !model.busy {
          // Live Activity for an AI agent turn, fed by `nb --activity` hooks. On notched Macs
          // the text stays on the left of the camera and the counter on the right.
          let notched = model.cutout.height != 23
          Button {
            model.show()
          } label: {
            HStack(spacing: 7) {
              HStack(spacing: 6) {
                Image(systemName: run.icon).foregroundStyle(Color.ember)
                  .contentTransition(.symbolEffect(.replace))
                  .symbolEffect(.pulse, isActive: !reduced)
                Text(notched ? run.brief : run.current).lineLimit(1).truncationMode(.middle)
                  .contentTransition(.opacity)
              }.frame(maxWidth: notched ? 120 : .infinity, alignment: .leading)
              Spacer(minLength: 6)
              TimelineView(.periodic(from: .now, by: 1)) { t in
                let idle = run.idle(at: t.date)
                Text(
                  idle
                    ? "Idle · \(run.steps) steps"
                    : "\(run.steps) steps · \(AgentRun.format(t.date.timeIntervalSince(run.started)))"
                )
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
              }.frame(width: notched ? 108 : nil, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 8)
            .contentShape(Rectangle())
          }
          .animation(reduced ? nil : .smooth(duration: 0.25), value: run.current)
          .accessibilityLabel("\(run.agent): \(run.current), \(run.steps) steps")
        } else if model.ready && model.run == nil {
          Button {
            model.show()
          } label: {
            HStack(spacing: 7) {
              Image(
                systemName: model.notice == "Answer ready"
                  ? "sparkles" : "exclamationmark.triangle.fill")
              Text(model.title.nonempty ?? "Answer").lineLimit(1)
              Spacer(minLength: 4)
              Text(model.notice == "Answer ready" ? "Ready ↗" : "Error ↗")
            }.frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 8)
              .contentShape(Rectangle())
          }.accessibilityLabel("\(model.title). \(model.notice). Open")
        } else if model.busy && model.run == nil {
          HStack(spacing: 7) {
            ProgressView().controlSize(.mini).tint(.ember)
            Text(model.title.nonempty ?? "Thinking").lineLimit(1)
          }.frame(width: 120, alignment: .leading)
          Spacer()
          Button("Building…") { model.show() }.frame(width: 100)
            .accessibilityLabel("Answer building. Open Notchburn")
        } else if model.run == nil, let done = model.cliPending {
          let ok = model.pendingStatus == "0"
          Button {
            model.openLastCommand()
          } label: {
            HStack(spacing: 6) {
              Image(systemName: ok ? "checkmark.circle.fill" : "xmark.octagon.fill")
                .foregroundStyle(ok ? Color.green : Color.red)
              Text(done.name).lineLimit(1)
            }.frame(width: 120, height: model.cutout.height + 6, alignment: .leading)
              .contentShape(Rectangle())
          }.accessibilityLabel("\(done.name) \(ok ? "passed" : "failed"). Open result")
          Spacer()
          Button {
            model.openLastCommand()
          } label: {
            Text(ok ? "Done ↗" : "Exit \(model.pendingStatus) ↗").frame(
              width: 100, height: model.cutout.height + 6
            ).contentShape(Rectangle())
          }
        } else if let run = model.agent, run.finished != nil, model.run == nil {
          Button {
            model.openReceipt()
          } label: {
            HStack(spacing: 7) {
              HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.green)
                Text("\(run.agent) done").lineLimit(1)
              }.frame(maxWidth: model.cutout.height != 23 ? 120 : .infinity, alignment: .leading)
              Spacer(minLength: 6)
              Text("Receipt ↗").frame(
                width: model.cutout.height != 23 ? 100 : nil, alignment: .trailing)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity).padding(.horizontal, 8)
            .contentShape(Rectangle())
          }
          .accessibilityLabel("\(run.agent) finished, \(run.steps) steps. Open receipt")
        } else if let run = model.run {
          Text(run.name).lineLimit(1).frame(width: 104)
          Spacer()
          TimelineView(.periodic(from: .now, by: 1)) { t in
            Text(run.progress + " · " + String(Int(t.date.timeIntervalSince(run.started))) + "s")
              .monospacedDigit()
          }.frame(width: 108)
        } else {
          Button {
            model.cycle()
          } label: {
            HStack(spacing: 6) {
              Image(
                systemName: model.target == nil
                  ? "pin.fill" : model.paused == nil ? "timer" : "pause.fill")
              Text(model.left.nonempty ?? model.title).lineLimit(1).minimumScaleFactor(0.84)
            }.frame(width: 110, height: model.cutout.height + 6).contentShape(Rectangle())
          }.accessibilityLabel(
            (model.pins.count > 1 ? "Next pin. Current pin, " : "Open ")
              + (model.left.nonempty ?? model.title)
          ).help(model.pins.count > 1 ? "Next pin" : "Open pin")
          Spacer()
          Button {
            model.show()
          } label: {
            Group {
              if let target = model.target {
                TimelineView(.periodic(from: .now, by: 1)) { t in
                  Text(model.remainingText(target, at: t.date)).monospacedDigit().font(
                    .system(size: 14, weight: .semibold, design: .rounded))
                }
              } else {
                Text(model.right.nonempty ?? "Open ↗").lineLimit(1)
              }
            }.frame(width: 110, height: model.cutout.height + 6).contentShape(Rectangle())
          }.help("Open pinned answer")
        }
      } else if model.mode == .peek || model.cutout.height == 23 {
        Image(systemName: model.drag ? "plus.circle.fill" : "flame.fill").frame(width: 44)
        Spacer()
        Image(systemName: model.drag ? "arrow.down.doc" : "chevron.down").frame(width: 44)
      }
    }.font(.system(size: 12, weight: .semibold, design: .rounded)).foregroundStyle(Color.ember)
      .buttonStyle(.plain).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(
        Rectangle()
      )
      .onTapGesture { if model.mode != .island || model.run != nil { model.show() } }
      .accessibilityElement(children: .contain)
      .accessibilityLabel("Notchburn")
      .accessibilityAddTraits(model.mode == .island ? [] : .isButton)
  }
  private func icon(_ name: String, _ label: String, _ action: @escaping () -> Void) -> some View {
    ToolbarIcon(name: name, label: label, action: action)
  }
  private var header: some View {
    HStack(spacing: 3) {
      if !model.history.isEmpty { icon("chevron.backward", "Back  ⌘[") { model.back() } }
      Image(systemName: "flame.fill").font(.system(size: 15, weight: .semibold)).foregroundStyle(
        Color.ember.gradient)
      if model.cutout.width < 216 || model.history.isEmpty && model.cutout.width < 274 {
        Text("Notchburn").font(.system(size: 14, weight: .semibold, design: .rounded)).padding(
          .leading, 2)
      }
      Spacer(minLength: 0)
      if model.mode == .answer && !model.review {
        icon("plus", "New question") { model.clear() }
        icon(
          model.active == nil ? "pin" : "pin.fill",
          model.active == nil ? "Pin answer" : "Remove pin"
        ) { model.pin() }.disabled(model.busy || model.program.isEmpty)
      } else {
        if model.cutout.width < 230 {
          Text(model.live ? "Live" : "Offline").font(.system(size: 12, weight: .medium))
            .foregroundStyle(.secondary)
        }
        icon("gearshape", "Settings") { model.openSettings?() }
      }
      icon("xmark", "Close  Esc") { model.collapse() }
    }
  }
  private var contents: some View {
    VStack(alignment: .leading, spacing: 10) {
      if model.review, let file = model.file {
        review(file)
      } else if model.mode == .prompt {
        home
      } else {
        HStack(spacing: 8) {
          Text(model.title).lineLimit(1).truncationMode(.middle).font(.headline)
          Spacer()
          if model.busy {
            ProgressView().controlSize(.small).accessibilityLabel("Building answer")
          }
          Text(model.busy ? "Building…" : model.offline ? "On device" : "Live").font(.callout)
            .foregroundStyle(.secondary)
        }.frame(height: 20)
        if !model.program.isEmpty { RenderedAnswer(model: model).id(model.renderID) }
      }
      if !model.notice.isEmpty {
        HStack(spacing: 5) {
          Image(
            systemName: model.notice.hasPrefix("Copied") ? "checkmark.circle.fill" : "info.circle")
          Text(model.notice).font(.callout).fixedSize(horizontal: false, vertical: true)
          Spacer()
          icon("xmark", "Dismiss") { model.notice = "" }
        }.foregroundStyle(Color.ember)
      }
    }.padding(.horizontal, 1).padding(.vertical, 2)
  }
  private func review(_ file: Extract) -> some View {
    VStack(alignment: .leading, spacing: 12) {
      HStack(spacing: 10) {
        Image(systemName: file.kind == "Table" ? "tablecells" : "doc.text.fill").font(.title)
          .foregroundStyle(Color.ember)
        VStack(alignment: .leading, spacing: 3) {
          Text(file.name).lineLimit(1).truncationMode(.middle).font(.headline)
          Text(
            file.kind + " · "
              + ByteCountFormatter.string(
                fromByteCount: Int64(file.text.utf8.count), countStyle: .file)
          ).foregroundStyle(.secondary)
        }
        Spacer()
        icon("xmark.circle", "Remove attachment") {
          model.file = nil
          model.review = false
        }
      }
      DisclosureGroup("Review extracted text", isExpanded: $details) {
        Text(verbatim: file.text).font(.callout.monospaced()).textSelection(.enabled).frame(
          maxWidth: .infinity, alignment: .leading)
      }
      if model.live {
        Text("Only the name and extracted text will accompany your question to \(model.endpoint).")
          .font(.callout).foregroundStyle(.secondary)
      }
      HStack {
        Button("Open locally") { model.ask("", local: true) }.buttonStyle(EmberButton())
        if model.live {
          Button("Send text to model") { model.ask(model.question, approved: true) }.buttonStyle(
            .bordered)
        }
      }
    }.tile()
  }
  private var home: some View {
    VStack(alignment: .leading, spacing: 11) {
      HStack {
        Text("Quick starts").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(
          .isHeader)
        Spacer()
        Text("Local examples").font(.callout).foregroundStyle(.secondary)
      }
      HStack(spacing: 9) {
        ForEach(0..<3, id: \.self) { i in QuickPick(index: i) { model.ask("", example: i) } }
      }
      HStack(spacing: 8) {
        ForEach(3..<5, id: \.self) { i in
          ShortcutRow(icon: Examples.icons[i], name: Examples.titles[i]) {
            model.ask("", example: i)
          }
        }
        Spacer()
        Button {
          chooseFile()
        } label: {
          Label("PDF, CSV or image", systemImage: "arrow.down.doc").font(.callout)
            .foregroundStyle(.secondary).frame(height: 30)
        }.buttonStyle(PressFeedback()).help("Drop a file here or click to browse")
      }
    }
  }
  private func chooseFile() {
    let picker = NSOpenPanel()
    picker.canChooseDirectories = false
    picker.allowsMultipleSelection = false
    model.confirming = true
    let result = model.modal { picker.runModal() }
    model.confirming = false
    if result == .OK, let url = picker.url { model.open(url) }
  }
  private var empty: Bool { model.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
  private func submit() {
    guard !model.busy, !empty else { return }
    if model.review {
      details = true
      return
    }
    model.ask(model.question)
  }
  private var composer: some View {
    HStack(spacing: 8) {
      icon("paperclip", "Choose a file") { chooseFile() }
      TextField(
        model.drag
          ? "Drop to preview"
          : model.live ? "Ask or drop a file…" : "Try “10 minute timer” or drop a file",
        text: $model.question
      )
      .textFieldStyle(.plain).font(.system(size: 16)).focused($typing)
      .onSubmit { submit() }.accessibilityLabel("Question")
      if !empty && !model.busy {
        icon("xmark.circle.fill", "Clear question") {
          model.question = ""
          typing = true
        }
      }
      if model.busy {
        icon("stop.fill", "Stop") { model.stop() }
      } else if !model.review {
        Button {
          submit()
        } label: {
          Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold))
            .foregroundStyle(empty ? Color.white.opacity(0.72) : .black)
            .frame(width: 32, height: 32)
            .background(empty ? Color.white.opacity(0.13) : .ember, in: Circle())
        }.buttonStyle(.plain).accessibilityLabel("Ask").disabled(empty)
      }
    }.padding(.horizontal, 10).frame(height: 52)
      .controlSurface(opaque: opaque || contrast == .increased)
      .background(Color.white.opacity(0.075), in: Capsule())
      .overlay(
        Capsule().strokeBorder(
          typing
            ? Color.ember.opacity(contrast == .increased ? 1 : 0.5)
            : .white.opacity(contrast == .increased ? 0.6 : 0.14),
          lineWidth: contrast == .increased ? 2 : 1)
      )
      .clipShape(Capsule()).animation(reduced ? nil : .easeOut(duration: 0.16), value: typing)
  }
}

/// A notch silhouette: concave shoulders at the top edge flowing into rounded bottom corners.
/// Both radii animate, so the island appears to grow out of the hardware cutout.
struct NotchShape: Shape {
  var top: CGFloat
  var bottom: CGFloat
  /// Strokes use an open path so no hairline is drawn along the top edge of the screen.
  var closed = true
  var animatableData: AnimatablePair<CGFloat, CGFloat> {
    get { .init(top, bottom) }
    set {
      top = newValue.first
      bottom = newValue.second
    }
  }
  func path(in rect: CGRect) -> Path {
    let t = max(0, min(top, rect.width / 4))
    let b = max(0, min(bottom, rect.height / 2, (rect.width - 2 * t) / 2))
    var p = Path()
    p.move(to: CGPoint(x: rect.minX, y: rect.minY))
    p.addQuadCurve(
      to: CGPoint(x: rect.minX + t, y: rect.minY + t),
      control: CGPoint(x: rect.minX + t, y: rect.minY))
    p.addLine(to: CGPoint(x: rect.minX + t, y: rect.maxY - b))
    p.addQuadCurve(
      to: CGPoint(x: rect.minX + t + b, y: rect.maxY),
      control: CGPoint(x: rect.minX + t, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.maxX - t - b, y: rect.maxY))
    p.addQuadCurve(
      to: CGPoint(x: rect.maxX - t, y: rect.maxY - b),
      control: CGPoint(x: rect.maxX - t, y: rect.maxY))
    p.addLine(to: CGPoint(x: rect.maxX - t, y: rect.minY + t))
    p.addQuadCurve(
      to: CGPoint(x: rect.maxX, y: rect.minY), control: CGPoint(x: rect.maxX - t, y: rect.minY))
    if closed { p.closeSubpath() }
    return p
  }
}
private struct BlurModifier: ViewModifier {
  let radius: CGFloat
  func body(content: Content) -> some View { content.blur(radius: radius) }
}
extension AnyTransition {
  /// Content blurs and scales in slightly after the island starts growing, like system HUDs.
  static var notchContent: AnyTransition {
    .asymmetric(
      insertion: .modifier(active: BlurModifier(radius: 10), identity: BlurModifier(radius: 0))
        .combined(with: .opacity).combined(with: .scale(scale: 0.94, anchor: .top))
        .animation(.smooth(duration: 0.34).delay(0.06)),
      removal: .modifier(active: BlurModifier(radius: 6), identity: BlurModifier(radius: 0))
        .combined(with: .opacity).animation(.easeOut(duration: 0.12)))
  }
}
