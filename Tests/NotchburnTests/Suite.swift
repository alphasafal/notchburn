import XCTest

@testable import Notchburn

final class NotchburnTests: XCTestCase {
  @MainActor func testLogic() async throws { try await Checks.run() }
  @MainActor func testSnapshots() async throws { try await Checks.render() }
  /// Prints the rating for each command in $RISK_PROBE (one per line). Used to check
  /// red-team findings against the real engine; does nothing when the variable is unset.
  func testRiskProbe() throws {
    guard let path = ProcessInfo.processInfo.environment["RISK_PROBE"] else { return }
    for line in try String(contentsOfFile: path, encoding: .utf8).split(separator: "\n") {
      let risk = Risk.shell(String(line))
      print("PROBE\t\(risk.level)\t\(line)\t\(risk.reason)")
    }
  }
}
