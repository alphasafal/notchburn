import AppKit
import OpenUI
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
    UserDefaults.standard.register(defaults: ["hideFullscreen": true])
    item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    item.button?.image = NSImage(
      systemSymbolName: "flame.fill", accessibilityDescription: "Notchburn")
    item.menu = NSMenu()
    item.menu?.delegate = self
    model.openSettings = { [weak self] in self?.preferences() }
    model.start()
  }
  func applicationWillTerminate(_ notification: Notification) { model.persist() }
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
    guard model.pins.indices.contains(sender.tag) else { return }
    model.stop()
    model.remember()
    model.restore(model.pins[sender.tag])
    model.mode = .answer
    model.show()
  }
  @objc func showPanel() { model.show() }
  @objc func newTurn() { model.clear() }
  @objc func lastCommand() {
    guard let r = model.cliPending else { return }
    model.cliPending = nil
    model.play(r.result(model.pendingStatus), r.name, directory: r.directory)
  }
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
        Toggle("Hide when the menu bar and Dock are hidden", isOn: $hideFullscreen)
      }
    }.formStyle(.grouped).frame(width: 516, height: 552)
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
