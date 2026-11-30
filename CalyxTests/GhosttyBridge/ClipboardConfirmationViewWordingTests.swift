import XCTest
@testable import Calyx

final class ClipboardConfirmationViewWordingTests: XCTestCase {
    func test_rememberToggleTitle_promisesOnlyToRememberAnAllow() {
        XCTAssertEqual(
            ClipboardConfirmationAlert.rememberToggleTitle,
            "Allow without asking again for the rest of this session")
    }
}
