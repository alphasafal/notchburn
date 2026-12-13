import Foundation

/// A compact line diff for previewing an agent's file edit in the island.
public struct LineDiff: Equatable, Sendable {
  public enum Kind: String, Equatable, Sendable { case same, added, removed, gap }
  public struct Line: Equatable, Sendable {
    public var kind: Kind
    public var text: String
    public init(kind: Kind, text: String) {
      self.kind = kind
      self.text = text
    }
  }
  public var lines: [Line]
  public var added: Int
  public var removed: Int
  /// True when the inputs were too large to diff completely.
  public var partial: Bool
  public init(lines: [Line], added: Int, removed: Int, partial: Bool) {
    self.lines = lines
    self.added = added
    self.removed = removed
    self.partial = partial
  }

  /// Diffs two texts line by line (longest common subsequence), keeping `context` unchanged
  /// lines around each change and collapsing the rest into gaps.
  public static func make(old: String, new: String, context: Int = 1, limit: Int = 400) -> LineDiff
  {
    let a = old.isEmpty ? [] : old.components(separatedBy: "\n")
    let b = new.isEmpty ? [] : new.components(separatedBy: "\n")
    let partial = a.count > limit || b.count > limit
    let x = Array(a.prefix(limit))
    let y = Array(b.prefix(limit))
    // LCS table, filled from the end.
    var table = [[Int]](repeating: [Int](repeating: 0, count: y.count + 1), count: x.count + 1)
    if !x.isEmpty && !y.isEmpty {
      for i in stride(from: x.count - 1, through: 0, by: -1) {
        for j in stride(from: y.count - 1, through: 0, by: -1) {
          table[i][j] =
            x[i] == y[j] ? table[i + 1][j + 1] + 1 : max(table[i + 1][j], table[i][j + 1])
        }
      }
    }
    var raw: [Line] = []
    var i = 0
    var j = 0
    while i < x.count || j < y.count {
      if i < x.count, j < y.count, x[i] == y[j] {
        raw.append(Line(kind: .same, text: x[i]))
        i += 1
        j += 1
      } else if i < x.count, j == y.count || table[i + 1][j] >= table[i][j + 1] {
        raw.append(Line(kind: .removed, text: x[i]))
        i += 1
      } else {
        raw.append(Line(kind: .added, text: y[j]))
        j += 1
      }
    }
    // Keep changes plus context; fold long unchanged runs into a single gap marker.
    let changed = raw.indices.filter { raw[$0].kind != .same }
    var keep = Set<Int>()
    for c in changed {
      for k in max(0, c - context)...min(raw.count - 1, c + context) { keep.insert(k) }
    }
    var out: [Line] = []
    var skipped = false
    for (k, line) in raw.enumerated() {
      if keep.contains(k) {
        if skipped && !out.isEmpty { out.append(Line(kind: .gap, text: "")) }
        skipped = false
        out.append(line)
      } else {
        skipped = true
      }
    }
    return LineDiff(
      lines: out, added: raw.filter { $0.kind == .added }.count,
      removed: raw.filter { $0.kind == .removed }.count, partial: partial)
  }
}

extension LineDiff {
  /// Wire form for `nb --ask`: [["+", text], ["-", text], [" ", text], ["~", ""]].
  public var wire: [[String]] {
    lines.map { line in
      [
        line.kind == .added ? "+" : line.kind == .removed ? "-" : line.kind == .gap ? "~" : " ",
        line.text,
      ]
    }
  }
  public init(wire: [[String]], added: Int, removed: Int, partial: Bool) {
    self.init(
      lines: wire.compactMap { pair in
        guard pair.count == 2 else { return nil }
        let kind: Kind =
          pair[0] == "+" ? .added : pair[0] == "-" ? .removed : pair[0] == "~" ? .gap : .same
        return Line(kind: kind, text: pair[1])
      }, added: added, removed: removed, partial: partial)
  }
}
