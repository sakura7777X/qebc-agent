import SwiftUI

/// 中间那张卡片：平时等文件，忙时显示进度，做完显示结果。
struct StageCard: View {
    @ObservedObject var model: Model
    var targeted: Bool
    let choose: () -> Void
    let paste: () -> Void

    #if os(iOS)
    private let glyph: CGFloat = 76
    private let slot: CGFloat = 54
    #else
    private let glyph: CGFloat = 48
    private let slot: CGFloat = 42
    #endif

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .fill(targeted ? Theme.surface2 : Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: Theme.radius, style: .continuous)
                .strokeBorder(targeted ? Theme.ink : Theme.line, lineWidth: targeted ? 1.5 : 1))
            .animation(.easeOut(duration: 0.14), value: targeted)
    }

    @ViewBuilder private var content: some View {
        if targeted && !model.busy {
            layout(title: "松开就开始", note: "普通文件会加密，.qage 会解密") { Mark(size: glyph, lit: true) } actions: {}
        } else {
            switch model.stage {
            case .home: home
            case .need(let pending, let need): needKeys(pending, need)
            case .confirm(let pending): confirm(pending)
            case .confirmNewKeys: confirmNewKeys
            case .working(let title, let name, let index, let total): working(title, name, index, total)
            case .done(let report): done(report)
            case .generated(let url): generated(url)
            case .failed(let title, let reason):
                layout(title: title, note: reason) { Badge(good: false, size: slot) } actions: {
                    Button("知道了") { model.back() }.buttonStyle(SolidButton())
                }
            }
        }
    }

    private func layout<Art: View, Actions: View>(
        title: String, note: String = "", detail: String = "",
        @ViewBuilder art: () -> Art, @ViewBuilder actions: () -> Actions
    ) -> some View {
        VStack(spacing: 0) {
            #if os(iOS)
            Spacer(minLength: 12)
            #endif
            art().padding(.bottom, 18)
            Text(title).font(Theme.title).foregroundStyle(Theme.ink)
                .accessibilityIdentifier("title")
            if !note.isEmpty {
                Text(note).font(Theme.body).foregroundStyle(Theme.ink2).padding(.top, 7)
            }
            if !detail.isEmpty {
                Text(detail).font(Theme.small).foregroundStyle(Theme.ink3)
                    .lineLimit(1).truncationMode(.middle).padding(.top, 6)
            }
            #if os(iOS)
            Spacer(minLength: 16)
            VStack(spacing: 10) { actions() }
            #else
            HStack(spacing: 10) { actions() }.padding(.top, 20)
            #endif
        }
        .multilineTextAlignment(.center)
        #if os(iOS)
        .padding(20)
        #else
        .padding(.horizontal, 24)
        #endif
    }

    @ViewBuilder private var home: some View {
        if !model.hasKeys {
            layout(title: "先准备一组密钥", note: "加密用公钥；解密要三把私钥里的任意两把") { Mark(size: glyph) } actions: {
                Button("生成新密钥") { model.newKeys() }.buttonStyle(SolidButton())
                Button("我已经有了") { choose() }.buttonStyle(SolidButton(primary: false))
            }
        } else {
            #if os(iOS)
            layout(title: "选文件就开始", note: "普通文件会加密，.qage 会解密") { Mark(size: glyph) } actions: {
                Button("选择文件") { choose() }.buttonStyle(SolidButton())
            }
            #else
            VStack(spacing: 0) {
                Mark(size: glyph).padding(.bottom, 18)
                Text("把文件拖进来").font(.system(size: 18, weight: .semibold)).foregroundStyle(Theme.ink)
                Text("普通文件会加密，.qage 会解密").font(Theme.body).foregroundStyle(Theme.ink2).padding(.top, 7)
                HStack(spacing: 6) {
                    Text("点击选择，或").foregroundStyle(Theme.ink3)
                    Button { paste() } label: { Text("粘贴").underline(color: Theme.line2) }
                        .buttonStyle(QuietButton(color: Theme.ink2))
                    Text("⌘V").font(.system(size: 11)).foregroundStyle(Theme.ink3)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 5).fill(.white))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Theme.line))
                }
                .font(Theme.small).padding(.top, 16)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .onTapGesture { choose() }
            .accessibilityElement(children: .contain)
            #endif
        }
    }

    private func slots(_ have: [Bool]) -> some View {
        HStack(spacing: 10) { ForEach(0..<3, id: \.self) { KeyGlyph(on: have[$0], side: slot) } }
            .accessibilityElement()
            .accessibilityLabel("已有 \(have.filter { $0 }.count) 把私钥")
    }

    @ViewBuilder private func needKeys(_ pending: Pending, _ need: Need) -> some View {
        switch need {
        case .publicKey:
            layout(title: "还差一把公钥", note: "选好 public.qpub，马上接着加密", detail: pending.title) {
                KeyGlyph(on: false, side: slot)
            } actions: {
                Button("选择公钥") { choose() }.buttonStyle(SolidButton())
                Button("生成新密钥") { model.newKeys() }.buttonStyle(SolidButton(primary: false))
                Button("取消") { model.back() }.buttonStyle(SolidButton(primary: false))
            }
        case .privateKeys(let set, let have):
            layout(title: "还差 \(2 - min(2, have.filter { $0 }.count)) 把私钥",
                   note: "选好 \(Keys.short(set.fingerprint)) 这组的 .qkey，马上接着解密", detail: pending.title) {
                slots(have)
            } actions: {
                Button("选择私钥") { choose() }.buttonStyle(SolidButton())
                Button("取消") { model.back() }.buttonStyle(SolidButton(primary: false))
            }
        }
    }

    private func confirm(_ pending: Pending) -> some View {
        let verb = pending.jobs.allSatisfy { $0.kind == .decrypt } ? "解密" : "加密"
        return layout(title: "\(verb)这 \(pending.jobs.count) 个文件？",
                      note: pending.skipped > 0 ? "另有 \(pending.skipped) 个已经是 .qage，会跳过" : "原文件不会改动") {
            Mark(size: glyph)
        } actions: {
            Button("开始\(verb)") { model.advance(pending) }.buttonStyle(SolidButton())
            Button("取消") { model.back() }.buttonStyle(SolidButton(primary: false))
        }
    }

    private var confirmNewKeys: some View {
        layout(title: "换一组新密钥？", note: "以后加密都用新的这组。\n以前的文件仍要用旧私钥解，旧私钥请留好。") {
            slots([false, false, false])
        } actions: {
            Button("生成新密钥") { model.makeKeys() }.buttonStyle(SolidButton())
            Button("取消") { model.back() }.buttonStyle(SolidButton(primary: false))
        }
    }

    private func working(_ title: String, _ name: String, _ index: Int, _ total: Int) -> some View {
        let parts = [total > 1 ? "第 \(index + 1) / \(total) 个" : "", model.bytes].filter { !$0.isEmpty }
        return layout(title: model.canceling ? "正在取消" : title, note: name, detail: parts.joined(separator: "  ·  ")) {
            ProgressRing(value: model.fraction, size: glyph * 1.4)
        } actions: {
            Button("取消") { model.cancel() }.buttonStyle(SolidButton(primary: false)).disabled(model.canceling)
        }
    }

    @ViewBuilder private func done(_ report: Report) -> some View {
        let verb = report.kind == .encrypt ? "加密" : report.kind == .decrypt ? "解密" : "处理"
        if report.failed.isEmpty {
            let bytes = report.made.reduce(0) { $0 + $1.bytes }
            layout(title: report.canceled ? "已取消，之前完成了 \(report.made.count) 个" : "\(verb)好了",
                   note: report.made.count == 1 ? report.made[0].url.lastPathComponent
                       : "\(report.made.count) 个文件，共 \(Model.size(bytes))",
                   detail: place(report)) {
                Badge(good: true, size: slot)
            } actions: {
                results(report)
            }
        } else if report.made.isEmpty, report.failed.count == 1 {
            layout(title: "没能\(verb)", note: report.failed[0].reason, detail: report.failed[0].name) {
                Badge(good: false, size: slot)
            } actions: {
                Button("知道了") { model.back() }.buttonStyle(SolidButton())
            }
        } else {
            VStack(spacing: 14) {
                Text(report.made.isEmpty ? "\(report.failed.count) 个都没能\(verb)"
                     : "成功 \(report.made.count) 个，\(report.failed.count) 个没成功")
                    .font(Theme.title).foregroundStyle(Theme.ink)
                ScrollView {
                    VStack(spacing: 10) {
                        ForEach(Array(report.failed.enumerated()), id: \.offset) { _, item in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name).font(Theme.body).foregroundStyle(Theme.ink)
                                    .lineLimit(1).truncationMode(.middle)
                                Text(item.reason).font(Theme.small).foregroundStyle(Theme.red)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                #if os(iOS)
                VStack(spacing: 10) { results(report) }
                #else
                HStack(spacing: 10) { results(report) }
                #endif
            }
            .padding(20)
        }
    }

    private func place(_ report: Report) -> String {
        guard let folder = report.made.last?.url.deletingLastPathComponent() else { return "" }
        #if os(iOS)
        let inside = folder.standardizedFileURL.path.hasPrefix(Files.home.standardizedFileURL.path)
        return inside ? "在「文件」App › 我的 iPhone › QENC" : "在「\(folder.lastPathComponent)」文件夹"
        #else
        let path = (folder.path as NSString).abbreviatingWithTildeInPath
        return report.movedToFallback ? "原位置不能存放，已改存到 \(path)" : "在 \(path)"
        #endif
    }

    @ViewBuilder private func results(_ report: Report) -> some View {
        if report.made.isEmpty {
            Button("知道了") { model.back() }.buttonStyle(SolidButton())
        } else {
            #if os(iOS)
            ShareLink(items: report.made.map(\.url)) { Text("分享或存到别处") }.buttonStyle(SolidButton())
            #else
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting(report.made.suffix(50).map(\.url)) }
                .buttonStyle(SolidButton())
            #endif
            Button("继续") { model.back() }.buttonStyle(SolidButton(primary: false))
        }
    }

    private func generated(_ url: URL) -> some View {
        #if os(iOS)
        let note = "三把私钥请分开备份，丢了两把就再也解不开。\n卸载 App 会把它们一起删掉，请先导出一份。"
        let files = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        return layout(title: "新密钥生成好了", note: note) { slots([true, true, true]) } actions: {
            ShareLink(items: files) { Text("导出备份") }.buttonStyle(SolidButton())
            Button("开始用") { model.back() }.buttonStyle(SolidButton(primary: false))
        }
        #else
        let path = (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
        return layout(title: "新密钥生成好了", note: "三把私钥请分开备份，丢了两把就再也解不开", detail: "在 \(path)") {
            slots([true, true, true])
        } actions: {
            Button("在访达中显示") { NSWorkspace.shared.activateFileViewerSelecting([url]) }.buttonStyle(SolidButton())
            Button("开始用") { model.back() }.buttonStyle(SolidButton(primary: false))
        }
        #endif
    }
}

/// 密钥状态的三个小圆点和一句话。
struct KeyStatus: View {
    @ObservedObject var model: Model

    var body: some View {
        HStack(spacing: 8) {
            if model.keys.set != nil {
                HStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill(i < model.haveCount ? Theme.ink : Theme.line2).frame(width: 5.5, height: 5.5)
                    }
                }
            }
            Text(text)
        }
        .font(Theme.small)
    }

    private var text: String {
        guard model.keys.set != nil else { return model.hasKeys ? "只有私钥，还没有公钥" : "还没有密钥" }
        switch model.haveCount {
        case 0: return "只能加密，还没有私钥"
        case 3: return "公钥和 3 把私钥都在"
        default: return "有公钥和 \(model.haveCount) 把私钥"
        }
    }
}

/// 密钥页。两个平台共用内容，外框各自不同。
struct KeysView: View {
    @ObservedObject var model: Model
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let set = model.keys.set {
                HStack {
                    Text("当前这组").foregroundStyle(Theme.ink3)
                    Text(Keys.short(set.fingerprint)).font(Theme.body.monospaced()).foregroundStyle(Theme.ink)
                    Spacer()
                    Button("复制完整指纹") { copy(set.fingerprint) }.buttonStyle(QuietButton(color: Theme.ink2))
                }
                .font(Theme.small)
                HStack(spacing: 10) {
                    ForEach(Array(set.ids.enumerated()), id: \.offset) { i, id in card(i, id, model.keys.have(id)) }
                }
                .padding(.top, 14)
                Text(note(set)).font(Theme.small).foregroundStyle(Theme.ink2).padding(.top, 14)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        ForEach(0..<3, id: \.self) { KeyGlyph(on: $0 < model.keys.privates.count, side: 44) }
                    }
                    .padding(.bottom, 10)
                    Text(model.hasKeys ? "还没有公钥" : "还没有密钥").font(Theme.title).foregroundStyle(Theme.ink)
                    Text(model.hasKeys ? "有私钥就能解密；要加密，请添加 public.qpub" : "生成一组新的，或添加已有的密钥文件")
                        .font(Theme.body).foregroundStyle(Theme.ink2).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 12)
            }
            actions.padding(.top, 20)
            Text("这里只记住文件在哪，不保存私钥内容。").font(Theme.small).foregroundStyle(Theme.ink3).padding(.top, 18)
        }
    }

    private func note(_ set: KeySet) -> String {
        let others = model.keys.privates.filter { !set.ids.contains($0.id) }.count
        return "任意两把就能解密。" + (others > 0 ? "另外还记着 \(others) 把别组的私钥。" : "三把请分开备份。")
    }

    private func card(_ index: Int, _ id: String, _ on: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                KeyGlyph(on: on, side: 32)
                Spacer(minLength: 0)
                Text(on ? "已记住" : "未添加").font(.system(size: 11)).foregroundStyle(on ? Theme.ink : Theme.ink3)
            }
            Text("私钥 \(index + 1)").font(Theme.body.weight(.medium)).foregroundStyle(on ? Theme.ink : Theme.ink3)
                .padding(.top, 12)
            Text(Keys.short(id)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Theme.ink3)
                .lineLimit(1).minimumScaleFactor(0.8).padding(.top, 4)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? Theme.surface : .white))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.line))
    }

    @ViewBuilder private var actions: some View {
        #if os(iOS)
        VStack(spacing: 10) {
            Button("添加密钥文件") { choose() }.buttonStyle(SolidButton())
            Button("生成新密钥") { model.newKeys() }.buttonStyle(SolidButton(primary: false))
            if model.hasKeys {
                Button("清除记录") { model.forgetKeys() }.buttonStyle(QuietButton()).font(Theme.body).padding(.top, 8)
            }
        }
        #else
        HStack(spacing: 10) {
            Button("添加密钥文件") { choose() }.buttonStyle(SolidButton())
            Button("生成新密钥") { model.newKeys() }.buttonStyle(SolidButton(primary: false))
            Spacer()
            if model.hasKeys { Button("清除记录") { model.forgetKeys() }.buttonStyle(QuietButton()).font(Theme.small) }
        }
        #endif
    }

    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #else
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
        model.say("完整指纹已复制")
    }
}

struct ToastView: View {
    let text: String

    var body: some View {
        Text(text).font(Theme.body).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 9)
            .background(Capsule().fill(Theme.ink))
            .transition(.opacity.combined(with: .move(edge: .bottom)))
            .accessibilityIdentifier("toast")
    }
}

enum AppInfo {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
}
