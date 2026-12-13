import XCTest

@testable import Notchburn

final class NotchburnTests: XCTestCase {
  @MainActor func testLogic() async throws { try await Checks.run() }
  @MainActor func testSnapshots() async throws { try await Checks.render() }
}
