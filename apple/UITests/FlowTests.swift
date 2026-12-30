import XCTest

/// 在模拟器里真的点一遍：生成密钥 → 加密 → 解密。
final class FlowTests: XCTestCase {
    private let app = XCUIApplication()

    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func wait(_ text: String, _ seconds: TimeInterval = 120) {
        guard !app.staticTexts[text].waitForExistence(timeout: seconds) else { return }
        shot("missing")
        let seen = app.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " | ")
        XCTFail("没看到：\(text)。屏幕上是：\(seen)")
    }

    func testGenerateEncryptDecrypt() {
        app.launchArguments = ["-reset"]
        app.launch()
        wait("先准备一组密钥")
        shot("1-first")
        app.buttons["生成新密钥"].tap()
        wait("新密钥生成好了")
        shot("2-generated")
        app.buttons["开始用"].tap()

        let plain = app.buttons["file-合同.txt"]
        XCTAssertTrue(plain.waitForExistence(timeout: 20))
        shot("3-home")
        plain.tap()
        app.buttons["加密"].tap()
        wait("加密好了")
        shot("4-encrypted")
        app.buttons["继续"].tap()

        let cipher = app.buttons["file-合同.txt.qage"]
        XCTAssertTrue(cipher.waitForExistence(timeout: 20))
        cipher.tap()
        app.buttons["解密"].tap()
        wait("解密好了")
        wait("合同 (2).txt")
        shot("5-decrypted")
        app.buttons["继续"].tap()

        app.buttons["密钥"].tap()
        wait("私钥 3")
        shot("6-keys")
        app.buttons["完成"].tap()
        app.buttons["设置"].tap()
        wait("记住私钥位置")
        shot("7-settings")
        app.buttons["完成"].tap()

        // 重新打开后密钥还在。
        app.terminate()
        app.launchArguments = []
        app.launch()
        wait("选文件就开始")
        XCTAssertTrue(app.buttons["公钥和 3 把私钥都在"].waitForExistence(timeout: 60), "重新打开后不记得密钥了")
        app.buttons["选择文件"].tap()
        sleep(4)
        shot("8-picker")
    }
}
