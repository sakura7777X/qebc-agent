#if os(macOS)
import SwiftUI
import XCTest
@testable import QENC

/// Mac 窗口大小固定，逐个界面量一量，内容不能比窗口高。
@MainActor
final class LayoutTests: XCTestCase {
    private func height(_ view: some View, width: CGFloat) -> CGFloat {
        NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)).fittingSize.height
    }

    func testEveryScreenFitsTheWindow() {
        for name in ["home", "need", "needpublic", "confirm", "newkeys", "working", "done", "failed", "generated"] {
            let model = Model()
            Demo.show(name, model)
            let card = StageCard(model: model, targeted: false, choose: {}, paste: {})
            let used = height(card, width: 420)
            print("画面 \(name) 高 \(used) / 258")
            XCTAssertGreaterThan(used, 80, name)
            XCTAssertLessThanOrEqual(used, 258, name)
        }
        let keys = height(KeysView(model: Model(), choose: {}), width: 416)
        print("画面 keys 高 \(keys) / 294")
        XCTAssertLessThanOrEqual(keys, 294)
    }
}
#endif
