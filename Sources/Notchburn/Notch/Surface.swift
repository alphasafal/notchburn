import AppKit
import Carbon
import SwiftUI

enum Mode: Equatable {
  case idle, peek, prompt, answer, island
  var expanded: Bool { self == .answer || self == .prompt }
  static func rest(_ active: Bool) -> Mode { active ? .island : .idle }
}
struct Cutout: Equatable {
  var header: CGFloat { max(40, height + 6) }
  var limit: CGFloat { 420 - header - 89 }
  var width: CGFloat
  var height: CGFloat
  init(safe: CGFloat, gap: CGFloat?) {
    width = safe > 0 ? min(290, max(110, gap ?? 180)) : 114
    height = safe > 0 ? min(60, safe) : 23
  }
  func size(_ mode: Mode, body: CGFloat) -> CGSize {
    switch mode {
    case .idle: return .init(width: width, height: height)
    case .peek: return .init(width: width + 92, height: height + 9)
    case .island: return .init(width: width + 228, height: height + 6)
    case .prompt, .answer:
      return .init(width: 520, height: header + 89 + min(limit, max(1, ceil(body))))
    }
  }
}
final class NotchPanel: NSPanel {
  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }
  override func cancelOperation(_ sender: Any?) { Store.shared.collapse() }
}
@MainActor final class Surface {
  let panel = NotchPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private var shortcut: EventHotKeyRef?
  private var observers: [Any] = []
  private var mounted = false
  private var target: CGRect = .zero
  var screen: NSScreen? {
    NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
  }
  func setup(_ model: Store) {
    panel.level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 2)
    panel.collectionBehavior = [
      .canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle,
    ]
    panel.isOpaque = false
    panel.backgroundColor = .clear
    panel.hasShadow = false
    panel.hidesOnDeactivate = false
    panel.acceptsMouseMovedEvents = true
    panel.isMovable = false
    let host = NSHostingView(rootView: NotchView(model: model))
    host.sizingOptions = []
    panel.contentView = host
    mounted = true
    position(model)
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    if let m = NSEvent.addGlobalMonitorForEvents(
      matching: clicks,
      handler: { _ in
        if model.expanded && !model.confirming { model.collapse() }
      })
    {
      observers.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .leftMouseDown, .scrollWheel],
      handler: { event in
        if event.window === self.panel {
          if event.type == .keyDown {
            if event.keyCode == 53 {
              model.collapse()
              return nil
            }
            if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command {
              switch event.charactersIgnoringModifiers {
              case "q":
                NSApp.terminate(nil)
                return nil
              case ",":
                model.openSettings?()
                return nil
              case "n":
                model.clear()
                return nil
              default: break
              }
            }
            if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "[" {
              model.back()
              return nil
            }
          } else if event.type == .scrollWheel, model.mode == .island,
            abs(event.scrollingDeltaX) > 3
          {
            model.cycle(throttle: true)
            return nil
          }
        } else if event.type == .leftMouseDown && !model.confirming {
          model.collapse()
        }
        return event
      })
    {
      observers.append(m)
    }
    if let m = NSEvent.addGlobalMonitorForEvents(
      matching: [.mouseMoved, .leftMouseDragged],
      handler: { _ in
        if !model.mode.expanded, NSScreen.screens.count > 1, self.screen != self.panel.screen {
          self.position(model)
        }
      })
    {
      observers.append(m)
    }
    observers.append(
      NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
      ) { _ in
        MainActor.assumeIsolated { self.position(model) }
      })
    let nc = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didWakeNotification, NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didActivateApplicationNotification,
    ] {
      observers.append(
        nc.addObserver(forName: name, object: nil, queue: .main) { note in
          let wake = note.name == NSWorkspace.didWakeNotification
          MainActor.assumeIsolated {
            if wake { model.wake() }
            self.position(model)
          }
        })
    }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    InstallEventHandler(
      GetApplicationEventTarget(),
      { _, _, _ in
        Task { @MainActor in Store.shared.togglePanel() }
        return noErr
      }, 1, &spec, nil, nil)
    register()
  }
  func register() {
    if let shortcut { UnregisterEventHotKey(shortcut) }
    let extra = UserDefaults.standard.bool(forKey: "shift") ? shiftKey : 0
    let result = RegisterEventHotKey(
      UInt32(kVK_Space), UInt32(optionKey | extra), EventHotKeyID(signature: 0x4E42_4E31, id: 1),
      GetApplicationEventTarget(), 0, &shortcut)
    if result != noErr {
      Store.shared.notice = "Shortcut unavailable. Try the other shortcut in Settings."
    }
  }
  func position(_ model: Store, focus: Bool = false) {
    guard mounted, let display = (focus || !model.mode.expanded ? screen : panel.screen) ?? screen
    else { return }
    let gap = display.auxiliaryTopRightArea.flatMap { r in
      display.auxiliaryTopLeftArea.map { r.minX - $0.maxX }
    }
    let cutout = Cutout(safe: display.safeAreaInsets.top, gap: gap)
    if model.cutout != cutout { model.cutout = cutout }
    let size = cutout.size(model.mode, body: model.bodyHeight)
    let rect = CGRect(
      x: round(display.frame.midX - size.width / 2), y: display.frame.maxY - size.height,
      width: size.width, height: size.height)
    if !model.mode.expanded && display.visibleFrame == display.frame
      && UserDefaults.standard.bool(forKey: "hideFullscreen")
    {
      panel.orderOut(nil)
      return
    }
    if rect != target {
      let snap =
        target == .zero || target.maxY != rect.maxY || abs(target.midX - rect.midX) > 2
        || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
      target = rect
      panel.hasShadow = model.mode.expanded
      if snap {
        panel.setFrame(rect, display: true)
      } else {
        NSAnimationContext.runAnimationGroup { ctx in
          ctx.duration =
            model.expanded ? (abs(panel.frame.width - rect.width) > 12 ? 0.26 : 0.16) : 0.18
          ctx.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.86, 0.26, 1)
          panel.animator().setFrame(rect, display: true)
        }
      }
    }
    if !panel.isVisible { panel.orderFrontRegardless() }
    if focus {
      panel.makeKeyAndOrderFront(nil)
      model.focusID += 1
    } else if !model.mode.expanded && panel.isKeyWindow {
      panel.resignKey()
    }
  }
}
