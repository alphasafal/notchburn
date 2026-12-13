import AppKit
import OpenUI
import ServiceManagement
import SwiftUI

@main @MainActor struct Notchburn {
  static func main() {
    if CommandLine.arguments.contains("--export-spec") {
      print(Catalog.library.specJSON)
      return
    }
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = Menu()
    app.delegate = delegate
    withExtendedLifetime(delegate) { app.run() }
  }
}

@MainActor final class Menu: NSObject, NSApplicationDelegate, NSMenuDelegate {
  private var item: NSStatusItem!
  private var settings: NSWindow?
  let model = Store.shared
  func applicationDidFinishLaunching(_ notification: Notification) {
    UserDefaults.standard.register(defaults: ["hideFullscreen": true, "hoverOpens": true])
    NSApp.mainMenu = Menu.editing()
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(
      systemSymbolName: "flame.fill", accessibilityDescription: "Notchburn")
    item.menu = NSMenu()
    item.menu?.delegate = self
    model.openSettings = { [weak self] in self?.preferences() }
    model.start()
  }
  func applicationWillTerminate(_ notification: Notification) { model.persist() }
  /// Accessory apps have no visible menu bar, but AppKit still routes ⌘C, ⌘V, ⌘X, ⌘A and ⌘Z
  /// through the main menu. Without one, paste does nothing in any text field.
  static func editing() -> NSMenu {
    let main = NSMenu()
    let appItem = NSMenuItem()
    let app = NSMenu()
    app.addItem(
      withTitle: "Quit Notchburn", action: #selector(NSApplication.terminate(_:)),
      keyEquivalent: "q")
    appItem.submenu = app
    main.addItem(appItem)
    let editItem = NSMenuItem()
    let edit = NSMenu(title: "Edit")
    edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
    let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
    redo.keyEquivalentModifierMask = [.command, .shift]
    edit.addItem(.separator())
    edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
    edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
    edit.addItem(
      withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
    editItem.submenu = edit
    main.addItem(editItem)
    let windowItem = NSMenuItem()
    let window = NSMenu(title: "Window")
    window.addItem(
      withTitle: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
    windowItem.submenu = window
    main.addItem(windowItem)
    return main
  }
  func menuNeedsUpdate(_ menu: NSMenu) {
    menu.removeAllItems()
    func add(_ name: String, _ selector: Selector, _ key: String = "") {
      let entry = menu.addItem(withTitle: name, action: selector, keyEquivalent: key)
      entry.target = self
    }
    add("Open Notchburn", #selector(showPanel))
    add("New question", #selector(newTurn), "n")
    if model.cliPending != nil { add("Last command", #selector(lastCommand)) }
    if !model.pins.isEmpty {
      menu.addItem(.separator())
      for (index, pin) in model.pins.enumerated() {
        add("Pin · " + String(pin.title.prefix(42)), #selector(openPin(_:)))
        menu.items.last?.tag = index
      }
    }
    menu.addItem(.separator())
    add("Settings…", #selector(preferences), ",")
    add("Install command-line tool…", #selector(install))
    menu.addItem(.separator())
    add("Quit Notchburn", #selector(quit), "q")
  }
  @objc func openPin(_ sender: NSMenuItem) {
    guard model.pins.indices.contains(sender.tag), model.mode != .approval else { return }
    model.stop()
    model.remember()
    model.restore(model.pins[sender.tag])
    model.mode = .answer
    model.show()
  }
  @objc func showPanel() { model.show() }
  @objc func newTurn() { model.clear() }
  @objc func lastCommand() { model.openLastCommand() }
  @objc func install() { model.install() }
  @objc func quit() { NSApp.terminate(nil) }
  @objc func preferences() {
    model.collapse()
    if settings == nil {
      let window = NSWindow(
        contentViewController: NSHostingController(rootView: Preferences(model: model)))
      window.title = "Notchburn Settings"
      window.styleMask = [.titled, .closable]
      window.isReleasedWhenClosed = false
      window.center()
      settings = window
    }
    NSApp.activate(ignoringOtherApps: true)
    settings?.makeKeyAndOrderFront(nil)
  }
}

struct Preferences: View {
  let model: Store
  @State private var endpoint = Config.endpoint
  @State private var name = Config.model
  @State private var key = ""
  @State private var message = ""
  @AppStorage("shift") var shift = false
  @AppStorage("editor") var editor = "vscode"
  @AppStorage("hideFullscreen") var hideFullscreen = true
  @AppStorage("followPointer") var followPointer = false
  @AppStorage("hoverOpens") var hoverOpens = true
  @State private var login = SMAppService.mainApp.status == .enabled
  private var preset: String {
    switch endpoint {
    case Config.gateway: "gateway"
    case "http://127.0.0.1:11434/v1": "local"
    case "https://openrouter.ai/api/v1": "router"
    default: "custom"
    }
  }
  var body: some View {
    Form {
      Section("Connection") {
        Picker(
          "Provider",
          selection: Binding(
            get: { preset },
            set: { value in
              switch value {
              case "gateway":
                endpoint = Config.gateway
                name = Config.defaultModel
              case "local":
                endpoint = "http://127.0.0.1:11434/v1"
                name = "qwen3:8b"
              case "router":
                endpoint = "https://openrouter.ai/api/v1"
                name = ""
              default:
                endpoint = ""
                name = ""
              }
              key = ""
              message = ""
            })
        ) {
          Text("OpenUI Gateway").tag("gateway")
          Text("Local Ollama").tag("local")
          Text("OpenRouter").tag("router")
          Text("Custom").tag("custom")
        }
        TextField("Base URL", text: $endpoint).onChange(of: endpoint) { _, _ in
          key = ""
          message = ""
        }
        TextField("Model ID", text: $name)
        SecureField("API key", text: $key, prompt: Text("Stored in Keychain · leave blank to keep"))
        Text(
          "Quick starts work offline. Local servers can run without a key. Free gateway models may use prompts for training."
        ).font(.caption).foregroundStyle(.secondary)
        HStack {
          Button("Remove saved key", role: .destructive) {
            if model.confirm("Remove the saved key?", endpoint), Keyring.save("", for: endpoint) {
              key = ""
              model.keyPresent = Keyring.exists(model.endpoint)
              message = "Key removed"
            }
          }.disabled(endpoint.isEmpty || (endpoint == model.endpoint && !model.keyPresent))
          Spacer()
          Button("Save connection") { save() }.keyboardShortcut(.defaultAction)
        }
        if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.primary) }
      }
      Section("On this Mac") {
        Picker("Shortcut", selection: $shift) {
          Text("⌥ Space").tag(false)
          Text("⇧ ⌥ Space").tag(true)
        }.onChange(of: shift) { _, _ in model.surface.register() }
        Picker("Editor", selection: $editor) {
          Text("VS Code").tag("vscode")
          Text("Cursor").tag("cursor")
          Text("Xcode").tag("xcode")
        }
        Toggle("Open when hovering the notch", isOn: $hoverOpens)
          .help("Turn off to open only with a click or the shortcut")
        Toggle("Hide when the menu bar and Dock are hidden", isOn: $hideFullscreen)
        Picker("Show island on", selection: $followPointer) {
          Text("Display with the notch").tag(false)
          Text("Display with the pointer").tag(true)
        }.onChange(of: followPointer) { _, _ in model.surface.position(model) }
        Toggle("Open at login", isOn: $login).onChange(of: login) { _, on in
          let service = SMAppService.mainApp
          guard on != (service.status == .enabled) else { return }
          do {
            if on { try service.register() } else { try service.unregister() }
          } catch {
            message = "Couldn’t change login item. Move Notchburn to Applications first."
          }
          if service.status == .requiresApproval {
            message = "Allow Notchburn in Login Items to finish."
            SMAppService.openSystemSettingsLoginItems()
          }
          login = service.status == .enabled
        }
      }
    }.formStyle(.grouped).frame(width: 516, height: 640)
  }
  func save() {
    guard Config.url(endpoint) != nil, !name.isEmpty else {
      message = "Enter an HTTPS or loopback base URL and model ID."
      return
    }
    if !key.isEmpty && !Keyring.save(key, for: endpoint) {
      message = "Could not save to Keychain."
      return
    }
    key = ""
    UserDefaults.standard.set(endpoint, forKey: "endpoint")
    UserDefaults.standard.set(name, forKey: "model")
    model.endpoint = endpoint
    model.keyPresent = Keyring.exists(endpoint)
    message = model.live ? "Connection saved" : "Saved · using offline examples"
  }
}
