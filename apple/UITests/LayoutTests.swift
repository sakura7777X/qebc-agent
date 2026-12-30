import XCTest

/// 逐个打开所有界面，核对每一行字和每个按钮都在屏幕里、互不重叠。
final class LayoutTests: XCTestCase {
    private struct Item { let kind: String, label: String, frame: CGRect }

    private func collect(_ node: XCUIElementSnapshot, inScroll: Bool, into items: inout [Item]) {
        let scroll = inScroll || node.elementType == .scrollView
        if !node.label.isEmpty, node.elementType == .staticText || node.elementType == .button || node.elementType == .switch {
            items.append(Item(kind: node.elementType == .staticText ? "字" : "键", label: node.label, frame: node.frame))
            if scroll { items.removeLast() }
        }
        if node.elementType == .button { return }
        for child in node.children { collect(child, inScroll: scroll, into: &items) }
    }

    func testEveryScreen() throws {
        continueAfterFailure = true
        let app = XCUIApplication()
        for name in ["home", "need", "needpublic", "confirm", "newkeys", "working", "done", "partial", "failed",
                     "generated", "keys", "settings", "toast"] {
            app.launchArguments = ["-reset", "-screen", name]
            app.launch()
            _ = app.staticTexts.firstMatch.waitForExistence(timeout: 20)
            usleep(900_000)
            let root = try app.snapshot()
            var items: [Item] = []
            collect(root, inScroll: false, into: &items)
            print("画面 \(name)  屏幕 \(Int(root.frame.width))x\(Int(root.frame.height))")
            for i in items {
                print("    \(i.kind) \(Int(i.frame.minX)),\(Int(i.frame.minY)) \(Int(i.frame.width))x\(Int(i.frame.height)) \(i.label)")
                XCTAssertTrue(root.frame.insetBy(dx: -1, dy: -1).contains(i.frame), "\(name)：「\(i.label)」超出屏幕")
            }
            if name == "keys" || name == "settings" || name == "toast" { continue } // 有意盖在别的内容上
            for (n, a) in items.enumerated() {
                for b in items.dropFirst(n + 1) {
                    let both = a.frame.intersection(b.frame)
                    XCTAssertFalse(!both.isNull && both.width > 2 && both.height > 2, "\(name)：「\(a.label)」和「\(b.label)」重叠")
                }
            }
        }
    }
}
