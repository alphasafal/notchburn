import AppKit
import Carbon
import SwiftUI

enum Mode: Equatable {
  case idle, peek, prompt, answer, island
  /// An agent is waiting for the user to allow or deny a tool call.
  case approval
  var expanded: Bool { self == .answer || self == .prompt }
  static func rest(_ active: Bool) -> Mode { active ? .island : .idle }
}
struct Cutout: Equatable {
  /// The fixed transparent canvas the island morphs inside. The window never resizes, so
  /// tracking areas stay stable and every size change is a GPU-driven SwiftUI spring.
  static let canvas = CGSize(width: 640, height: 470)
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
    // For approvals, `body` is the extra height of a diff preview (0 without one).
    // For approvals, `body` is the measured height of the card's content.
    case .approval: return .init(width: 520, height: height + 18 + min(max(body, 100), 380))
    case .prompt, .answer:
      return .init(width: 520, height: header + 89 + min(limit, max(1, ceil(body))))
    }
  }
  /// Outward "shoulder" radius where the island meets the top edge of the screen,
  /// so the shape flows out of the hardware notch instead of looking pasted on.
  func ears(_ mode: Mode) -> CGFloat {
    switch mode {
    case .idle: return 0
    case .peek, .island: return 7
    case .prompt, .answer, .approval: return 14
    }
  }
  func corner(_ mode: Mode) -> CGFloat {
    switch mode {
    case .idle: return 12
    case .peek, .island: return 15
    case .approval: return 24
    case .prompt, .answer: return 28
    }
  }
  /// Total drawn width including both shoulders.
  func outer(_ mode: Mode, body: CGFloat) -> CGSize {
    let s = size(mode, body: body)
    return .init(width: s.width + 2 * ears(mode), height: s.height)
  }
}
final class NotchPanel: NSPanel {
  /// Only the expanded panel takes keyboard focus (for its text field). Collapsed islands,
  /// pins and permission requests never do, so keystrokes meant for another app can't land
  /// here, and least of all on an Allow button.
  override var canBecomeKey: Bool { Store.shared.mode.expanded }
  override var canBecomeMain: Bool { false }
  override func cancelOperation(_ sender: Any?) { Store.shared.collapse() }
}
@MainActor final class Surface {
  let panel = NotchPanel(
    contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered,
    defer: false)
  private var shortcut: EventHotKeyRef?
  private var hotKeyHandler: EventHandlerRef?
  private var observers: [Any] = []
  private var mounted = false
  private(set) var frame: CGRect = .zero
  private weak var model: Store?
  /// Hover state with hysteresis: enter on the visible shape, leave only once the pointer
  /// is clearly outside a larger margin for a short grace period.
  private var inside = false
  private var leaving: Task<Void, Never>?
  private var watchdog: Task<Void, Never>?
  /// The island lives on the built-in notch display unless the user prefers the pointer's display.
  var screen: NSScreen? {
    if UserDefaults.standard.bool(forKey: "followPointer") {
      // NSMouseInRect includes the top edge, where the pointer sits when it hits the notch.
      return NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) }
        ?? panel.screen ?? NSScreen.screens.first
    }
    // The built-in notch display, else the menu-bar display. Never NSScreen.main, which
    // follows keyboard focus and would make the island jump between displays.
    return NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first
  }
  func setup(_ model: Store) {
    self.model = model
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
    panel.ignoresMouseEvents = true
    let host = NSHostingView(rootView: NotchView(model: model))
    host.sizingOptions = []
    panel.contentView = host
    mounted = true
    position(model)
    let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    if let m = NSEvent.addGlobalMonitorForEvents(
      matching: clicks,
      handler: { [weak self] _ in
        guard let self, model.expanded, !model.confirming else { return }
        if !self.interactiveRect(model).contains(NSEvent.mouseLocation) { model.collapse() }
      })
    {
      observers.append(m)
    }
    if let m = NSEvent.addLocalMonitorForEvents(
      matching: [
        .keyDown, .leftMouseDown, .scrollWheel, .mouseMoved, .leftMouseDragged, .leftMouseUp,
      ],
      handler: { [weak self] event in
        guard let self else { return event }
        if [.mouseMoved, .leftMouseDragged, .leftMouseUp].contains(event.type) {
          self.track()
          return event
        }
        if event.window === self.panel {
          if event.type == .keyDown {
            // Let Esc cancel an input-method composition (e.g. Japanese) instead of closing.
            if event.keyCode == 53, let editor = self.panel.firstResponder as? NSTextView,
              editor.hasMarkedText()
            {
              return event
            }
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
              case "[":
                model.back()
                return nil
              default: break
              }
            }
          } else if event.type == .scrollWheel, model.mode == .island, !model.busy,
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
      handler: { [weak self] _ in self?.track() })
    {
      observers.append(m)
    }
    observers.append(
      NotificationCenter.default.addObserver(
        forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
      ) { [weak self] _ in
        MainActor.assumeIsolated { self?.position(model) }
      })
    let nc = NSWorkspace.shared.notificationCenter
    for name in [
      NSWorkspace.didWakeNotification, NSWorkspace.activeSpaceDidChangeNotification,
      NSWorkspace.didActivateApplicationNotification,
    ] {
      observers.append(
        nc.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
          let wake = note.name == NSWorkspace.didWakeNotification
          MainActor.assumeIsolated {
            if wake { model.wake() }
            self?.position(model)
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
      }, 1, &spec, nil, &hotKeyHandler)
    register()
  }
  func register() {
    if let shortcut { UnregisterEventHotKey(shortcut) }
    shortcut = nil
    let extra = UserDefaults.standard.bool(forKey: "shift") ? shiftKey : 0
    let result = RegisterEventHotKey(
      UInt32(kVK_Space), UInt32(optionKey | extra), EventHotKeyID(signature: 0x4E42_4E31, id: 1),
      GetApplicationEventTarget(), 0, &shortcut)
    if result != noErr {
      Store.shared.notice = "Shortcut unavailable. Try the other shortcut in Settings."
    }
  }
  /// The island's current on-screen rectangle (screen coordinates, origin bottom-left).
  func interactiveRect(_ model: Store) -> CGRect {
    let s = model.cutout.outer(model.mode, body: model.shapeBody)
    return CGRect(
      x: frame.midX - s.width / 2, y: frame.maxY - s.height, width: s.width, height: s.height)
  }
  /// Decide hover and click-through purely from geometry. Called on every pointer move.
  func track() {
    guard let model, mounted else { return }
    let point = NSEvent.mouseLocation
    if !model.mode.expanded, NSScreen.screens.count > 1, let s = screen,
      s != panel.screen || !panel.isVisible, UserDefaults.standard.bool(forKey: "followPointer")
    {
      position(model)
      return
    }
    guard panel.isVisible else {
      resetHover()
      return
    }
    let rect = interactiveRect(model)
    let hit = rect.insetBy(dx: -2, dy: -3).contains(point)
    // Outside the island the canvas is fully click-through, so it never blocks the menu bar.
    // A drag that started inside (text selection, scroller) keeps the panel until release.
    let dragging = NSEvent.pressedMouseButtons & 1 != 0 && !panel.ignoresMouseEvents
    if panel.ignoresMouseEvents == hit && !(dragging && !hit) { panel.ignoresMouseEvents = !hit }
    let enter = rect.insetBy(dx: -4, dy: -4).contains(point)
    let stay = rect.insetBy(dx: -16, dy: -14).contains(point)
    if !inside && enter {
      inside = true
      leaving?.cancel()
      leaving = nil
      model.hoverChange(true)
      startWatchdog()
    } else if inside && stay {
      leaving?.cancel()
      leaving = nil
    } else if inside && !stay && leaving == nil {
      leaving = Task { [weak self] in
        try? await Task.sleep(for: .milliseconds(140))
        guard let self, !Task.isCancelled, let model = self.model else { return }
        let rect = self.interactiveRect(model).insetBy(dx: -16, dy: -14)
        self.leaving = nil
        guard !rect.contains(NSEvent.mouseLocation) else { return }
        self.inside = false
        self.watchdog?.cancel()
        model.hoverChange(false)
      }
    }
  }
  private func resetHover() {
    leaving?.cancel()
    leaving = nil
    watchdog?.cancel()
    if inside {
      inside = false
      if model?.mode == .peek { model?.hoverChange(false) }
    }
  }
  /// Pointer events are not always delivered while another app owns the cursor, so poll
  /// gently while hovering to guarantee we notice the exit. Stops as soon as hover ends.
  private func startWatchdog() {
    watchdog?.cancel()
    watchdog = Task { [weak self] in
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(120))
        guard let self, self.inside else { return }
        self.track()
      }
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
    // Permission requests show even over full-screen apps: an agent is blocked on them.
    if !model.mode.expanded && model.mode != .approval && display.visibleFrame == display.frame
      && UserDefaults.standard.bool(forKey: "hideFullscreen")
    {
      panel.orderOut(nil)
      resetHover()
      return
    }
    let canvas = CGRect(
      x: round(display.frame.midX - Cutout.canvas.width / 2),
      y: display.frame.maxY - Cutout.canvas.height,
      width: Cutout.canvas.width, height: Cutout.canvas.height)
    if canvas != frame {
      frame = canvas
      panel.setFrame(canvas, display: true)
    }
    if !panel.isVisible { panel.orderFrontRegardless() }
    if focus {
      panel.ignoresMouseEvents = false
      panel.makeKeyAndOrderFront(nil)
      model.focusID += 1
    } else if !model.mode.expanded && panel.isKeyWindow {
      // resignKey() is only a notification hook. Re-ordering the panel hands keyboard focus
      // back to the app underneath; screen updates are held so the island never blinks.
      panel.disableScreenUpdatesUntilFlush()
      panel.orderOut(nil)
      panel.orderFrontRegardless()
      // After a dialog we are the active app; give focus back to whoever had it.
      if NSApp.isActive, let previous = model.previousApp {
        previous.activate()
        model.previousApp = nil
      }
    }
    track()
  }
}
