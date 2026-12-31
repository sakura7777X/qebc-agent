#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

@main
struct QENCApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Window("QENC", id: "main") {
            MacView(model: delegate.model)
                .frame(width: 460, height: 348)
                .preferredColorScheme(.light)
                .onAppear { Demo.apply(to: delegate.model) }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("打开…") { delegate.model.chooseFiles() }.keyboardShortcut("o")
            }
            CommandGroup(replacing: .pasteboard) {
                Button("粘贴文件或路径") { delegate.model.pasteFiles() }.keyboardShortcut("v")
            }
            CommandGroup(replacing: .help) {}
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = Model()

    /// 双击 .qage、拖到程序坞图标、「打开方式」都会来到这里。
    func application(_ application: NSApplication, open urls: [URL]) { model.take(urls) }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// 做到一半退出时，先取消并等临时文件清理好。
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard model.busy else { return .terminateNow }
        model.cancel()
        Task { @MainActor in
            while model.busy { try? await Task.sleep(nanoseconds: 50_000_000) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

extension Model {
    func chooseFiles() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "选择要加密或解密的文件，也可以选密钥文件"
        panel.prompt = "选择"
        if panel.runModal() == .OK { take(panel.urls) }
    }

    func chooseOutput() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "存到这里"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // exFAT U 盘这类位置保证不了「不覆盖」和只有本人可读，选的时候就说，别等到处理文件时才失败。
        if Engine.canStore(url) { output = .folder(url) } else { say(CoreError.unsafePath.localizedDescription) }
    }

    /// 支持在访达里复制的文件，也支持复制的路径文字。
    func pasteFiles() {
        let board = NSPasteboard.general
        var urls = (board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        if urls.isEmpty, let text = board.string(forType: .string) { urls = PathText.parse(text) }
        if urls.isEmpty { say("剪贴板里没有文件或有效的路径") } else { take(urls) }
    }
}

struct MacView: View {
    @ObservedObject var model: Model
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(model.page == .keys ? "密钥" : model.page == .settings ? "设置" : "QENC")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
                HStack(spacing: 4) {
                    Spacer()
                    if model.page != nil {
                        Button("完成") { model.back() }.buttonStyle(QuietButton(color: Theme.ink2))
                            .font(.system(size: 13)).keyboardShortcut(.cancelAction).padding(.trailing, 8)
                    } else if !model.busy {
                        IconButton(symbol: "key", label: "密钥") { model.page = .keys }
                        IconButton(symbol: "slider.horizontal.3", label: "设置") { model.page = .settings }
                    }
                }
            }
            .frame(height: 44).padding(.horizontal, 14)

            if model.page == nil {
                StageCard(model: model, targeted: targeted, choose: model.chooseFiles, paste: model.pasteFiles)
                    .padding(.horizontal, 20)
                HStack {
                    Button { model.page = .keys } label: { KeyStatus(model: model) }
                    Spacer()
                    Button(placeText) { model.page = .settings }.font(Theme.small)
                }
                .buttonStyle(QuietButton()).disabled(model.busy)
                .frame(height: 46).padding(.horizontal, 22)
            } else {
                Group {
                    if model.page == .keys { KeysView(model: model, choose: model.chooseFiles) } else { settings }
                }
                .padding(.horizontal, 22).padding(.top, 10)
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .ignoresSafeArea()
        .background(Color.white.ignoresSafeArea())
        .overlay(alignment: .bottom) {
            if let toast = model.toast { ToastView(text: toast).padding(.bottom, 58) }
        }
        .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
            load(providers)
            return true
        }
        .background {
            // Esc：忙时取消，否则回到首页。
            Button("") { model.busy ? model.cancel() : model.back() }
                .keyboardShortcut(.cancelAction).opacity(0).disabled(model.page != nil).accessibilityHidden(true)
        }
    }

    private var placeText: String {
        switch model.output {
        case .beside: return "存到源文件旁边"
        case .home: return "存到「文稿 › QENC」"
        case .folder(let url): return "存到「\(url.lastPathComponent.prefix(14))」"
        }
    }

    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("成品存到").font(Theme.body).foregroundStyle(Theme.ink)
                Spacer()
                Picker("", selection: Binding(get: { index }, set: choose)) {
                    Text("源文件旁边").tag(0)
                    Text("文稿 › QENC").tag(1)
                    Text("指定文件夹").tag(2)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            .frame(height: 40)
            Text(folderText).font(Theme.small).foregroundStyle(Theme.ink3)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.bottom, 12)
            rule
            Toggle(isOn: $model.rememberKeys) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("记住私钥位置").font(Theme.body).foregroundStyle(Theme.ink)
                    Text("下次不用再选。只记文件在哪，不保存内容").font(Theme.small).foregroundStyle(Theme.ink3)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .toggleStyle(.switch).tint(Theme.ink).padding(.vertical, 14)
            rule
            HStack {
                Text("版本 \(AppInfo.version)")
                Spacer()
                Text("不联网。加密格式和旧版一样，旧文件照常能解")
            }
            .font(Theme.small).foregroundStyle(Theme.ink3).padding(.top, 16)
        }
    }

    private var rule: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    private var index: Int {
        switch model.output {
        case .beside: return 0
        case .home: return 1
        case .folder: return 2
        }
    }

    private func choose(_ i: Int) {
        switch i {
        case 0: model.output = .beside
        case 1: model.output = .home
        default: model.chooseOutput()
        }
    }

    private var folderText: String {
        guard let folder = model.outputFolder else { return "文件原来在哪，成品就放在哪" }
        return (folder.path as NSString).abbreviatingWithTildeInPath
    }

    private func load(_ providers: [NSItemProvider]) {
        let group = DispatchGroup()
        var urls: [(Int, URL)] = []
        for (i, provider) in providers.enumerated() {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                DispatchQueue.main.async {
                    if let url { urls.append((i, url)) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { model.take(urls.sorted { $0.0 < $1.0 }.map(\.1)) }
    }
}
#endif
