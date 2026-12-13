import AppKit
import EventKit

enum Access {
  static func resolve(_ path: String, in root: URL?) -> URL? {
    guard let root, !path.isEmpty, !path.contains("\0") else { return nil }
    let base = root.standardizedFileURL.resolvingSymlinksInPath()
    let url = URL(
      fileURLWithPath: path, relativeTo: base.appendingPathComponent("", isDirectory: true)
    ).absoluteURL.standardizedFileURL.resolvingSymlinksInPath()
    guard url.path.hasPrefix(base.path + "/"),
      (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true
    else { return nil }
    return url
  }
}
extension Store {
  func confirm(_ title: String, _ detail: String, button: String = "Continue") -> Bool {
    guard !confirming else { return false }
    confirming = true
    defer { confirming = false }
    let dialog = NSAlert()
    dialog.messageText = title
    dialog.informativeText = detail
    dialog.addButton(withTitle: button)
    dialog.addButton(withTitle: "Cancel")
    return modal { dialog.runModal() == .alertFirstButtonReturn }
  }
  /// Runs a modal dialog above the island. The panel sits at menu-bar level, which would
  /// otherwise cover alerts and open panels centred near the top of the screen.
  func modal<T>(_ body: () -> T) -> T {
    let level = surface.panel.level
    surface.panel.level = .floating
    if let front = NSWorkspace.shared.frontmostApplication, front != .current {
      previousApp = front
    }
    NSApp.activate(ignoringOtherApps: true)
    defer { surface.panel.level = level }
    return body()
  }
  /// Copies text, showing what was copied. Multi-line or shell-like text from a live model
  /// is previewed first, so a friendly label cannot hide a pasted command.
  func copy(_ text: String, untrusted: Bool = false) {
    // Drop C0/C1 controls and bidi overrides; keep newlines, tabs and joiners (emoji, Indic).
    let clean = String(
      String.UnicodeScalarView(
        text.unicodeScalars.filter { s in
          if s == "\n" || s == "\t" { return true }
          if s.properties.generalCategory == .control { return false }
          return !(0x202A...0x202E).contains(s.value) && !(0x2066...0x2069).contains(s.value)
        })
    ).trimmingCharacters(in: .whitespacesAndNewlines)
    let preview = clean.count > 64 ? clean.prefix(64) + "…" : clean[...]
    let risky =
      clean.contains("\n")
      || clean.range(
        of: #"(\$\(|`|\|\s*(sh|bash|zsh)\b|curl |sudo |rm -)"#, options: .regularExpression) != nil
    if untrusted && risky && !confirm("Copy this text?", String(clean.prefix(600)), button: "Copy")
    {
      return
    }
    NSPasteboard.general.clearContents()
    notice =
      NSPasteboard.general.setString(clean, forType: .string)
      ? "Copied: " + preview : "Couldn’t copy"
  }
  func browse(_ url: URL) {
    guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
      url.user == nil, url.password == nil,
      confirm("Open this link?", url.absoluteString)
    else { return }
    NSWorkspace.shared.open(url)
  }
  func openFile(_ path: String, line: Int?) {
    guard
      let url = Access.resolve(path, in: cwd)
        ?? (file?.source?.path == path && line == nil ? file?.source : nil)
    else {
      notice = "Only files in this command’s folder are available."
      return
    }
    guard let line else {
      if confirm("Reveal in Finder?", url.path) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
      }
      return
    }
    let editor = UserDefaults.standard.string(forKey: "editor") ?? "vscode"
    guard ["vscode", "cursor", "xcode"].contains(editor), line > 0, line <= 10_000_000,
      confirm("Open in \(editor)?", "\(url.path) · line \(line)"),
      Access.resolve(path, in: cwd) == url
    else { return }
    var c = URLComponents()
    if editor == "xcode" {
      c.scheme = "xcode"
      c.host = "file"
      c.path = url.path
      c.queryItems = [URLQueryItem(name: "line", value: String(line))]
    } else {
      c.scheme = editor
      c.host = "file"
      c.path = url.path + ":" + String(line)
    }
    guard let link = c.url, NSWorkspace.shared.open(link) else {
      notice = "Editor unavailable. Choose another editor in Settings."
      return
    }
  }
  func timer(seconds: Int, label: String) {
    guard (1...604800).contains(seconds), confirm("Start timer?", "\(label) · \(seconds) seconds")
    else { return }
    play(Examples.timer(seconds, label: label), label)
  }
  func addEvent(_ event: AddCalendarEvent) {
    guard (1...10080).contains(event.minutes), (0...32_503_680_000).contains(event.start) else {
      notice = "Invalid date or duration"
      return
    }
    let start = Date(timeIntervalSince1970: event.start)
    guard
      confirm(
        "Add calendar event?", "\(event.title)\n\(start.formatted()) · \(event.minutes) minutes")
    else { return }
    Task {
      do {
        let store = data.calendar
        guard try await store.requestWriteOnlyAccessToEvents(),
          let calendar = store.defaultCalendarForNewEvents
        else { throw Problem("Allow Calendar access in System Settings.") }
        let item = EKEvent(eventStore: store)
        item.title = event.title
        item.calendar = calendar
        item.startDate = start
        item.endDate = start.addingTimeInterval(Double(event.minutes) * 60)
        try store.save(item, span: .thisEvent)
        notice = "Event added"
      } catch { notice = error.localizedDescription }
    }
  }
  func addReminder(_ reminder: AddReminder) {
    if let due = reminder.due, !(0...32_503_680_000).contains(due) {
      notice = "Invalid date"
      return
    }
    let date = reminder.due.map(Date.init(timeIntervalSince1970:))
    guard confirm("Add reminder?", reminder.title + "\n" + (date?.formatted() ?? "No date")) else {
      return
    }
    Task {
      do {
        let store = data.calendar
        guard try await store.requestFullAccessToReminders(),
          let calendar = store.defaultCalendarForNewReminders()
        else { throw Problem("Allow Reminders access in System Settings.") }
        let item = EKReminder(eventStore: store)
        item.title = reminder.title
        item.calendar = calendar
        if let date {
          item.dueDateComponents = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute], from: date)
        }
        try store.save(item, commit: true)
        notice = "Reminder added"
      } catch { notice = error.localizedDescription }
    }
  }
  func install() {
    let app = Bundle.main.bundleURL
    let tool = app.appendingPathComponent("Contents/Helpers/nb")
    let fm = FileManager.default
    let home = fm.homeDirectoryForCurrentUser
    // A link into a disk image or a translocated copy would dangle after eject or relaunch.
    guard app.path.hasPrefix("/Applications/") || app.path.hasPrefix(home.path + "/Applications/"),
      fm.isExecutableFile(atPath: tool.path)
    else {
      notice = "Move Notchburn to Applications, reopen it, then install the command-line tool."
      show()
      return
    }
    let system = URL(fileURLWithPath: "/usr/local/bin")
    let user = home.appendingPathComponent(".local/bin")
    let folder = fm.isWritableFile(atPath: system.path) ? system : user
    let dest = folder.appendingPathComponent("nb")
    guard confirm("Install command-line tool?", "Link \(dest.path) to \(tool.path).") else {
      return
    }
    do {
      try fm.createDirectory(at: folder, withIntermediateDirectories: true)
      if let existing = try? fm.destinationOfSymbolicLink(atPath: dest.path) {
        guard existing.hasSuffix("/Contents/Helpers/nb") else {
          throw Problem("\(dest.path) already exists")
        }
        try fm.removeItem(at: dest)
      }
      try fm.createSymbolicLink(at: dest, withDestinationURL: tool)
      let onPath = (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":")
        .contains { $0 == folder.path }
      notice =
        onPath || folder == system
        ? "Installed nb. Try: nb npm test"
        : "Installed nb in ~/.local/bin. If your shell can’t find it, add that folder to your PATH."
    } catch {
      notice = "Couldn’t create the link: \(error.localizedDescription)"
    }
    show()
  }
}
