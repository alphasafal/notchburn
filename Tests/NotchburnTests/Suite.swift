import XCTest

@testable import Notchburn

final class NotchburnTests: XCTestCase {
  @MainActor func testLogic() async throws { try await Checks.run() }
  @MainActor func testSnapshots() async throws { try await Checks.render() }
  /// Renders the story video stills into $STORY_DIR; does nothing when the variable is unset.
  @MainActor func testRenderStory() async throws {
    guard let dir = ProcessInfo.processInfo.environment["STORY_DIR"] else { return }
    try await Story.render(to: URL(fileURLWithPath: dir))
  }
  /// Renders README media into $MEDIA_DIR; does nothing when the variable is unset.
  @MainActor func testRenderMedia() async throws {
    guard let dir = ProcessInfo.processInfo.environment["MEDIA_DIR"] else { return }
    try await Media.render(to: URL(fileURLWithPath: dir))
  }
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
