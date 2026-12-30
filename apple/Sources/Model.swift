import SwiftUI

/// 成品存到哪里。
enum Output: Equatable {
    case home
    case beside
    case folder(URL)
}

enum Need: Equatable {
    case publicKey
    case privateKeys(KeySet, have: [Bool])
}

struct Pending: Equatable {
    var jobs: [Job]
    var skipped = 0
    var confirm = false

    var title: String {
        jobs.count == 1 ? jobs[0].name : "\(jobs.first?.name ?? "") 等 \(jobs.count) 个文件"
    }
}

enum Stage {
    case home
    case need(Pending, Need)
    case confirm(Pending)
    case confirmNewKeys
    case working(title: String, name: String, index: Int, total: Int)
    case done(Report)
    case generated(URL)
    case failed(String, String)
}

enum Page: String, Identifiable {
    case keys, settings
    var id: String { rawValue }
}

@MainActor
final class Model: ObservableObject {
    @Published var stage: Stage = .home
    @Published var page: Page?
    @Published var keys: Keys
    @Published var output: Output { didSet { saveOutput() } }
    @Published var rememberKeys: Bool { didSet { defaults.set(rememberKeys, forKey: "rememberKeys"); savePrivates() } }
    @Published var toast: String?
    @Published var fraction = 0.0
    @Published var bytes = ""
    @Published var canceling = false
    /// iPhone 上「QENC 文件夹」里的文件。
    @Published var library: [LibraryFile] = []

    private let defaults: UserDefaults
    private var task: Core.Task?
    private var timer: Timer?
    private var toastID = 0

    init(defaults: UserDefaults = .standard, support: URL = Files.support) {
        self.defaults = defaults
        var keys = Keys(folder: support)
        if let data = defaults.data(forKey: "privateKeys"),
           let saved = try? JSONDecoder().decode([Keys.Private].self, from: data) {
            keys.restore(saved)
        }
        keys.discover(near: [Files.home])
        self.keys = keys
        rememberKeys = defaults.object(forKey: "rememberKeys") as? Bool ?? true
        output = Self.loadOutput(defaults)
        refreshLibrary()
    }

    var busy: Bool { if case .working = stage { return true } else { return false } }
    var hasKeys: Bool { keys.set != nil || !keys.privates.isEmpty }
    var haveCount: Int { keys.set?.ids.filter(keys.have).count ?? 0 }

    // MARK: 设置

    private static func loadOutput(_ defaults: UserDefaults) -> Output {
        if let data = defaults.data(forKey: "outputFolder") {
            var stale = false
            if let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale) { return .folder(url) }
        }
        #if os(macOS)
        return defaults.string(forKey: "output") == "home" ? .home : .beside
        #else
        return .home
        #endif
    }

    private func saveOutput() {
        var bookmark: Data?
        if case .folder(let url) = output { bookmark = Files.withAccess([url]) { try? url.bookmarkData() } }
        defaults.set(bookmark, forKey: "outputFolder")
        defaults.set(output == .home ? "home" : "beside", forKey: "output")
    }

    private func savePrivates() {
        let saved = rememberKeys ? keys.privates : []
        defaults.set(try? JSONEncoder().encode(saved), forKey: "privateKeys")
    }

    /// 固定的存放文件夹；存到源文件旁边时没有。
    var outputFolder: URL? {
        switch output {
        case .home: return Files.home
        case .folder(let url): return url
        case .beside: return nil
        }
    }

    func say(_ text: String) {
        toastID += 1
        let id = toastID
        withAnimation(.easeOut(duration: 0.15)) { toast = text }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            guard let self, self.toastID == id else { return }
            withAnimation(.easeIn(duration: 0.2)) { self.toast = nil }
        }
    }

    // MARK: 接收文件

    /// 选择、拖入、粘贴、从别的 App 分享，都汇到这里。
    func take(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard !busy else { return say("正在处理，等这批完成再放新的") }
        let sorted = Sorted(urls)
        var bad = false
        var added: [String] = []
        for url in sorted.publicKeys {
            do { try keys.setPublic(url) } catch { bad = true }
        }
        for url in sorted.privateKeys {
            do { added.append(try keys.addPrivate(url)) } catch { bad = true }
        }
        let gotKeys = !sorted.publicKeys.isEmpty || !sorted.privateKeys.isEmpty
        if gotKeys {
            savePrivates()
            if bad {
                say("密钥文件无效")
            } else if case .need(_, .privateKeys(let set, _)) = stage, !added.isEmpty,
                      !added.contains(where: set.ids.contains) {
                say("这把私钥不是这一组的")
            } else if !sorted.publicKeys.isEmpty {
                say(added.isEmpty ? "公钥已换好" : "公钥和私钥都记住了")
            } else {
                say("记住了 \(added.count) 把私钥")
            }
        }
        if let notice = sorted.notice { say(notice) }
        if !sorted.jobs.isEmpty {
            page = nil
            advance(Pending(jobs: sorted.jobs, skipped: sorted.skipped, confirm: sorted.fromFolder))
        } else if sorted.fromFolder {
            say("没有需要处理的文件")
        } else if gotKeys, case .need(let pending, _) = stage {
            // 补上密钥后自动接着做。
            advance(pending)
        }
    }

    /// 密钥齐了就开始，缺什么就停下来要什么。
    func advance(_ pending: Pending) {
        if keys.set == nil, pending.jobs.contains(where: { $0.kind == .encrypt }) {
            return show(.need(pending, .publicKey))
        }
        var near = [Files.home]
        if let folder = outputFolder { near.append(folder) }
        #if os(macOS)
        near += Set(pending.jobs.map { $0.source.deletingLastPathComponent() }).sorted { $0.path < $1.path }.prefix(50)
        #endif
        var pairs: [String: [URL]] = [:]
        for set in pending.jobs.compactMap(\.set) where pairs[set.fingerprint] == nil {
            let found = keys.find(set.ids, near: near)
            guard found.count >= 2 else {
                return show(.need(pending, .privateKeys(set, have: set.ids.map(keys.have))))
            }
            pairs[set.fingerprint] = found
        }
        savePrivates()
        if pending.confirm {
            var next = pending
            next.confirm = false
            return show(.confirm(next))
        }
        start(pending.jobs, pairs)
    }

    func show(_ next: Stage) {
        withAnimation(.easeInOut(duration: 0.18)) { stage = next }
    }

    // MARK: 执行

    private func begin(_ stage: Stage) -> Core.Task {
        let task = Core.Task()
        self.task = task
        fraction = 0
        bytes = ""
        canceling = false
        show(stage)
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.tick() }
        }
        return task
    }

    private func tick() {
        guard let task, case .working(_, _, let index, let total) = stage else { return }
        let (done, size) = task.progress
        let part = size > 0 ? min(1, Double(done) / Double(size)) : 0
        withAnimation(.linear(duration: 0.1)) { fraction = (Double(index) + part) / Double(max(1, total)) }
        if size > 0 {
            bytes = "\(Self.size(done)) / \(Self.size(size))"
        }
    }

    private func finish(_ next: Stage) {
        timer?.invalidate()
        timer = nil
        task = nil
        show(next)
        refreshLibrary()
    }

    private func start(_ jobs: [Job], _ pairs: [String: [URL]]) {
        let place: Place = outputFolder.map { .folder($0) } ?? .beside
        let plan = Plan(jobs: jobs, place: place, fallback: Files.home, publicKey: keys.publicURL, privateKeys: pairs)
        let title: (Job) -> String = { $0.kind == .encrypt ? "正在加密" : "正在解密" }
        let task = begin(.working(title: title(jobs[0]), name: jobs[0].name, index: 0, total: jobs.count))
        #if os(iOS)
        // 切到后台时向系统多要一点时间，能做完就做完。
        let background = UIApplication.shared.beginBackgroundTask { task.cancel() }
        #endif
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let report = Engine.run(plan, task: task) { index, job in
                DispatchQueue.main.async {
                    guard let self, self.busy else { return }
                    self.stage = .working(title: title(job), name: job.name, index: index, total: jobs.count)
                }
            }
            DispatchQueue.main.async {
                #if os(iOS)
                UIApplication.shared.endBackgroundTask(background)
                #endif
                guard let self else { return }
                if report.canceled, report.made.isEmpty, report.failed.isEmpty {
                    self.finish(.home)
                    self.say("已取消")
                } else {
                    self.finish(.done(report))
                }
            }
        }
    }

    func newKeys() {
        page = nil
        if keys.set != nil { show(.confirmNewKeys) } else { makeKeys() }
    }

    func makeKeys() {
        let folder = outputFolder ?? Files.home
        let task = begin(.working(title: "正在生成密钥", name: "", index: 0, total: 1))
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try Engine.generate(in: folder, task: task) }
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success(let url):
                    do {
                        try self.keys.setPublic(url.appendingPathComponent("public.qpub"))
                        _ = self.keys.find(self.keys.set?.ids ?? [], near: [url])
                        self.savePrivates()
                        self.finish(.generated(url))
                    } catch {
                        self.finish(.failed("没能读取新密钥", Files.message(error)))
                    }
                case .failure(let error):
                    self.finish(.failed("没能生成密钥", Files.message(error)))
                }
            }
        }
    }

    func forgetKeys() {
        keys.forget()
        savePrivates()
        say("记录已清除，密钥文件还在原处")
    }

    func cancel() {
        canceling = true
        task?.cancel()
    }

    func back() {
        if page != nil { page = nil } else if !busy { show(.home) }
    }

    nonisolated static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    // MARK: 本机文件

    func refreshLibrary() {
        #if os(iOS)
        library = LibraryFile.scan(Files.home)
        #endif
    }
}

struct LibraryFile: Identifiable, Equatable {
    let url: URL
    let size: Int64
    let date: Date
    var id: String { url.path }
    var isCipher: Bool { url.pathExtension.lowercased() == "qage" }

    static func scan(_ folder: URL) -> [LibraryFile] {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let walker = FileManager.default.enumerator(
            at: folder, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles) else { return [] }
        return walker.compactMap { item in
            guard let url = item as? URL, let v = try? url.resourceValues(forKeys: keys), v.isRegularFile == true,
                  Keys.kind(url) == nil else { return nil }
            return LibraryFile(url: url, size: Int64(v.fileSize ?? 0), date: v.contentModificationDate ?? .distantPast)
        }.sorted { $0.date > $1.date }
    }
}
