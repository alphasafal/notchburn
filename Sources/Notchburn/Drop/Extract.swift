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
  static func number(_ string: String) -> Double? {
    let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(
      of: ",", with: ""
    ).trimmingCharacters(in: CharacterSet(charactersIn: "₹$€£ "))
    guard let value = Double(trimmed), abs(value) < 1e14 else { return nil }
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
      if c == "\"" {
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
  var total: Double? {
    let regex = try? NSRegularExpression(
      pattern:
        #"(?im)\b(?:grand\s+total|total(?:\s+amount)?|amount\s+(?:due|payable)|net\s+payable)\b[^\d\n]{0,18}([0-9][0-9,]*(?:\.[0-9]{1,2})?)"#
    )
    guard let found = regex?.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
      let range = Range(found.range(at: 1), in: text)
    else { return nil }
    return Self.number(String(text[range]))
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
      let column = header.indices.first { i in
        body.contains { $0.indices.contains(i) && Self.number($0[i]) != nil }
      }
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
