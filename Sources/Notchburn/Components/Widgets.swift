import Charts
import OpenUI
import SwiftUI

extension Color {
  static let ember = Color(red: 1, green: 0.43, blue: 0.21)
  static let tile = Color(white: 0.085)
}
extension View {
  func tile() -> some View {
    self.padding(13).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.tile, in: RoundedRectangle(cornerRadius: 16))
      .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.08)))
  }
}

struct EmberButton: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.system(size: 13, weight: .semibold))
      .padding(.horizontal, 14).frame(height: 32).background(Color.ember, in: Capsule())
      .foregroundStyle(.black).opacity(configuration.isPressed ? 0.7 : 1)
  }
}
@OpenUIComponent struct Stack: View {
  var children: OpenUIChildren
  var body: some View {
    VStack(alignment: .leading, spacing: 10) { children }.frame(
      maxWidth: .infinity, alignment: .leading)
  }
}
@OpenUIComponent struct Column: View {
  var children: OpenUIChildren
  var body: some View { VStack(alignment: .leading, spacing: 6) { children } }
}
@OpenUIComponent struct Row: View {
  var children: OpenUIChildren
  var body: some View {
    HStack(spacing: 10) { ForEach(children.indices, id: \.self) { children[$0] } }
  }
}
@OpenUIComponent struct Card: View {
  var children: OpenUIChildren
  var body: some View { VStack(alignment: .leading, spacing: 10) { children }.tile() }
}
@OpenUIName("Text") @OpenUIComponent struct BodyText: View {
  var text: String
  var body: some View {
    Text(verbatim: text).font(.body).foregroundStyle(.secondary).textSelection(.enabled).fixedSize(
      horizontal: false, vertical: true)
  }
}
@OpenUIComponent struct Heading: View {
  var text: String
  var body: some View {
    Text(verbatim: text).font(.system(size: 19, weight: .semibold, design: .rounded))
      .accessibilityAddTraits(.isHeader)
  }
}
@OpenUIName("Button") @OpenUIComponent struct Press: View {
  var label: String
  var action: OpenUIActionPlan?
  @Environment(\.openUITrigger) private var trigger
  var body: some View {
    Button(label) { trigger(label, action, validateForm: true) }.buttonStyle(EmberButton())
  }
}
@OpenUIName("Toggle") @OpenUIComponent struct Switcher: View {
  var label: String
  @OpenUIBinding var value: Bool
  var body: some View { Toggle(label, isOn: $value.binding).toggleStyle(.switch) }
}
@OpenUIName("Slider") @OpenUIComponent struct RangeInput: View {
  var label: String
  var low: Double
  var high: Double
  @OpenUIBinding var value: Double
  var body: some View {
    if high > low, high - low < 1e9, abs(low) < 1e12 {
      HStack {
        Text(label)
        Slider(value: $value.binding, in: low...high, step: min(1, high - low)).accessibilityLabel(
          label)
        Text(value.formatted()).monospacedDigit()
      }
    } else {
      Text("Invalid slider range")
    }
  }
}
@OpenUIComponent struct Select: View {
  var label: String
  var options: [String]
  @OpenUIBinding var selection: String
  var body: some View {
    Picker(label, selection: $selection.binding) {
      ForEach(options.indices, id: \.self) { Text(options[$0]).tag(options[$0]) }
    }
  }
}
@OpenUIName("TextField") @OpenUIComponent struct Entry: View {
  var label: String
  @OpenUIBinding var value: String
  var body: some View { TextField(label, text: $value.binding).textFieldStyle(.roundedBorder) }
}
@OpenUIComponent struct Stat: View {
  var label: String
  var value: String
  var body: some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(label).font(.caption).foregroundStyle(.secondary)
      Text(value).font(.system(size: 24, weight: .medium, design: .rounded)).monospacedDigit()
        .lineLimit(2).minimumScaleFactor(0.6)
    }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
  }
}
/// Fraction from zero to one.
@OpenUIName("Progress") @OpenUIComponent struct Meter: View {
  var label: String
  var fraction: Double
  var body: some View { ProgressView(label, value: max(0, min(1, fraction))) }
}
@OpenUIName("Gauge") @OpenUIComponent struct Dial: View {
  var label: String
  var fraction: Double
  var body: some View {
    Gauge(value: max(0, min(1, fraction))) {
      Text(label)
    } currentValueLabel: {
      Text(fraction.formatted(.percent.precision(.fractionLength(0))))
    }.gaugeStyle(.accessoryCircular).tint(.ember)
  }
}
struct Plot: View {
  let values: [Double]
  let labels: [String]
  var line = false
  var selection: Binding<Int?> = .constant(nil)
  var locked: Binding<Bool> = .constant(false)
  static func nearest(x: CGFloat, width: CGFloat, count: Int) -> Int? {
    guard count > 0, width > 42, x.isFinite else { return nil }
    let fraction = max(0, min(1, (x - 21) / (width - 42)))
    return Int((fraction * CGFloat(count - 1)).rounded())
  }
  private func name(_ i: Int) -> String { labels.indices.contains(i) ? labels[i] : "\(i+1)" }
  var body: some View {
    let count = min(500, values.count)
    Chart {
      ForEach(0..<count, id: \.self) { i in
        if line {
          AreaMark(x: .value("Index", i), y: .value("Value", values[i]))
            .foregroundStyle(
              LinearGradient(
                colors: [Color.ember.opacity(0.32), Color.ember.opacity(0.015)], startPoint: .top,
                endPoint: .bottom)
            )
            .accessibilityHidden(true)
          LineMark(x: .value("Index", i), y: .value("Value", values[i])).foregroundStyle(
            Color.ember
          )
          .lineStyle(StrokeStyle(lineWidth: 2.5, lineJoin: .round)).accessibilityHidden(true)
          PointMark(x: .value("Index", i), y: .value("Value", values[i])).foregroundStyle(
            selection.wrappedValue == i ? Color.white : Color.ember
          )
          .symbolSize(selection.wrappedValue == i ? 50 : count > 30 ? 4 : 24).accessibilityLabel(
            name(i))
        } else {
          BarMark(
            x: .value("Index", i), y: .value("Value", values[i]),
            width: .fixed(min(36, 260 / CGFloat(max(1, count))))
          )
          .foregroundStyle(Color.ember.gradient)
          .opacity(selection.wrappedValue == nil || selection.wrappedValue == i ? 1 : 0.44)
          .cornerRadius(5).accessibilityLabel(name(i))
        }
      }
      if let selected = selection.wrappedValue, line {
        RuleMark(x: .value("Index", selected)).foregroundStyle(.white.opacity(0.45)).lineStyle(
          StrokeStyle(dash: [3, 3])
        ).accessibilityHidden(true)
      }
    }.chartXScale(
      domain: 0...max(1, count - 1), range: .plotDimension(startPadding: 21, endPadding: 21)
    ).chartXAxis(.hidden)
      .chartOverlay { proxy in
        GeometryReader { g in
          if let plot = proxy.plotFrame {
            let frame = g[plot]
            let step = max(1, (count + 6) / 7)
            ForEach(Array(stride(from: 0, to: count, by: step)), id: \.self) { i in
              Text(name(i)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .frame(width: 50).position(
                  x: frame.minX + (proxy.position(forX: i) ?? 0), y: frame.maxY + 11
                )
                .accessibilityHidden(true)
            }
          }
          if let plot = proxy.plotFrame {
            let rect = g[plot]
            Color.clear.contentShape(Rectangle())
              .onContinuousHover { phase in
                guard !locked.wrappedValue else { return }
                if case .active(let point) = phase {
                  let next = Self.nearest(x: point.x - rect.minX, width: rect.width, count: count)
                  if selection.wrappedValue != next { selection.wrappedValue = next }
                } else {
                  selection.wrappedValue = nil
                }
              }
              .onTapGesture { point in
                let next = Self.nearest(x: point.x - rect.minX, width: rect.width, count: count)
                if locked.wrappedValue && selection.wrappedValue == next {
                  locked.wrappedValue = false
                  selection.wrappedValue = nil
                } else {
                  selection.wrappedValue = next
                  locked.wrappedValue = next != nil
                }
              }
              .accessibilityHidden(true)
          }
        }
      }.frame(height: 126).padding(.bottom, 18)
  }
}

/// Style is bar or line.
@OpenUIName("Chart") @OpenUIComponent struct DataChart: View {
  var labels: [String]
  var values: [Double]
  var style: String?
  var body: some View {
    Plot(values: values.map { abs($0) < 1e15 ? $0 : 0 }, labels: labels, line: style == "line")
  }
}
@OpenUIName("Table") @OpenUIComponent struct DataTable: View {
  var headers: [String]
  var rows: [[String]]
  var body: some View {
    Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
      GridRow { ForEach(headers.prefix(8).indices, id: \.self) { Text(headers[$0]).bold() } }
      ForEach(rows.prefix(50).indices, id: \.self) { i in
        GridRow {
          ForEach(rows[i].prefix(8).indices, id: \.self) { Text(rows[i][$0]).lineLimit(2) }
        }
      }
    }.font(.callout)
  }
}
func clock(_ date: Date, at now: Date = .now) -> String {
  let n = Int(min(315_360_000, max(0, ceil(date.timeIntervalSince(now)))))
  return n == 0
    ? "Done"
    : (n >= 3600
      ? String(format: "%d:%02d:%02d", n / 3600, n / 60 % 60, n % 60)
      : String(format: "%02d:%02d", n / 60, n % 60))
}
/// Absolute target in Unix seconds.
struct TimerFace: View {
  let seconds: Double
  let label: String
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var store: Store { Store.shared }
  var body: some View {
    TimelineView(.periodic(from: .now, by: 1)) { t in
      let current = store.original == seconds
      let date = (current ? store.target : nil) ?? Date(timeIntervalSince1970: seconds)
      let paused = current ? store.paused : nil
      let left = max(0, paused ?? date.timeIntervalSince(t.date))
      let progress = min(1, left / max(1, store.duration ?? left))
      let time =
        store.busy && seconds < 1_000_000_000
        ? "–:––" : clock(t.date.addingTimeInterval(left), at: t.date)
      VStack(spacing: 12) {
        HStack(spacing: 17) {
          ZStack {
            Circle().stroke(.white.opacity(0.1), lineWidth: 6)
            Circle().trim(from: 0, to: progress)
              .stroke(
                AngularGradient(
                  colors: [.ember, Color(red: 1, green: 0.69, blue: 0.28), .ember], center: .center),
                style: StrokeStyle(lineWidth: 6, lineCap: .round)
              )
              .rotationEffect(.degrees(-90))
              .animation(reduced ? nil : .linear(duration: 0.26), value: progress)
            ForEach(0..<12, id: \.self) { i in
              Capsule().fill(.white.opacity(0.46)).frame(width: 1.4, height: 4).offset(y: -31)
                .rotationEffect(.degrees(Double(i) * 30))
            }
            Image(systemName: left == 0 ? "checkmark" : paused == nil ? "timer" : "pause.fill")
              .font(.system(size: 26, weight: .medium)).foregroundStyle(Color.ember)
          }.frame(width: 86, height: 86).fixedSize().accessibilityHidden(true)
          VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.system(size: 15, weight: .medium)).lineLimit(1).foregroundStyle(
              .secondary)
            Text(time).font(.system(size: 44, weight: .medium, design: .rounded)).monospacedDigit()
              .frame(maxWidth: .infinity, alignment: .leading)
              .lineLimit(1).minimumScaleFactor(0.65).frame(height: 54).layoutPriority(1)
              .contentTransition(reduced ? .identity : .numericText(countsDown: true))
              .animation(reduced ? nil : .smooth(duration: 0.22), value: time)
          }.frame(maxWidth: .infinity, alignment: .leading).layoutPriority(1).accessibilityElement(
            children: .combine)
          if current {
            Button {
              store.toggleTimer()
            } label: {
              Image(systemName: paused == nil && left > 0 ? "pause.fill" : "play.fill")
                .font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44)
                .foregroundStyle(.black).background(Color.ember.gradient, in: Circle())
            }.buttonStyle(PressFeedback()).accessibilityLabel(
              left == 0 ? "Start again" : paused == nil ? "Pause timer" : "Resume timer"
            ).help(left == 0 ? "Start again" : paused == nil ? "Pause timer" : "Resume timer")
            ToolbarIcon(
              name: "arrow.counterclockwise", label: "Restart timer", action: { store.restart() })
          }
        }.padding(.vertical, 4)
        if current {
          Divider()
          HStack {
            if paused != nil {
              Label("Paused", systemImage: "pause.circle")
            } else if left <= 0 {
              Label("Complete", systemImage: "checkmark.circle")
            } else {
              Label(
                "Ends at " + date.formatted(date: .omitted, time: .shortened), systemImage: "clock")
            }
            Spacer()
            Button {
              if store.active == nil { store.pin() } else { store.collapse() }
            } label: {
              Label(
                store.active == nil ? "Pin to notch" : "Show in notch",
                systemImage: store.active == nil ? "pin.fill" : "chevron.up"
              )
              .font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.ember)
              .padding(.horizontal, 13).frame(height: 32).background(
                Color.ember.opacity(0.14), in: Capsule())
            }.buttonStyle(PressFeedback())
          }.foregroundStyle(.secondary)
        }
      }.tile()
    }
  }
}
@OpenUIComponent struct Countdown: View {
  var target: Double
  var label: String
  var body: some View {
    TimerFace(seconds: target, label: label)
      .onAppear { Store.shared.recordTimer(target, label) }
      .onChange(of: target) { _, v in Store.shared.recordTimer(v, label) }
      .onChange(of: Store.shared.busy) { _, busy in
        if !busy { Store.shared.recordTimer(target, label) }
      }
      .onChange(of: label) { _, v in if Store.shared.original == target { Store.shared.left = v } }
  }
}

@OpenUIComponent struct IslandCompact: View {
  var left: String
  var right: String
  var body: some View {
    Color.clear.frame(height: 0).accessibilityHidden(true).onAppear {
      Store.shared.recordCompact(left, right)
    }.onChange(of: right) { _, r in Store.shared.recordCompact(left, r) }
  }
}
@OpenUIComponent struct FileCard: View {
  var name: String
  var kind: String
  var body: some View {
    HStack {
      Label(name, systemImage: "doc.text").lineLimit(1)
      Spacer()
      Text(kind).foregroundStyle(.secondary)
    }.font(.callout)
  }
}
@OpenUIComponent struct TestRun: View {
  var total: Int
  var passed: Int
  var failed: Int
  var failures: [String]
  var body: some View {
    VStack(alignment: .leading, spacing: 9) {
      Label(
        "\(passed) passed  ·  \(failed) failed",
        systemImage: failed > 0 ? "exclamationmark.circle" : "checkmark.circle"
      ).font(.headline)
      ProgressView(value: min(1, max(0, Double(passed) / Double(max(1, total)))))
      ForEach(failures.prefix(12).indices, id: \.self) {
        Text(failures[$0]).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
      }
    }.tile()
  }
}
