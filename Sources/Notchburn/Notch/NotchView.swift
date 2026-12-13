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
  private var shape: UnevenRoundedRectangle {
    let radius: CGFloat = model.expanded ? 28 : 14
    return UnevenRoundedRectangle(
      bottomLeadingRadius: radius, bottomTrailingRadius: radius, style: .continuous)
  }
  var body: some View {
    ZStack(alignment: .top) {
      Color.black
      if model.expanded {
        // Keep text at its final width while the panel grows around it.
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
        .transition(.opacity)
      } else {
        compact
        if model.mode == .island && model.active != nil && model.program.contains("Query(") {
          RenderedAnswer(model: model).id(model.renderID).frame(width: 480, height: 0).hidden()
            .accessibilityHidden(true)
        }
      }
    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
      .animation(reduced ? nil : .easeOut(duration: 0.16), value: model.expanded)
      .overlay(
        shape.strokeBorder(
          model.drag
            ? Color.ember
            : .white.opacity(contrast == .increased ? 0.66 : model.expanded ? 0.13 : 0),
          lineWidth: model.drag ? 2 : 1)
      )
      .clipShape(shape).contentShape(shape)
      .onHover { model.hoverChange($0) }
      .dropDestination(for: URL.self) { items, _ in
        guard let first = items.first else { return false }
        model.drag = false
        model.open(first)
        return true
      } isTargeted: { inside in
        model.drag = inside
        if inside && !model.expanded { model.mode = .peek }
        if !inside && model.mode == .peek { model.collapse() }
      }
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
        if let run = model.run {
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
    let result = picker.runModal()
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
