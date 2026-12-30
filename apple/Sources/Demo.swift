import SwiftUI

/// 只在调试版里有用：给测试准备文件，或直接摆出某个界面来截图。正式版里什么都不做。
@MainActor
enum Demo {
    static func prepare() {
        #if DEBUG && os(iOS)
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-reset") else { return }
        let fm = FileManager.default
        for folder in [Files.home, Files.support] {
            for item in (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
                try? fm.removeItem(at: item)
            }
        }
        for key in ["privateKeys", "outputFolder", "output", "rememberKeys"] { UserDefaults.standard.removeObject(forKey: key) }
        try? Data("你好，QENC\n".utf8).write(to: Files.home.appendingPathComponent("合同.txt"))
        #endif
    }

    static func apply(to model: Model) {
        #if DEBUG
        let arguments = ProcessInfo.processInfo.arguments
        guard let i = arguments.firstIndex(of: "-screen"), i + 1 < arguments.count else { return }
        show(arguments[i + 1], model)
        #endif
    }

    #if DEBUG
    private static func show(_ name: String, _ model: Model) {
        let id = { (c: String) in c + String(repeating: "0", count: 56) + c }
        let set = KeySet(fingerprint: "7c1e" + String(repeating: "0", count: 56) + "a94f", ids: [id("2b7d"), id("81c0"), id("e5f3")])
        let folder = Files.home
        func job(_ name: String, _ kind: JobKind) -> Job {
            let url = folder.appendingPathComponent(name)
            return Job(kind: kind, source: url, scope: url, inside: nil, set: set)
        }
        func made(_ name: String) -> Report.Made { .init(url: folder.appendingPathComponent(name), bytes: 734_003_200) }
        let bad = [Report.Failure(name: "照片合集 2025 年夏天在海边.zip.qage", reason: CoreError.decryption.localizedDescription),
                   Report.Failure(name: "账本.xlsx.qage", reason: CoreError.busy.localizedDescription)]
        model.fraction = 0.62
        model.bytes = "455 MB / 734 MB"
        switch name {
        case "need": model.stage = .need(Pending(jobs: [job("备份 2026-12.zip.qage", .decrypt)]), .privateKeys(set, have: [true, false, false]))
        case "needpublic": model.stage = .need(Pending(jobs: [job("合同扫描件.pdf", .encrypt)]), .publicKey)
        case "confirm": model.stage = .confirm(Pending(jobs: Array(repeating: job("a", .encrypt), count: 26), skipped: 3))
        case "newkeys": model.stage = .confirmNewKeys
        case "working": model.stage = .working(title: "正在加密", name: "旅行视频 第三天.mp4", index: 3, total: 5)
        case "done": model.stage = .done(Report(kind: .encrypt, made: [made("合同扫描件.pdf.qage")]))
        case "partial": model.stage = .done(Report(kind: .decrypt, made: [made("a"), made("b")], failed: bad))
        case "failed": model.stage = .done(Report(kind: .decrypt, failed: [bad[0]]))
        case "generated": model.stage = .generated(folder.appendingPathComponent("QENC-keys-1"))
        case "keys": model.page = .keys
        case "settings": model.page = .settings
        case "toast": model.say("记住了 2 把私钥")
        default: break
        }
    }
    #endif
}
