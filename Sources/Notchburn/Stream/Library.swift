import OpenUI
import SwiftUI

@OpenUIAction struct CopyText { var text: String }
@OpenUIAction struct StartTimer {
  var seconds: Int
  var label: String
}
@OpenUIAction struct PinToNotch {}
/// Copies a shareable image of the last agent turn to the clipboard.
@OpenUIAction struct ShareCard { var stats: String }
@OpenUIAction struct OpenInEditor {
  var path: String
  var line: Int
}
@OpenUIAction struct RevealInFinder { var path: String }
/// Start is Unix time in seconds.
@OpenUIAction struct AddCalendarEvent {
  var title: String
  var start: Double
  var minutes: Int
}
@OpenUIAction struct AddReminder {
  var title: String
  var due: Double?
}

/// Current conditions. Ask before sharing a place.
@OpenUITool(returns: String.self) struct Weather { var place: String? }
/// Driving time from current location in minutes.
@OpenUITool(returns: Double.self) struct Eta { var destination: String }
/// Upcoming events in the next day or week.
@OpenUIName("calendar") @OpenUITool(returns: String.self) struct Agenda { var range: String }
/// Local resource status. Refresh every 5 seconds.
@OpenUIName("system") @OpenUITool(returns: String.self) struct Device {}
@OpenUITool(returns: String.self) struct Now {}
@OpenUIName("file") @OpenUITool(returns: String.self) struct Attachment { var id: String }

enum Catalog {
  static let library = OpenUILibrary(
    root: Stack.self,
    components: [
      Stack.self, Column.self, Row.self, Card.self, BodyText.self, Heading.self, Press.self,
      Switcher.self, RangeInput.self,
      Select.self, Entry.self, Stat.self, Meter.self, Dial.self, DataChart.self, DataTable.self,
      Countdown.self, IslandCompact.self,
      FileCard.self, TestRun.self, Split.self, Spreadsheet.self,
    ],
    actions: [
      CopyText.self, StartTimer.self, PinToNotch.self, OpenInEditor.self, RevealInFinder.self,
      AddCalendarEvent.self, AddReminder.self, ShareCard.self,
    ],
    tools: [Weather.self, Eta.self, Agenda.self, Device.self, Now.self, Attachment.self])
}

struct RenderedAnswer: View {
  @Bindable var model: Store
  @State private var warning = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 8) {
      OpenUIView(model.program, isStreaming: model.busy, state: $model.fields) { scope in
        if !scope.query.errors.isEmpty {
          HStack {
            Text("Couldn’t refresh this data.")
            Button("Retry") { scope.query.retry() }
          }
        }
        scope.defaultContent
      }
      .openUILibrary(Catalog.library)
      .openUITool(Device.self) { _ in await model.data.system() }
      .openUITool(Now.self) { _ in Date.now.formatted() + " · " + TimeZone.current.identifier }
      .openUITool(Weather.self) { args in try await model.data.weather(args.place) }
      .openUITool(Agenda.self) { args in try await model.data.events(args.range) }
      .openUITool(Eta.self) { args in try await model.data.eta(args.destination) }
      .openUITool(Attachment.self) { args in
        guard let file = model.file, args.id == file.name else {
          throw Problem("No matching attachment")
        }
        return file.text
      }
      .onOpenUIAction(CopyText.self) { model.copy($0.text, untrusted: !model.offline) }
      .onOpenUIAction(ShareCard.self) { model.shareCard($0.stats) }
      .onOpenUIAction(StartTimer.self) { model.timer(seconds: $0.seconds, label: $0.label) }
      .onOpenUIAction(PinToNotch.self) { _ in
        if model.active == nil { model.pin() } else { model.collapse() }
      }
      .onOpenUIAction(OpenInEditor.self) { model.openFile($0.path, line: $0.line) }
      .onOpenUIAction(RevealInFinder.self) { model.openFile($0.path, line: nil) }
      .onOpenUIAction(AddCalendarEvent.self) { model.addEvent($0) }
      .onOpenUIAction(AddReminder.self) { model.addReminder($0) }
      .onOpenUIAction { event in
        switch event {
        case .openURL(let url, _): model.browse(url)
        case .continueConversation(let message, _, _): model.ask(message)
        case .custom: model.notice = "Unsupported action"
        }
      }
      .onOpenUIError { issues in
        warning = issues.first.map { String($0.message.prefix(155)) } ?? ""
      }
      .disabled(model.busy)
      if !warning.isEmpty && !model.busy {
        Label(warning, systemImage: "exclamationmark.triangle").font(.caption).tile()
      }
    }
  }
}
