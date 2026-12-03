import XCTest
@testable import Claudoscope

final class HerdrFocuserTests: XCTestCase {

    func testArgumentsFocusThePaneShowingTheTerminal() {
        XCTAssertEqual(HerdrFocuser.arguments(terminal: "t3"), ["do", "pane.focus", #"{"terminal":"t3"}"#])
    }

    func testTerminalIdValidation() {
        XCTAssertTrue(HerdrFocuser.isValidTerminalId("t3"))
        XCTAssertTrue(HerdrFocuser.isValidTerminalId("vps/t7"))
        XCTAssertFalse(HerdrFocuser.isValidTerminalId(""))
        XCTAssertFalse(HerdrFocuser.isValidTerminalId(#"t3","x":"y"#))
        XCTAssertFalse(HerdrFocuser.isValidTerminalId("t3 t4"))
    }
}
