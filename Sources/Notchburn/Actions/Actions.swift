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
    NSApp.activate(ignoringOtherApps: true)
    return dialog.runModal() == .alertFirstButtonReturn
  }
  func copy(_ text: String) {
    NSPasteboard.general.clearContents()
    notice =
      NSPasteboard.general.setString(text, forType: .string)
      ? "Copied to clipboard" : "Couldn’t copy"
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
    let tool = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/nb")
    let dest = URL(fileURLWithPath: "/usr/local/bin/nb")
    guard
      confirm(
        "Install command-line tool?",
        "Link \(dest.path) to \(tool.path). Move the app to Applications first.")
    else { return }
    do {
      try FileManager.default.createSymbolicLink(at: dest, withDestinationURL: tool)
      notice = "Installed nb"
    } catch { notice = "Couldn’t create the link. See the manual install steps in README." }
    show()
  }
}
