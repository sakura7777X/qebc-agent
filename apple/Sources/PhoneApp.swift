#if os(iOS)
import SwiftUI
import UniformTypeIdentifiers

@main
struct QENCApp: App {
    @StateObject private var model: Model

    init() {
        Demo.prepare()
        let rescued = Files.sweep(FileManager.default.temporaryDirectory, home: Files.home)
        _model = StateObject(wrappedValue: Model(rescued: rescued))
    }

    var body: some Scene {
        WindowGroup {
            PhoneView(model: model)
                .preferredColorScheme(.light)
                .tint(Theme.ink)
                .onOpenURL { model.take([$0]) }
                .onAppear { Demo.apply(to: model) }
        }
    }
}

struct PhoneView: View {
    @ObservedObject var model: Model
    @Environment(\.scenePhase) private var phase
    @State private var picking = false
    @State private var targeted = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Mark(size: 26)
                Text("QENC").font(.system(size: 20, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                IconButton(symbol: "key", label: "密钥") { model.page = .keys }
                IconButton(symbol: "slider.horizontal.3", label: "设置") { model.page = .settings }
                    .padding(.trailing, -10)
            }
            .disabled(model.busy)
            .padding(.horizontal, 20).padding(.top, 6)

            StageCard(model: model, targeted: targeted, choose: { picking = true }, paste: {})
                .frame(minHeight: 340, maxHeight: showsLibrary ? 390 : .infinity)
                .overlay(alignment: .bottom) {
                    if let toast = model.toast { ToastView(text: toast).padding(.bottom, 14) }
                }
                .padding(.horizontal, 16).padding(.top, 10)

            if showsLibrary {
                LibraryView(model: model)
            } else {
                Button { model.page = .keys } label: { KeyStatus(model: model).padding(.horizontal, 24).frame(height: 44) }
                    .buttonStyle(QuietButton()).disabled(model.busy)
                    .padding(.vertical, 3)
            }
        }
        .frame(maxWidth: 560).frame(maxWidth: .infinity)
        .background(Color.white.ignoresSafeArea())
        .onDrop(of: [.item], isTargeted: $targeted) { providers in
            load(providers)
            return true
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) {
            if case .success(let urls) = $0 { model.take(urls) }
        }
        .sheet(item: $model.page) { page in
            SheetFrame(title: page == .keys ? "密钥" : "设置") {
                if page == .keys { KeysSheet(model: model) } else { SettingsSheet(model: model) }
            }
        }
        .onChange(of: phase) { if $0 == .active { model.refreshLibrary() } }
    }

    private var showsLibrary: Bool {
        guard model.hasKeys, !model.library.isEmpty, case .home = model.stage else { return false }
        return true
    }

    /// 从别的 App 拖来的文件往往只是临时副本，先收进受保护的临时文件夹，做完就删。
    private func load(_ providers: [NSItemProvider]) {
        guard let folder = try? Files.copiesFolder() else { return model.say("储存空间不够") }
        let group = DispatchGroup()
        var urls: [(Int, URL)] = []
        for (index, provider) in providers.enumerated() {
            guard let type = provider.registeredTypeIdentifiers.first else { continue }
            group.enter()
            _ = provider.loadInPlaceFileRepresentation(forTypeIdentifier: type) { url, inPlace, _ in
                var kept = url
                if let url, !inPlace {
                    let place = folder.appendingPathComponent("\(index)", isDirectory: true)
                    let copy = place.appendingPathComponent(url.lastPathComponent)
                    try? Files.makeDirectories(place)
                    kept = (try? FileManager.default.copyItem(at: url, to: copy)) == nil ? nil : copy
                    Files.protect(place)
                }
                DispatchQueue.main.async {
                    if let kept { urls.append((index, kept)) }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) { model.take(urls.sorted { $0.0 < $1.0 }.map(\.1), copy: folder) }
    }
}

/// App 文件夹里的文件，点一下就能加密、解密或分享。
struct LibraryView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("QENC 文件夹").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink)
                Spacer()
                Button { model.page = .keys } label: { KeyStatus(model: model) }.buttonStyle(QuietButton())
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 4)
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.library) { file in
                        row(file)
                        Rectangle().fill(Theme.line).frame(height: 0.5).padding(.leading, 68)
                    }
                }
                .padding(.bottom, 20)
            }
        }
    }

    private func row(_ file: LibraryFile) -> some View {
        Menu {
            Button { model.take([file.url]) } label: {
                Label(file.isCipher ? "解密" : "加密", systemImage: file.isCipher ? "lock.open" : "lock")
            }
            ShareLink(item: file.url) { Label("分享", systemImage: "square.and.arrow.up") }
        } label: {
            HStack(spacing: 14) {
                Image(systemName: file.isCipher ? "lock.fill" : "doc")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(file.isCipher ? .white : Theme.ink2)
                    .frame(width: 36, height: 36)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(file.isCipher ? Theme.ink : Theme.surface2))
                VStack(alignment: .leading, spacing: 3) {
                    Text(file.url.lastPathComponent).font(.system(size: 15)).foregroundStyle(Theme.ink)
                        .lineLimit(1).truncationMode(.middle)
                    Text("\(Model.size(file.size))  ·  \(file.date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.system(size: 12)).foregroundStyle(Theme.ink3)
                }
                Spacer(minLength: 0)
                Image(systemName: "ellipsis").font(.system(size: 15)).foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 18).padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .accessibilityIdentifier("file-\(file.url.lastPathComponent)")
    }
}

struct SheetFrame<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Theme.ink)
                HStack {
                    Spacer()
                    Button("完成") { dismiss() }.font(.system(size: 16, weight: .medium)).foregroundStyle(Theme.ink)
                }
            }
            .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 8)
            ScrollView { content.padding(20) }
        }
        .background(Color.white.ignoresSafeArea())
        .preferredColorScheme(.light)
        .presentationDragIndicator(.visible)
    }
}

struct KeysSheet: View {
    @ObservedObject var model: Model
    @State private var picking = false

    var body: some View {
        KeysView(model: model) { picking = true }
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) {
                if case .success(let urls) = $0 { model.take(urls) }
            }
            .overlay(alignment: .bottom) { if let toast = model.toast { ToastView(text: toast) } }
    }
}

struct SettingsSheet: View {
    @ObservedObject var model: Model
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("成品存到").font(Theme.small).foregroundStyle(Theme.ink3).padding(.bottom, 8)
            VStack(spacing: 0) {
                choice("QENC 文件夹", "在「文件」App › 我的 iPhone › QENC", model.outputIsHome) { model.output = .home }
                Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 16)
                choice("指定文件夹", folderName ?? "可以选 iCloud 云盘或别的位置", !model.outputIsHome) { picking = true }
            }
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line))

            Toggle(isOn: $model.rememberKeys) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("记住私钥位置").font(.system(size: 16)).foregroundStyle(Theme.ink)
                    Text("下次不用再选。只记文件在哪，不保存内容").font(Theme.small).foregroundStyle(Theme.ink3)
                }
            }
            .padding(16)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Theme.line))
            .padding(.top, 16)

            Text("在别的 App 里点「分享」，选「QENC」，也能直接加密。\n不联网。加密格式和旧版一样，旧文件照常能解。\n版本 \(AppInfo.version)")
                .font(Theme.small).foregroundStyle(Theme.ink3).lineSpacing(5).padding(.top, 20)
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) {
            if case .success(let url) = $0 { model.output = .folder(url) }
        }
    }

    private var folderName: String? {
        if case .folder(let url) = model.output { return url.lastPathComponent }
        return nil
    }

    private func choice(_ title: String, _ note: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 16)).foregroundStyle(Theme.ink)
                    Text(note).font(Theme.small).foregroundStyle(Theme.ink3)
                }
                Spacer()
                if on { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.ink) }
            }
            .padding(16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

extension Model {
    var outputIsHome: Bool { output == .home }
}
#endif
