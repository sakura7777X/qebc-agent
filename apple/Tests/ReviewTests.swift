import XCTest
@testable import QENC

/// 1.3.0 审查清单里各项问题的回归测试。
@MainActor
final class ReviewTests: Fixtures {
    private var defaults: UserDefaults!
    private var opened = 0

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "qenc-tests")
        defaults.removePersistentDomain(forName: "qenc-tests")
    }

    override func tearDown() async throws {
        Files.begin = { $0.startAccessingSecurityScopedResource() }
        Files.end = { $0.stopAccessingSecurityScopedResource() }
    }

    private func model() -> Model { {
        try? FileManager.default.createDirectory(at: root.appendingPathComponent("home"), withIntermediateDirectories: true)
        return Model(defaults: defaults, support: root.appendingPathComponent("support"), home: root.appendingPathComponent("home"))
    }

    private func settle(_ model: Model) {
        let limit = Date().addingTimeInterval(60)
        while model.busy, Date() < limit { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertFalse(model.busy)
    }

    private func mode(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    /// 模拟 iPhone 上用户选的外部文件夹：只有对它本身开始授权之后，系统才让读写。
    private func external(_ name: String) throws -> URL {
        let gate = root.appendingPathComponent("外部-\(name)", isDirectory: true)
        let picked = gate.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        chmod(gate.path, 0)
        addTeardownBlock { chmod(gate.path, 0o700) }
        Files.begin = { [unowned self] url in
            guard url.path == picked.path else { return false }
            opened += 1
            chmod(gate.path, 0o700)
            return true
        }
        Files.end = { [unowned self] _ in
            opened -= 1
            if opened == 0 { chmod(gate.path, 0) }
        }
        return picked
    }

    func testNewKeysInChosenExternalFolder() throws {
        let folder = try external("我的云盘")
        let model = model()
        model.output = .folder(folder)
        model.makeKeys()
        settle(model)
        guard case .generated(let made) = model.stage else { return XCTFail("\(model.stage)") }
        XCTAssertNotNil(model.keys.set)
        XCTAssertEqual(model.haveCount, 3)
        XCTAssertEqual((try? names(made))?.count, 4, "导出备份时读不到文件")
    }

    func testKeyFolderPickedFromOutside() throws {
        let folder = try external("密钥")
        try Files.withAccess([folder]) {
            for name in ["A.txt", "B.txt", "public.qpub"] {
                try FileManager.default.copyItem(at: fixture(name), to: folder.appendingPathComponent(name))
            }
        }
        let model = model()
        model.take([folder])
        XCTAssertNotNil(model.keys.set, model.toast ?? "")
        XCTAssertEqual(model.keys.privates.count, 2, model.toast ?? "")
    }

    func testMixedBatchSaysSo() throws {
        func ask(_ encrypt: Int, _ decrypt: Int, _ skipped: Int) -> String {
            let job = { (kind: JobKind) in Job(kind: kind, source: self.root, scope: self.root, inside: nil, set: nil) }
            let q = Pending(jobs: Array(repeating: job(.encrypt), count: encrypt) + Array(repeating: job(.decrypt), count: decrypt),
                            skipped: skipped).question
            return "\(q.title)|\(q.note)|\(q.go)"
        }
        XCTAssertEqual(ask(3, 0, 0), "加密这 3 个文件？|原文件不会改动|开始加密")
        XCTAssertEqual(ask(3, 0, 1), "加密这 3 个文件？|另有 1 个已经是 .qage，会跳过|开始加密")
        XCTAssertEqual(ask(0, 2, 0), "解密这 2 个文件？|原文件不会改动|开始解密")
        XCTAssertEqual(ask(3, 2, 1), "处理这 5 个文件？|3 个加密，2 个解密；另有 1 个已经是 .qage，会跳过|开始")
    }

    /// 放进临时副本文件夹，像从别的 App 拖来的那样。
    private func copy(_ name: String, _ fixtureName: String) throws -> (folder: URL, file: URL) {
        let folder = try Files.copiesFolder()
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("0/\(name)")
        try Files.makeDirectories(file.deletingLastPathComponent())
        try FileManager.default.copyItem(at: fixture(fixtureName), to: file)
        return (folder, file)
    }

    func testDroppedCopyIsDeletedAfterUse() throws {
        let model = model()
        model.output = .folder(root.appendingPathComponent("out"))
        // 还没有公钥：停下来要，这时副本必须留着。
        let plain = try copy("合同.txt", "plaintext.bin")
        model.take([plain.file], copy: plain.folder)
        guard case .need = model.stage else { return XCTFail("\(model.stage)") }
        XCTAssertTrue(Files.exists(plain.file))
        // 公钥也是拖来的副本，补上后自动接着做，做完两份都删。
        let pub = try copy("public.qpub", "public.qpub")
        model.take([pub.file], copy: pub.folder)
        settle(model)
        guard case .done(let report) = model.stage else { return XCTFail("\(model.stage)") }
        XCTAssertEqual(report.made.count, 1, "\(report)")
        XCTAssertFalse(Files.exists(plain.folder))
        XCTAssertFalse(Files.exists(pub.folder))
        XCTAssertNotNil(model.keys.publicURL)

        let dropped = try copy("合同.txt", "reference.qage")
        model.take([dropped.file], copy: dropped.folder)
        guard case .need = model.stage else { return XCTFail("\(model.stage)") }
        model.back()
        XCTAssertFalse(Files.exists(dropped.folder), "取消后也要删")
    }

    func testDroppedPrivateKeyIsKeptOnceAndOriginalsStay() throws {
        let model = model(), id = try Core.privateID(fixture("A.txt"))
        for _ in 0..<2 {
            let key = try copy("A.qkey", "A.txt")
            model.take([key.file], copy: key.folder)
            XCTAssertFalse(Files.exists(key.folder))
            XCTAssertTrue(model.keys.have(id), model.toast ?? "")
        }
        let kept = root.appendingPathComponent("home/QENC-keys-拖入")
        XCTAssertEqual(try names(kept), ["\(id).qkey"])
        XCTAssertEqual(try mode(kept), 0o700)
        XCTAssertEqual(try mode(kept.appendingPathComponent("\(id).qkey")), 0o600)

        // 直接授权的原文件和副本一起拖来：原文件原地不动。
        let original = try write("我的/B.qkey", Data(contentsOf: fixture("B.txt")))
        let other = try copy("C.qkey", "C.txt")
        model.take([original, other.file], copy: other.folder)
        XCTAssertTrue(Files.exists(original))
        XCTAssertEqual(model.keys.privates.count, 3)
        XCTAssertEqual(try names(kept).count, 2)
    }

    /// 从 1.3.0 升上来：清掉残留的明文副本，但私钥先搬走。
    func testSweepRemovesLeftoversButSavesPrivateKeys() throws {
        let temp = root.appendingPathComponent("tmp", isDirectory: true), home = root.appendingPathComponent("home", isDirectory: true)
        let a = UUID().uuidString, b = UUID().uuidString
        _ = try write("tmp/\(a)/合同.txt", Data("明文".utf8))
        _ = try write("tmp/\(b)/私钥.qkey", Data(contentsOf: fixture("A.txt")))
        _ = try write("tmp/qenc-work-0/x", Data("明文".utf8))
        _ = try write("tmp/别的/x", Data("别人的".utf8))
        let rescued = Files.sweep(temp, home: home)
        XCTAssertEqual(try names(temp), ["别的"])
        XCTAssertEqual(rescued.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(rescued.first)), try Data(contentsOf: fixture("A.txt")))
        let model = Model(defaults: defaults, support: root.appendingPathComponent("support"), home: home, rescued: rescued)
        XCTAssertTrue(model.keys.have(try Core.privateID(fixture("A.txt"))))
    }

    func testCancelledKeyGenerationGoesHome() throws {
        let model = model()
        model.output = .folder(root)
        model.makeKeys()
        model.cancel()
        settle(model)
        guard case .home = model.stage else { return XCTFail("\(model.stage)") }
        XCTAssertFalse(try names(root).contains { $0.hasPrefix("QENC-keys-") })
    }

    private func plan(_ jobs: [Job], _ out: URL) throws -> Plan {
        let set = try Core.publicInfo(fixture("public.qpub"))
        return Plan(jobs: jobs, place: .folder(out), fallback: root, publicKey: try fixture("public.qpub"),
                    privateKeys: [set.fingerprint: [try fixture("A.txt"), try fixture("C.txt")]])
    }

    func testFoldersWithTheSameNameStayApart() throws {
        let a = try write("2025/照片/1.txt", Data("a".utf8)), b = try write("2026/照片/1.txt", Data("b".utf8))
        let out = root.appendingPathComponent("out")
        let jobs = Sorted([a, b].map { $0.deletingLastPathComponent() }).jobs
        let report = Engine.run(try plan(jobs, out), task: Core.Task()) { _, _ in }
        XCTAssertEqual(report.made.count, 2, "\(report)")
        XCTAssertEqual(try names(out), ["照片", "照片 (2)"])
    }

    func testNewOutputFoldersArePrivate() throws {
        let file = try write("资料/内/1.txt", Data("a".utf8))
        let out = root.appendingPathComponent("out")
        let jobs = Sorted([file.deletingLastPathComponent().deletingLastPathComponent()]).jobs
        _ = Engine.run(try plan(jobs, out), task: Core.Task()) { _, _ in }
        for path in ["", "资料", "资料/内"] { XCTAssertEqual(try mode(out.appendingPathComponent(path)), 0o700, path) }
    }

    func testFolderNameWithNewline() throws {
        let odd = root.appendingPathComponent("上\n下", isDirectory: true)
        try FileManager.default.createDirectory(at: odd, withIntermediateDirectories: true)
        XCTAssertEqual(try names(Engine.generate(in: odd, task: Core.Task())).count, 4)
        XCTAssertTrue(Files.isDirectory(try Core.workspace(in: odd)))
    }

    func testNewKeysThroughLinkedFolder() throws {
        let real = root.appendingPathComponent("real", isDirectory: true), alias = root.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        XCTAssertEqual(try names(Engine.generate(in: alias, task: Core.Task())).count, 4)
    }

    /// 文件夹可以是链接，但文件本身是链接的一律不收。
    func testLinkedFilesAreRefused() throws {
        let fm = FileManager.default
        let near = root.appendingPathComponent("near", isDirectory: true)
        try fm.createDirectory(at: near, withIntermediateDirectories: true)
        let id = try Core.privateID(fixture("A.txt"))
        let key = near.appendingPathComponent("\(id).qkey"), pub = near.appendingPathComponent("public.qpub")
        try fm.createSymbolicLink(at: key, withDestinationURL: fixture("A.txt"))
        try fm.createSymbolicLink(at: pub, withDestinationURL: fixture("public.qpub"))
        var keys = Keys(folder: root.appendingPathComponent("store"))
        XCTAssertThrowsError(try keys.addPrivate(key)) { XCTAssertEqual($0 as? CoreError, .unsafePath) }
        XCTAssertThrowsError(try keys.setPublic(pub)) { XCTAssertEqual($0 as? CoreError, .unsafePath) }
        keys.discover(near: [near])
        XCTAssertNil(keys.set)
        XCTAssertTrue(keys.find([id], near: [near]).isEmpty)

        let source = near.appendingPathComponent("x.txt")
        try fm.createSymbolicLink(at: source, withDestinationURL: write("真.txt", Data("a".utf8)))
        let out = root.appendingPathComponent("out")
        let report = Engine.run(try plan(Sorted([source]).jobs, out), task: Core.Task()) { _, _ in }
        XCTAssertEqual(report.failed.map(\.reason), [CoreError.unsafePath.localizedDescription])
        XCTAssertEqual((try? names(out)) ?? [], [])
    }

    #if os(macOS)
    func testExFATDriveIsRecognised() throws {
        func hdiutil(_ arguments: String...) throws {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = arguments
            p.standardOutput = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0, arguments.joined(separator: " "))
        }
        let image = root.appendingPathComponent("disk.dmg").path, mount = root.appendingPathComponent("U盘", isDirectory: true)
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        try hdiutil("create", "-size", "20m", "-fs", "ExFAT", "-volname", "Q", "-layout", "NONE", image)
        try hdiutil("attach", image, "-nobrowse", "-mountpoint", mount.path)
        defer { try? hdiutil("detach", mount.path, "-force") }
        XCTAssertFalse(Engine.canStore(mount))
        XCTAssertTrue(Engine.canStore(root))
        let source = try write("a.txt", Data("a".utf8))
        let report = Engine.run(try plan(Sorted([source]).jobs, mount), task: Core.Task()) { _, _ in }
        print("exFAT：\(report.failed.map(\.reason)) 留下 \(try names(mount))")
        XCTAssertEqual(report.made.count, 0)
        XCTAssertFalse(try names(mount).contains { $0.hasPrefix("a.txt") })
    }
    #endif
}
