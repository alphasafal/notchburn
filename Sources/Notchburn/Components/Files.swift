import OpenUI
import SwiftUI

/// Amount in the user's local currency. The bill total is editable before copying.
enum Money {
  static var code: String { Locale.current.currency?.identifier ?? "USD" }
  static var symbol: String { Locale.current.currencySymbol ?? "$" }
  /// UPI wording only makes sense for rupees.
  static var upi: Bool { code == "INR" }
  static func format(_ value: Double) -> String {
    value.formatted(.currency(code: code).precision(.fractionLength(2)))
  }
}

@OpenUIComponent struct Split: View {
  var total: Double
  @OpenUIBinding var people: Double
  @State private var adjusted: Double? = nil
  @Environment(\.accessibilityReduceMotion) private var reduced
  private var amount: Double { min(1e10, max(0, adjusted ?? total)) }
  private var count: Int { people > 0 ? Int(min(30, max(1, people.rounded()))) : 4 }
  private var share: String { Money.format(amount / Double(count)) }
  private var party: String { count == 1 ? "1 person" : "\(count) people" }
  var body: some View {
    let size = Binding<Double>(
      get: { Double(count) }, set: { $people.binding.wrappedValue = min(30, max(1, $0)) })
    VStack(alignment: .leading, spacing: 14) {
      HStack(spacing: 12) {
        VStack(alignment: .leading, spacing: 2) {
          Text("Per person").foregroundStyle(.secondary)
          Text(share).font(.system(size: 36, weight: .semibold, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.55)
            .contentTransition(reduced ? .identity : .numericText(value: amount / Double(count)))
            .animation(reduced ? nil : .smooth(duration: 0.18), value: share)
        }.accessibilityElement(children: .combine)
        Spacer(minLength: 0)
        VStack(alignment: .trailing, spacing: 5) {
          Text("Bill total").foregroundStyle(.secondary)
          HStack(spacing: 4) {
            Text(Money.symbol).foregroundStyle(.secondary)
            TextField(
              "Bill total", value: Binding(get: { amount }, set: { adjusted = $0 }),
              format: .number.precision(.fractionLength(0...2))
            )
            .textFieldStyle(.plain).multilineTextAlignment(.trailing).frame(width: 104)
          }.font(.system(size: 16, weight: .medium)).padding(.horizontal, 10).frame(height: 32)
            .background(.white.opacity(0.085), in: RoundedRectangle(cornerRadius: 9))
        }
      }
      Divider()
      HStack(spacing: 9) {
        Label(party, systemImage: "person.2.fill").monospacedDigit().frame(
          width: 108, alignment: .leading)
        ToolbarIcon(name: "minus.circle.fill", label: "One fewer person") { size.wrappedValue -= 1 }
          .disabled(count == 1)
        Slider(value: size, in: 1...30, step: 1).accessibilityLabel("Party size")
          .accessibilityValue(party)
        ToolbarIcon(name: "plus.circle.fill", label: "One more person") { size.wrappedValue += 1 }
          .disabled(count == 30)
      }
      Button {
        Store.shared.copy(
          "Bill split · \(party). Please send \(share) each\(Money.upi ? " via UPI" : ""). Thanks!")
      } label: {
        Label(Money.upi ? "Copy UPI message" : "Copy message", systemImage: "doc.on.doc")
          .frame(maxWidth: .infinity)
      }.buttonStyle(EmberButton())
    }.tile()
  }
}
@OpenUIComponent struct Spreadsheet: View {
  var headers: [String]
  var rows: [[String]]
  @OpenUIBinding var column: String
  @State private var line = false
  @State private var selected: Int? = nil
  @State private var locked = false
  private var numeric: [Int] {
    headers.indices.filter { i in
      rows.contains { $0.indices.contains(i) && Extract.number($0[i]) != nil }
    }
  }
  var body: some View {
    VStack(spacing: 12) {
      if let i = numeric.first(where: { headers[$0] == column }) ?? numeric.first(where: { $0 != 0 }
      )
        ?? numeric.first
      {
        let pairs = rows.prefix(500).compactMap { row -> (String, Double)? in
          guard row.indices.contains(i), let n = Extract.number(row[i]) else { return nil }
          return (row.first ?? "", n)
        }
        let row = selected.flatMap { pairs.indices.contains($0) ? pairs[$0] : nil }
        HStack(spacing: 12) {
          VStack(alignment: .leading, spacing: 2) {
            Text(row?.0 ?? "Total · \(pairs.count) values").font(.callout).foregroundStyle(
              .secondary
            ).lineLimit(1)
            Text(
              (row?.1 ?? pairs.reduce(0) { $0 + $1.1 }).formatted(
                .number.precision(.fractionLength(0...3)))
            )
            .font(.system(size: 27, weight: .semibold, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.55)
          }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
          if locked {
            ToolbarIcon(name: "xmark.circle.fill", label: "Show total") {
              locked = false
              selected = nil
            }
          }
          Picker(
            "Column",
            selection: Binding(get: { headers[i] }, set: { $column.binding.wrappedValue = $0 })
          ) {
            ForEach(numeric, id: \.self) { Text(headers[$0]).tag(headers[$0]) }
          }.labelsHidden().frame(width: 130)
          Picker("Chart style", selection: $line) {
            Image(systemName: "chart.bar.fill").accessibilityLabel("Bars").tag(false)
            Image(systemName: "chart.xyaxis.line").accessibilityLabel("Line").tag(true)
          }.labelsHidden().pickerStyle(.segmented).frame(width: 84)
        }
        Plot(
          values: pairs.map { $0.1 }, labels: pairs.map { $0.0 }, line: line, selection: $selected,
          locked: $locked
        ).onChange(of: i) { _, _ in
          selected = nil
          locked = false
        }
      } else {
        Text("No numeric column found.")
      }
    }.tile()
  }
}
