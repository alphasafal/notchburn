import Foundation
import PDFKit
import UniformTypeIdentifiers
import Vision

struct Extract: Sendable {
  let name: String
  let kind: String
  let text: String
  var rows: [[String]] = []
  var source: URL?
  static func read(_ url: URL) async throws -> Extract {
    if !url.isFileURL {
      guard ["https", "http"].contains(url.scheme?.lowercased() ?? ""), url.host != nil,
        url.user == nil, url.password == nil
      else { throw Problem("Choose a public web link.") }
      return Extract(
        name: url.host ?? "Link", kind: "URL", text: String(url.absoluteString.prefix(4096)))
    }
    let scoped = url.startAccessingSecurityScopedResource()
    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
    let meta = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
    guard meta.isRegularFile == true, let size = meta.fileSize, size <= 20_000_000 else {
      throw Problem("Choose a regular file under 20 MB.")
    }
    let ext = url.pathExtension.lowercased()
    var result = Extract(name: url.lastPathComponent, kind: "Text", text: "")
    func make(_ kind: String, _ s: String, rows: [[String]] = []) -> Extract {
      Extract(
        name: url.lastPathComponent, kind: kind, text: String(s.prefix(24000)), rows: rows,
        source: url)
    }
    if ext == "pdf" {
      guard let doc = PDFDocument(url: url), !doc.isLocked else {
        throw Problem("Unlock this PDF first.")
      }
      result = make(
        "PDF",
        (0..<min(10, doc.pageCount)).compactMap { doc.page(at: $0)?.string }.joined(separator: "\n")
      )
    } else if ["png", "jpg", "jpeg", "heic", "tif", "tiff", "webp", "bmp"].contains(ext) {
      let request = VNRecognizeTextRequest()
      request.recognitionLevel = .accurate
      try VNImageRequestHandler(url: url, options: [:]).perform([request])
      result = make(
        "Image text",
        request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
          ?? "")
    } else {
      let handle = try FileHandle(forReadingFrom: url)
      defer { try? handle.close() }
      let data = try handle.read(upToCount: 512000) ?? Data()
      guard !data.contains(0),
        let string = (0...3).lazy.compactMap({ String(data: data.dropLast($0), encoding: .utf8) })
          .first
      else { throw Problem("Choose a PDF, image, spreadsheet or UTF-8 text.") }
      if ["csv", "tsv"].contains(ext) {
        let rows = parse(string, separator: ext == "csv" ? "," : "\t")
        guard rows.count > 1, let header = rows.first else {
          throw Problem("Add a header and at least one row.")
        }
        let stats = header.indices.compactMap { i -> String? in
          let numbers = rows.dropFirst().compactMap { $0.indices.contains(i) ? number($0[i]) : nil }
          guard let lo = numbers.min(), let hi = numbers.max() else { return nil }
          return "\(header[i]) min \(lo), max \(hi), sum \(numbers.reduce(0,+))"
        }
        result = make("Table", stats.joined(separator: "\n") + "\n" + literal(rows), rows: rows)
      } else {
        result = make("Text", string)
      }
    }
    guard !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
      throw Problem("No readable text. Try a screenshot for scanned pages.")
    }
    return result
  }
  /// Parses "1,234.56", "1.234,56", "₹2,460" or "12,50 €" into a number.
  static func number(_ string: String) -> Double? {
    var s = string.trimmingCharacters(in: CharacterSet(charactersIn: "₹$€£¥ \t\n\r"))
    for prefix in ["INR", "RS", "USD", "EUR", "GBP"] where s.uppercased().hasPrefix(prefix) {
      s = String(s.dropFirst(prefix.count)).trimmingCharacters(
        in: CharacterSet(charactersIn: ".: "))
    }
    let comma = s.lastIndex(of: ",")
    let dot = s.lastIndex(of: ".")
    if let comma, let dot {
      // Whichever separator comes last is the decimal point.
      s =
        comma > dot
        ? s.replacingOccurrences(of: ".", with: "").replacingOccurrences(of: ",", with: ".")
        : s.replacingOccurrences(of: ",", with: "")
    } else if let comma {
      let decimals = s.distance(from: comma, to: s.endIndex) - 1
      let single = s.filter { $0 == "," }.count == 1
      // "12,50" is a European decimal; "1,234" and "12,34,567" are thousands groupings.
      s =
        single && decimals != 3 && decimals > 0
        ? s.replacingOccurrences(of: ",", with: ".") : s.replacingOccurrences(of: ",", with: "")
    }
    guard let value = Double(s), value.isFinite, abs(value) < 1e14 else { return nil }
    return value
  }
  static func parse(_ text: String, separator: Character) -> [[String]] {
    var out: [[String]] = []
    var row: [String] = []
    var field = ""
    var quoted = false
    var cursor = text.makeIterator()
    var current = cursor.next()
    while let c = current {
      current = cursor.next()
      if c == "\"" && (quoted || field.allSatisfy({ $0 == " " || $0 == "\t" })) {
        // Quotes only open a quoted field at its start (after optional blanks);
        // `55" TV` stays literal.
        if !quoted { field = "" }
        if quoted && current == "\"" {
          field.append(c)
          current = cursor.next()
        } else {
          quoted.toggle()
        }
      } else if !quoted && (c == separator || c.isNewline) {
        if row.count < 40 { row.append(String(field.prefix(256))) }
        field = ""
        if c.isNewline {
          if row.contains(where: { !$0.isEmpty }) { out.append(row) }
          row = []
          if out.count == 501 { return out }
        }
      } else {
        field.append(c)
      }
    }
    if !row.isEmpty || !field.isEmpty {
      if row.count < 40 { row.append(String(field.prefix(256))) }
      out.append(row)
    }
    return out
  }
  /// The amount to split: the strongest "total" label wins, and sub-totals such as tax,
  /// item counts or savings are ignored. The amount may sit on the following line (OCR).
  var total: Double? {
    let labels: [(String, Int)] = [
      (#"grand\s+total|amount\s+(?:due|payable)|net\s+payable|total\s+due|balance\s+due"#, 3),
      (#"total\s+amount|total\s+payable|bill\s+total"#, 2),
      (
        #"total(?!\s*(?:tax|gst|vat|items?|qty|quantity|savings?|discount|mrp|tendered|paid|cash|card|change|before))"#,
        1
      ),
    ]
    var best: (rank: Int, value: Double)?
    for (label, rank) in labels {
      guard
        let re = try? NSRegularExpression(
          // The amount sits on the label's line, or alone (with a currency) on the next one.
          pattern: #"(?i)\b(?:"# + label
            + #")\b(?:[^\d\n]{0,24}|[^\d\n]{0,24}\n[ \t]*(?:₹|rs\.?|inr|\$|€|£)?[ \t]*)([0-9][0-9.,]*[0-9]|[0-9])"#
        )
      else { continue }
      for m in re.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
        guard let r = Range(m.range(at: 1), in: text), let value = Self.number(String(text[r])),
          value > 0
        else { continue }
        // Higher-ranked labels win; among equals, the last one (receipts end with the total).
        if best == nil || rank >= best!.rank {
          best = (rank, value)
        }
      }
    }
    return best?.value
  }
  var local: String {
    let file = "FileCard(\(literal(name)),\(literal(kind)))"
    if let header = rows.first {
      var body: [[String]] = []
      var size = 0
      for row in rows.dropFirst() {
        size += literal(row).utf8.count
        if size > 245000 { break }
        body.append(row)
      }
      let numeric = header.indices.filter { i in
        body.contains { $0.indices.contains(i) && Self.number($0[i]) != nil }
      }
      // The first column is usually labels, years or IDs; prefer a real measure.
      let column = numeric.first { $0 != 0 } ?? numeric.first
      if let column {
        return
          "root = Stack([\(file),Spreadsheet(\(literal(header)),\(literal(body)), $column)])\n$column = \(literal(header[column]))"
      }
      return "root = Stack([\(file),Table(\(literal(header)),\(literal(Array(body.prefix(30)))) )])"
    }
    if let total { return "root = Stack([\(file),Split(\(total),$people)])\n$people = 4" }
    return
      "root = Stack([\(file),Text(\(literal(String(text.prefix(3500))))),Button(\"Copy extract\",@CopyText(\(literal(text))))])"
  }
}
