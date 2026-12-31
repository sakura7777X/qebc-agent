import Foundation

enum KeyKind { case publicKey, privateKey }

/// 记住当前公钥和私钥文件的位置，并为密文找到配套的私钥。从不保存私钥内容。
struct Keys {
    struct Private: Codable, Equatable {
        let id: String
        var bookmark: Data
        var name: String
    }

    private(set) var set: KeySet?
    private(set) var publicURL: URL?
    private(set) var privates: [Private] = []
    /// 这次运行里已经确认能用的私钥位置。
    private var located: [String: URL] = [:]
    private let folder: URL

    init(folder: URL = Files.support) {
        self.folder = folder
        let copy = folder.appendingPathComponent("public.qpub")
        if let url = try? Files.physical(copy), let set = try? Core.publicInfo(url) {
            self.set = set
            publicURL = url
        }
    }

    /// 按开头的内容认密钥文件，不依赖扩展名。
    static func kind(_ url: URL) -> KeyKind? {
        guard !Files.isDirectory(url), Files.size(url) <= 16384 else { return nil }
        let head = (try? FileHandle(forReadingFrom: url)).flatMap { handle -> Data? in
            defer { try? handle.close() }
            return try? handle.read(upToCount: 19)
        } ?? Data()
        if head.starts(with: Data("QENCPUB1".utf8)) { return .publicKey }
        if head.starts(with: Data("AGE-SECRET-KEY-PQ-1".utf8)) { return .privateKey }
        // 扩展名对但内容不对，也当密钥处理，好给出明确的提示。
        switch url.pathExtension.lowercased() {
        case "qpub": return .publicKey
        case "qkey": return .privateKey
        default: return nil
        }
    }

    mutating func setPublic(_ url: URL) throws {
        let (found, data) = try Files.withAccess([url]) {
            try Files.reading(url) { (try Core.publicInfo($0), try Data(contentsOf: $0)) }
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent("public.qpub")
        try data.write(to: copy, options: .atomic)
        let physical = try Files.physical(copy)
        guard try Core.publicInfo(physical) == found else { throw CoreError.invalidKey }
        set = found
        publicURL = physical
    }

    @discardableResult
    mutating func addPrivate(_ url: URL) throws -> String {
        // 文件夹里的单个文件离开文件夹的授权就打不开，书签还原出来的地址才自带授权。
        var place = url
        let id = try Files.withAccess([url]) {
            let id = try Files.reading(url) { try Core.privateID($0) }
            let bookmark = (try? url.bookmarkData()) ?? Data()
            var stale = false
            place = (try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale)) ?? url
            let entry = Private(id: id, bookmark: bookmark, name: url.lastPathComponent)
            if let index = privates.firstIndex(where: { $0.id == id }) {
                privates[index] = entry
            } else {
                privates.append(entry)
            }
            return id
        }
        located[id] = place
        return id
    }

    /// 拖来的私钥只是临时副本，搬进 QENC 文件夹长期保存。同一把已经在了就只删副本。
    static func keep(_ url: URL, in home: URL) throws -> URL {
        let id = try Files.reading(url) { try Core.privateID($0) }
        let folder = home.appendingPathComponent("QENC-keys-拖入", isDirectory: true)
        try Files.makeDirectories(folder)
        let target = folder.appendingPathComponent("\(id).qkey")
        if Files.exists(target) {
            guard check(target, is: id) else { throw CoreError.exists }
            try? FileManager.default.removeItem(at: url)
        } else {
            try FileManager.default.moveItem(at: url, to: target)
            chmod(target.path, 0o600)
        }
        return target
    }

    mutating func forget() {
        set = nil
        publicURL = nil
        privates = []
        located = [:]
        try? FileManager.default.removeItem(at: folder.appendingPathComponent("public.qpub"))
    }

    /// 上次记住的私钥。文件已经不在的先留着，插回 U 盘就又能用了。
    mutating func restore(_ saved: [Private]) {
        privates = saved
        for key in saved {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: key.bookmark, bookmarkDataIsStale: &stale),
               Self.check(url, is: key.id) {
                located[key.id] = url
            }
        }
    }

    private static func check(_ url: URL, is id: String) -> Bool {
        Files.withAccess([url]) {
            guard !Files.isLink(url), let real = try? Files.physical(url) else { return false }
            return (try? Core.privateID(real)) == id
        }
    }

    func have(_ id: String) -> Bool {
        guard let url = located[id] else { return false }
        return Files.withAccess([url]) { FileManager.default.isReadableFile(atPath: url.path) }
    }

    /// 为一组密钥找到能用的私钥。除了记住的，还会看看 near 和其中的密钥文件夹。
    mutating func find(_ ids: [String], near: [URL]) -> [URL] {
        var folders: [URL]?
        return ids.compactMap { id in
            if have(id) { return located[id] }
            let places = folders ?? Self.keyFolders(near)
            folders = places
            for place in places {
                let url = place.appendingPathComponent("\(id).qkey")
                if Files.exists(url), Self.check(url, is: id), (try? addPrivate(url)) != nil { return located[id] }
            }
            return nil
        }
    }

    /// 第一次使用时，如果程序文件夹里正好只有一组密钥，直接用它。
    mutating func discover(near: [URL]) {
        guard set == nil else { return }
        var found: [(URL, KeySet)] = []
        for place in Self.keyFolders(near) {
            let url = place.appendingPathComponent("public.qpub")
            if let real = try? Files.physical(url), let set = try? Core.publicInfo(real),
               !found.contains(where: { $0.1 == set }) {
                found.append((url, set))
            }
        }
        guard found.count == 1, (try? setPublic(found[0].0)) != nil else { return }
        _ = find(found[0].1.ids, near: near)
    }

    /// 给定的文件夹，加上里面由本程序生成的 QENC-keys-* 文件夹。
    private static func keyFolders(_ near: [URL]) -> [URL] {
        near.flatMap { folder -> [URL] in
            let inner = (try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? []
            return [folder] + inner
                .filter { $0.lastPathComponent.hasPrefix("QENC-keys-") && Files.isDirectory($0) }
                .sorted { $0.lastPathComponent < $1.lastPathComponent }
        }
    }

    /// 指纹太长，界面上只显示头尾。
    static func short(_ text: String) -> String {
        text.count < 12 ? text : "\(text.prefix(4))…\(text.suffix(4))"
    }
}
