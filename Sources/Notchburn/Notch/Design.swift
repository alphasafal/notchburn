import SwiftUI

// The content stays opaque against the camera. Only controls use the system material.
extension View {
  @ViewBuilder func controlSurface(opaque: Bool) -> some View {
    if #available(macOS 26, *), !opaque {
      self.glassEffect(.regular, in: Capsule())
    } else {
      self.background(Color(white: opaque ? 0.16 : 0.105), in: Capsule())
    }
  }
}

struct PressFeedback: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) var reduced
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && !reduced ? 0.975 : 1)
      .opacity(enabled ? (configuration.isPressed ? 0.75 : 1) : 0.52)
      .animation(reduced ? nil : .smooth(duration: 0.14), value: configuration.isPressed)
  }
}

struct ToolbarIcon: View {
  let name: String
  let label: String
  let action: () -> Void
  @State private var hovered = false
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    Button(action: action) {
      Image(systemName: name)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(hovered || contrast == .increased ? .white : .white.opacity(0.74))
        .frame(width: 30, height: 30)
        .background(.white.opacity(hovered ? 0.16 : 0), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(PressFeedback()).onHover { hovered = $0 }
    .help(label).accessibilityLabel(label)
  }
}

struct QuickPick: View {
  let index: Int
  let action: () -> Void
  @State private var over = false
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.colorSchemeContrast) private var contrast
  var body: some View {
    Button(action: action) {
      VStack(alignment: .leading, spacing: 11) {
        illustration.frame(maxWidth: .infinity, alignment: .leading).frame(height: 43)
        HStack(spacing: 4) {
          Text(Examples.titles[index]).font(.system(size: 13, weight: .semibold)).lineLimit(1)
          Spacer(minLength: 0)
          Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .bold))
            .foregroundStyle(over ? Color.ember : .white.opacity(0.55))
        }
      }
      .padding(.horizontal, 14).padding(.vertical, 13)
      .background {
        RoundedRectangle(cornerRadius: 19, style: .continuous)
          .fill(
            LinearGradient(
              colors: [Color(white: over ? 0.18 : 0.122), Color(white: over ? 0.13 : 0.073)],
              startPoint: .top, endPoint: .bottom)
          )
          .overlay(alignment: .topLeading) {
            RadialGradient(
              colors: [Color.ember.opacity(over ? 0.17 : 0.07), .clear], center: .topLeading,
              startRadius: 0, endRadius: 115)
          }.clipShape(RoundedRectangle(cornerRadius: 19))
          .overlay(
            RoundedRectangle(cornerRadius: 19).strokeBorder(
              .white.opacity(contrast == .increased ? 0.58 : over ? 0.29 : 0.105)))
      }
      .contentShape(RoundedRectangle(cornerRadius: 19))
    }.buttonStyle(PressFeedback()).onHover { over = $0 }
      .animation(reduced ? nil : .easeOut(duration: 0.16), value: over)
      .accessibilityLabel(Examples.titles[index]).help("Open " + Examples.titles[index])
  }
  @ViewBuilder private var illustration: some View {
    switch index {
    case 0:
      HStack(spacing: 9) {
        ZStack {
          Circle().stroke(.white.opacity(0.12), lineWidth: 3.5)
          Circle().trim(from: 0, to: over ? 0.92 : 0.76).stroke(
            Color.ember.gradient, style: StrokeStyle(lineWidth: 3.5, lineCap: .round)
          ).rotationEffect(.degrees(-90))
          Image(systemName: "play.fill").font(.system(size: 12)).foregroundStyle(Color.ember)
            .offset(x: 1)
        }.frame(width: 35, height: 35)
        Text("25:00").monospacedDigit().font(.system(size: 23, weight: .medium, design: .rounded))
          .minimumScaleFactor(0.8).lineLimit(1)
      }.accessibilityHidden(true)
    case 1:
      HStack(spacing: 8) {
        ZStack {
          RoundedRectangle(cornerRadius: 6).fill(Color.ember.opacity(0.6)).rotationEffect(
            .degrees(over ? -17 : -10)
          ).offset(x: -3, y: 1)
          RoundedRectangle(cornerRadius: 6).fill(Color(red: 1, green: 0.91, blue: 0.79).gradient)
            .overlay {
              VStack(spacing: 3) {
                Text("₹").font(.system(size: 14, weight: .bold)).foregroundStyle(
                  Color.black.opacity(0.85))
                Capsule().fill(.black.opacity(0.35)).frame(width: 17, height: 2)
                Capsule().fill(.black.opacity(0.24)).frame(width: 13, height: 2)
              }
            }.rotationEffect(.degrees(over ? 11 : 7))
        }.frame(width: 27, height: 35).padding(.horizontal, 4)
        HStack(spacing: -6) {
          ForEach(0..<3, id: \.self) { i in
            Image(systemName: "person.fill").font(.system(size: 12)).foregroundStyle(
              i == 0 ? .black : .white
            )
            .frame(width: 27, height: 27).background(
              i == 0 ? Color.ember : Color(white: 0.38 - Double(i) * 0.065), in: Circle()
            )
            .overlay(Circle().strokeBorder(Color(white: 0.14), lineWidth: 1.6))
          }
        }
      }.accessibilityHidden(true)
    default:
      HStack(alignment: .bottom, spacing: 5) {
        ForEach(0..<10, id: \.self) { i in
          let h: CGFloat = [10, 16, 12, 23, 19, 28, 21, 31, 39, 33][i]
          Capsule().fill(i > 6 ? Color.ember : Color.ember.opacity(0.29 + Double(i) * 0.075))
            .frame(maxWidth: 9).frame(height: over && (i % 2 == 0) ? min(43, h + 5) : h)
        }
      }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .accessibilityHidden(true)
    }
  }
}

struct ShortcutRow: View {
  let icon: String
  let name: String
  let action: () -> Void
  @State private var highlighted = false
  var body: some View {
    Button(action: action) {
      HStack(spacing: 7) {
        Image(systemName: icon).font(.system(size: 13, weight: .medium)).foregroundStyle(
          Color.ember)
        Text(name).font(.system(size: 13, weight: .medium))
      }.padding(.horizontal, 10).frame(height: 31).background(
        .white.opacity(highlighted ? 0.13 : 0.065), in: Capsule())
    }.buttonStyle(PressFeedback()).onHover { highlighted = $0 }
  }
}
