import XCTest
@testable import QENC

/// 测试用的密钥是公开的，不能用来保护真实文件。
class Fixtures: XCTestCase {
    var root: URL!

    override func setUpWithError() throws {
        root = try Core.workspace(in: Files.physical(FileManager.default.temporaryDirectory))
    }

    override func tearDownWithError() throws {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    func fixture(_ name: String) throws -> URL {
        let parts = name.split(separator: ".").map(String.init)
        return try Files.physical(XCTUnwrap(Bundle(for: Fixtures.self).url(forResource: parts[0], withExtension: parts[1])))
    }

    func write(_ name: String, _ data: Data) throws -> URL {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        return url
    }

    func names(_ folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    }
}

final class CoreTests: Fixtures {
    /// 1.0 时代在 Linux 上做的密文，三种私钥组合都要能解开。
    func testPublishedLinuxFixtureWithEveryPair() throws {
        let cipher = try fixture("reference.qage"), expected = try Data(contentsOf: fixture("plaintext.bin"))
        for (index, pair) in [("A", "B"), ("A", "C"), ("B", "C")].enumerated() {
            let output = root.appendingPathComponent("fixture-\(index)")
            try Core.Task().decrypt(cipher, to: output, keys: [fixture(pair.0 + ".txt"), fixture(pair.1 + ".txt")])
            XCTAssertEqual(try Data(contentsOf: output), expected)
        }
        let set = try Core.publicInfo(fixture("public.qpub"))
        let fingerprint = try String(contentsOf: fixture("fingerprint.txt"), encoding: .utf8)
        XCTAssertEqual(set.fingerprint, fingerprint.trimmingCharacters(in: .newlines))
        XCTAssertEqual(try Core.cipherInfo(cipher), set)
        XCTAssertTrue(set.ids.contains(try Core.privateID(fixture("A.txt"))))
    }

    func testGeneratedKeysRoundTripAndFailures() throws {
        let folder = try Core.Task().generate(in: root)
        let keys = try names(folder).filter { $0.hasSuffix(".qkey") }.map(folder.appendingPathComponent)
        XCTAssertEqual(keys.count, 3)
        let publicKey = folder.appendingPathComponent("public.qpub")
        let foreign = try Core.Task().generate(in: root)
        let stranger = foreign.appendingPathComponent(try XCTUnwrap(names(foreign).first { $0.hasSuffix(".qkey") }))
        let task = Core.Task()
        for size in [0, 1, 65_536, 65_537] {
            let plain = Data(repeating: 0xa5, count: size)
            let input = try write("input-\(size)", plain)
            let cipher = root.appendingPathComponent("cipher-\(size).qage")
            try task.encrypt(input, to: cipher, publicKey: publicKey)
            for (index, pick) in [[0, 1], [0, 2], [1, 2], [0, 1, 2]].enumerated() {
                let output = root.appendingPathComponent("out-\(size)-\(index)")
                try task.decrypt(cipher, to: output, keys: pick.map { keys[$0] })
                XCTAssertEqual(try Data(contentsOf: output), plain)
            }
            for (index, bad) in [[keys[0], keys[0]], [keys[0], stranger]].enumerated() {
                let output = root.appendingPathComponent("bad-\(size)-\(index)")
                XCTAssertThrowsError(try task.decrypt(cipher, to: output, keys: bad)) { XCTAssertEqual($0 as? CoreError, .decryption) }
                XCTAssertFalse(Files.exists(output))
            }
            XCTAssertThrowsError(try task.publish(input, to: input)) { XCTAssertEqual($0 as? CoreError, .exists) }
            var damaged = try Data(contentsOf: cipher)
            damaged[damaged.count - 1] ^= 0x40
            for (index, data) in [damaged, Data(damaged.dropLast())].enumerated() {
                let output = root.appendingPathComponent("damaged-out-\(size)-\(index)")
                let source = try write("damaged-\(size)-\(index).qage", data)
                XCTAssertThrowsError(try task.decrypt(source, to: output, keys: [keys[0], keys[1]]))
                XCTAssertFalse(Files.exists(output))
            }
        }
        task.cancel()
        XCTAssertThrowsError(try task.generate(in: root)) { XCTAssertEqual($0 as? CoreError, .canceled) }
    }

    func testLargeStreaming() throws {
        let folder = try Core.Task().generate(in: root)
        let keys = try names(folder).filter { $0.hasSuffix(".qkey") }.map(folder.appendingPathComponent)
        let source = root.appendingPathComponent("large")
        XCTAssertTrue(FileManager.default.createFile(atPath: source.path, contents: nil))
        let writer = try FileHandle(forWritingTo: source)
        let block = Data(repeating: 0x5a, count: 1_048_576)
        for _ in 0..<100 { try writer.write(contentsOf: block) }
        try writer.close()
        let cipher = root.appendingPathComponent("large.qage"), output = root.appendingPathComponent("restored")
        try Core.Task().encrypt(source, to: cipher, publicKey: folder.appendingPathComponent("public.qpub"))
        try Core.Task().decrypt(cipher, to: output, keys: [keys[1], keys[2]])
        XCTAssertTrue(FileManager.default.contentsEqual(atPath: source.path, andPath: output.path))
    }
}

final class EngineTests: Fixtures {
    private func plan(_ jobs: [Job], _ place: Place) throws -> Plan {
        let set = try Core.publicInfo(fixture("public.qpub"))
        return Plan(jobs: jobs, place: place, fallback: root.appendingPathComponent("fallback"),
                    publicKey: try fixture("public.qpub"),
                    privateKeys: [set.fingerprint: [try fixture("A.txt"), try fixture("C.txt")]])
    }

    private func run(_ urls: [URL], _ place: Place) throws -> Report {
        Engine.run(try plan(Sorted(urls).jobs, place), task: Core.Task()) { _, _ in }
    }

    func testNamesNeverCollide() {
        XCTAssertEqual(Engine.numbered("a.jpg.qage", 1), "a.jpg.qage")
        XCTAssertEqual(Engine.numbered("a.jpg.qage", 2), "a (2).jpg.qage")
        XCTAssertEqual(Engine.numbered("说明", 3), "说明 (3)")
        XCTAssertEqual(Engine.numbered(".env", 2), ".env (2)")
        XCTAssertEqual(Engine.outputName("a.zip.qage", .decrypt), "a.zip")
        XCTAssertEqual(Engine.outputName("a.zip", .decrypt), "a.zip.decrypted")
    }

    func testRoundTripBesideSourceNeverOverwrites() throws {
        let source = try write("报告 v1.txt", Data("hello".utf8))
        XCTAssertEqual(try run([source], .folder(root)).made.first?.url.lastPathComponent, "报告 v1.txt.qage")
        XCTAssertEqual(try run([source], .folder(root)).made.first?.url.lastPathComponent, "报告 v1 (2).txt.qage")
        let back = try run([root.appendingPathComponent("报告 v1.txt.qage")], .folder(root))
        let made = try XCTUnwrap(back.made.first?.url, "\(back)")
        XCTAssertEqual(made.lastPathComponent, "报告 v1 (2).txt")
        XCTAssertEqual(try Data(contentsOf: made), Data("hello".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("hello".utf8))
        #if os(macOS)
        let deep = try write("深/一层.txt", Data("x".utf8))
        XCTAssertEqual(try run([deep], .beside).made.first?.url.path, deep.path + ".qage")
        #endif
    }

    func testFolderKeepsItsStructure() throws {
        let first = try write("资料/1.txt", Data("1".utf8))
        _ = try write("资料/内/层/2.txt", Data("2".utf8))
        _ = try write("资料/旧.qage", Data(contentsOf: fixture("reference.qage")))
        let sorted = Sorted([first.deletingLastPathComponent()])
        XCTAssertTrue(sorted.fromFolder)
        XCTAssertEqual(sorted.jobs.count, 2)
        XCTAssertEqual(sorted.skipped, 1)
        let out = root.appendingPathComponent("out")
        let report = Engine.run(try plan(sorted.jobs, .folder(out)), task: Core.Task()) { _, _ in }
        XCTAssertTrue(report.failed.isEmpty, "\(report)")
        XCTAssertTrue(Files.exists(out.appendingPathComponent("资料/内/层/2.txt.qage")))
        let back = root.appendingPathComponent("back")
        _ = try run([out.appendingPathComponent("资料")], .folder(back))
        XCTAssertEqual(try Data(contentsOf: back.appendingPathComponent("资料/内/层/2.txt")), Data("2".utf8))
    }

    func testDamagedFilesLeaveNothingAndOthersContinue() throws {
        var bytes = try Data(contentsOf: fixture("reference.qage"))
        let good = try write("好.qage", bytes)
        bytes[bytes.count - 1] ^= 1
        let bad = try write("坏.qage", bytes), fake = try write("假.qage", Data("no".utf8))
        let out = root.appendingPathComponent("out")
        let report = try run([bad, fake, good], .folder(out))
        XCTAssertEqual(report.failed.map(\.name), ["坏.qage", "假.qage"])
        XCTAssertEqual(try names(out), ["好"])
    }

    func testThroughSymlinkedParent() throws {
        let real = root.appendingPathComponent("real", isDirectory: true)
        try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
        let alias = root.appendingPathComponent("alias", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: real)
        let source = alias.appendingPathComponent("x.bin")
        try Data([1, 2, 3]).write(to: source)
        let report = try run([source], .folder(alias))
        XCTAssertEqual(report.made.count, 1, "\(report)")
        XCTAssertEqual(try names(real), ["x.bin", "x.bin.qage"])
    }

    func testKeysAreRecognisedRememberedAndFound() throws {
        let folder = try Engine.generate(in: root, task: Core.Task())
        let sorted = Sorted([folder])
        XCTAssertEqual([sorted.publicKeys.count, sorted.privateKeys.count, sorted.jobs.count], [1, 3, 0])
        XCTAssertEqual(Keys.kind(try fixture("A.txt")), .privateKey)

        let store = root.appendingPathComponent("store")
        var keys = Keys(folder: store)
        XCTAssertNil(keys.set)
        keys.discover(near: [root])
        let set = try XCTUnwrap(keys.set)
        XCTAssertTrue(set.ids.allSatisfy(keys.have))

        var again = Keys(folder: store)
        again.restore(keys.privates)
        XCTAssertEqual(again.set, set)
        XCTAssertEqual(again.find(set.ids, near: []).count, 3)
        try FileManager.default.removeItem(at: folder.appendingPathComponent("\(set.ids[0]).qkey"))
        XCTAssertFalse(again.have(set.ids[0]))
        XCTAssertThrowsError(try again.addPrivate(write("x.qkey", Data("nope".utf8))))
    }

    func testSharedFolderOfResults() {
        func folder(_ paths: [String]) -> String? {
            Report(made: paths.map { .init(url: URL(fileURLWithPath: $0), bytes: 1) }).folder?.path
        }
        XCTAssertEqual(folder(["/a/相册/1", "/a/相册/海边/2"]), "/a/相册")
        XCTAssertEqual(folder(["/a/b/1"]), "/a/b")
        XCTAssertNil(folder(["/a/1", "/b/2"]))
        XCTAssertNil(folder([]))
    }

    func testPastedPaths() throws {
        let file = try write("资料 1.txt", Data("x".utf8))
        XCTAssertEqual(PathText.parse("\"\(file.path)\"\n/no/such\nhello").map(\.path), [file.path])
        XCTAssertEqual(PathText.parse(file.path.replacingOccurrences(of: " ", with: "\\ ")).map(\.path), [file.path])
        XCTAssertEqual(PathText.parse(file.absoluteString).map(\.lastPathComponent), ["资料 1.txt"])
    }
}
