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

    private func model() -> Model { Model(defaults: defaults, support: root.appendingPathComponent("support")) }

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
