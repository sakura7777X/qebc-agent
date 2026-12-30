import Foundation

enum JobKind { case encrypt, decrypt }

struct Job: Equatable {
    let kind: JobKind
    let source: URL
    /// 需要一直保持授权的位置：文件本身，或它所在的那个被选中的文件夹。
    let scope: URL
    /// 来自文件夹时：文件夹名和里面的层次。
    var inside: (folder: String, path: String)?
    /// 密文写明的密钥组；开头读不出来时没有。
    let set: KeySet?

    var name: String { source.lastPathComponent }

    static func == (a: Job, b: Job) -> Bool { a.source == b.source && a.kind == b.kind }
}

/// 把选中的东西分成密钥和要处理的文件。
struct Sorted {
    var publicKeys: [URL] = []
    var privateKeys: [URL] = []
    var jobs: [Job] = []
    /// 来自文件夹，开始前先确认一下数量。
    var fromFolder = false
    /// 文件夹里方向相反、这次不处理的文件数。
    var skipped = 0
    var notice: String?

    init(_ urls: [URL]) {
        var seen = Set<String>()
        for url in urls where url.isFileURL && seen.insert(url.standardizedFileURL.path).inserted {
            Files.withAccess([url]) { add(url) }
        }
    }

    private static func job(_ url: URL, scope: URL, inside: (String, String)? = nil) -> Job {
        let set = (try? Files.physical(url)).flatMap { try? Core.cipherInfo($0) }
        let isCipher = set != nil || url.pathExtension.lowercased() == "qage"
        return Job(kind: isCipher ? .decrypt : .encrypt, source: url, scope: scope,
                   inside: inside.map { (folder: $0.0, path: $0.1) }, set: set)
    }

    private mutating func add(_ url: URL) {
        guard Files.exists(url) else { notice = "找不到这个文件"; return }
        guard Files.isDirectory(url) else {
            switch Keys.kind(url) {
            case .publicKey: publicKeys.append(url)
            case .privateKey: privateKeys.append(url)
            case nil: jobs.append(Self.job(url, scope: url))
            }
            return
        }
        let files = Self.files(in: url)
        let kinds = files.map(Keys.kind)
        if !files.isEmpty, kinds.allSatisfy({ $0 != nil }) {
            // 整个文件夹都是密钥，比如程序自己生成的那种。
            for (file, kind) in zip(files, kinds) {
                if kind == .publicKey { publicKeys.append(file) } else { privateKeys.append(file) }
            }
            return
        }
        let root = url.standardizedFileURL.pathComponents.count
        let all = files.map { file in
            let parts = file.standardizedFileURL.pathComponents.dropFirst(root).dropLast()
            return Self.job(file, scope: url, inside: (url.lastPathComponent, parts.joined(separator: "/")))
        }
        guard !all.isEmpty else { notice = "文件夹是空的"; return }
        // 全是密文才解密；否则加密其余的，已经是密文的跳过。
        let decrypt = all.allSatisfy { $0.kind == .decrypt }
        let keep = all.filter { decrypt || $0.kind == .encrypt }
        skipped += all.count - keep.count
        fromFolder = true
        jobs += keep
    }

    private static func files(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }
        return walker.compactMap { $0 as? URL }.filter {
            let values = try? $0.resourceValues(forKeys: Set(keys))
            return values?.isRegularFile == true && values?.isSymbolicLink != true && $0.lastPathComponent != ".DS_Store"
        }.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}

struct Report {
    struct Made: Equatable { let url: URL; let bytes: Int64 }
    struct Failure: Equatable { let name: String; let reason: String }

    /// 加密和解密混在一起时没有。
    var kind: JobKind?
    var made: [Made] = []
    var failed: [Failure] = []
    var canceled = false
    var movedToFallback = false

    /// 所有成品共同所在的文件夹；分散在不同地方时没有。
    var folder: URL? {
        let folders = made.map { $0.url.deletingLastPathComponent().standardizedFileURL.pathComponents }
        guard var common = folders.first else { return nil }
        for next in folders.dropFirst() {
            common = Array(zip(common, next).prefix { $0 == $1 }.map(\.0))
        }
        guard common.count > 1 else { return nil }
        return URL(fileURLWithPath: NSString.path(withComponents: common), isDirectory: true)
    }
}

/// 成品放哪里。
enum Place {
    case beside
    case folder(URL)
}

struct Plan {
    let jobs: [Job]
    let place: Place
    /// 源文件旁边不能存放时改存这里。
    let fallback: URL
    let publicKey: URL?
    /// 密钥组指纹 → 两把私钥。
    let privateKeys: [String: [URL]]
}

enum Engine {
    /// 成品的文件名：加密加上 .qage，解密去掉它。
    static func outputName(_ name: String, _ kind: JobKind) -> String {
        if kind == .encrypt { return name + ".qage" }
        if name.lowercased().hasSuffix(".qage"), name.count > 5 { return String(name.dropLast(5)) }
        return name + ".decrypted"
    }

    /// 第 n 个备选名：「照片.jpg.qage」→「照片 (2).jpg.qage」。从不覆盖已有文件。
    static func numbered(_ name: String, _ n: Int) -> String {
        guard n > 1 else { return name }
        let tail = name.hasSuffix(".qage") ? ".qage" : ""
        let body = String(name.dropLast(tail.count))
        guard let dot = body.lastIndex(of: "."), dot != body.startIndex else { return "\(body) (\(n))\(tail)" }
        return "\(body[..<dot]) (\(n))\(body[dot...])\(tail)"
    }

    static func generate(in folder: URL, task: Core.Task) throws -> URL {
        try Files.withAccess([folder]) {
            #if os(macOS)
            try Core.makeDirectories(folder)
            #endif
            return try Files.writing(into: folder) { try task.generate(in: $0) }
        }
    }

    static func run(_ plan: Plan, task: Core.Task, started: (Int, Job) -> Void) -> Report {
        var report = Report(kind: plan.jobs.first?.kind)
        if plan.jobs.contains(where: { $0.kind != report.kind }) { report.kind = nil }
        var folders: [String: URL] = [:]
        #if os(iOS)
        // 成品先在 App 私有目录里完整做好，再一次性放到目标位置。锁屏时这里的内容也受系统保护。
        let stage: URL
        do {
            let temp = try Files.physical(FileManager.default.temporaryDirectory)
            stage = try Core.workspace(in: temp)
            try FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: stage.path)
        } catch {
            report.failed = plan.jobs.map { .init(name: $0.name, reason: Files.message(error)) }
            return report
        }
        defer { try? FileManager.default.removeItem(at: stage) }
        #else
        let stage: URL? = nil
        #endif
        for (index, job) in plan.jobs.enumerated() {
            started(index, job)
            do {
                let size = Files.withAccess([job.scope]) { Files.size(job.source) }
                let url = try runOne(plan, job, task, stage: stage, folders: &folders, report: &report)
                report.made.append(.init(url: url, bytes: size))
            } catch CoreError.canceled {
                report.canceled = true
                return report
            } catch {
                report.failed.append(.init(name: job.name, reason: Files.message(error)))
            }
        }
        return report
    }

    private static func runOne(_ plan: Plan, _ job: Job, _ task: Core.Task, stage: URL?,
                               folders: inout [String: URL], report: inout Report) throws -> URL {
        let keys: [URL]
        if job.kind == .encrypt {
            guard let key = plan.publicKey else { throw CoreError.invalidKey }
            keys = [key]
        } else {
            guard let set = job.set else { throw CoreError.decryption }
            guard let pair = plan.privateKeys[set.fingerprint], pair.count >= 2 else { throw CoreError.invalidKey }
            keys = Array(pair.prefix(2))
        }
        var base: URL
        var scopes = [job.scope] + keys
        var nested = job.inside != nil
        switch plan.place {
        case .folder(let url):
            base = url
            scopes.append(url)
        case .beside:
            base = job.source.deletingLastPathComponent()
            if canStore(base) { nested = false } else {
                base = plan.fallback
                report.movedToFallback = true
            }
        }
        return try Files.withAccess(scopes) {
            // 集中存放时保留文件夹原来的层次。
            if nested, let inside = job.inside {
                let top = folders[inside.folder] ?? {
                    var n = 1
                    let name = { n < 2 ? inside.folder : "\(inside.folder) (\(n))" }
                    while Files.exists(base.appendingPathComponent(name())) { n += 1 }
                    return base.appendingPathComponent(name(), isDirectory: true)
                }()
                folders[inside.folder] = top
                base = inside.path.isEmpty ? top : top.appendingPathComponent(inside.path, isDirectory: true)
            }
            try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
            let bytes = Files.size(job.source)
            let make = { (target: URL) throws -> Void in
                try Files.reading(job.source) { source in
                    let real = try keys.map(Files.physical)
                    if job.kind == .encrypt {
                        try task.encrypt(source, to: target, publicKey: real[0])
                    } else {
                        try task.decrypt(source, to: target, keys: real)
                    }
                }
            }
            guard let stage else {
                try Files.checkSpace(base, needs: bytes)
                return try Files.writing(into: base) { try place(job, in: $0, shown: base, make) }
            }
            try Files.checkSpace(stage, needs: bytes)
            let draft = stage.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: draft) }
            try make(draft)
            try Files.checkSpace(base, needs: bytes)
            return try Files.writing(into: base) { try place(job, in: $0, shown: base) { try task.publish(draft, to: $0) } }
        }
    }

    /// 找一个没被占用的名字放进去。
    private static func place(_ job: Job, in folder: URL, shown: URL, _ make: (URL) throws -> Void) throws -> URL {
        let name = outputName(job.name, job.kind)
        for n in 1..<1000 {
            let candidate = numbered(name, n)
            let target = folder.appendingPathComponent(candidate)
            if Files.exists(target) { continue }
            do {
                try make(target)
                return shown.appendingPathComponent(candidate)
            } catch CoreError.exists { continue }
        }
        throw CoreError.exists
    }

    /// 核心靠「只在不存在时改名」保证不覆盖；exFAT U 盘等位置做不到，就换地方存。
    private static func canStore(_ folder: URL) -> Bool {
        #if os(macOS)
        let values = try? folder.resourceValues(forKeys: [.volumeSupportsExclusiveRenamingKey, .volumeIsReadOnlyKey])
        return values?.volumeSupportsExclusiveRenaming != false && values?.volumeIsReadOnly != true
            && FileManager.default.isWritableFile(atPath: folder.path)
        #else
        return true
        #endif
    }
}
