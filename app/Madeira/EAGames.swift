// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright 2026 Madeira contributors
// Madeira Converter Exception: see LICENSE-EXCEPTION.md

import SwiftUI
import WebKit

// The EA app section of the library (docs/EA.md): the account's games, their
// download sheet, the EA page of an installed game's details, the Settings
// section and the sign-in sheet. The model is EALibrary.swift.

struct EAItem: Identifiable {
    let id: String
    var title: String
    var cover: URL?
    var owned: EAOwnedGame?
    var installed: EAInstalledGame?
}

enum EAGamesRules {
    /// Installed games and the account's other games, by title, filtered by the search.
    @MainActor static func items(_ ea: EALibrary, search: String) -> [EAItem] {
        var items: [String: EAItem] = [:]
        for game in ea.owned {
            items[game.id] = EAItem(id: game.id, title: game.title, cover: game.cover, owned: game)
        }
        for (id, record) in ea.installed {
            items[id, default: EAItem(id: id, title: record.title)].installed = record
        }
        let query = search.trimmingCharacters(in: .whitespaces)
        return items.values
            .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }
}

extension LibraryModel {
    /// An installed EA game's library entry (its Game details page and settings); a
    /// game without one gets a new entry, saved when its details page closes.
    func eaEntry(_ game: EAInstalledGame) -> LibraryEntry {
        if var entry = entries.first(where: { $0.eaOfferID == game.offerID }) {
            entry.relativePath = game.programPath
            return entry
        }
        var entry = LibraryEntry(title: game.title, relativePath: game.programPath, bits: 0)
        entry.eaOfferID = game.offerID
        entry.arguments = game.arguments
        entry.folderBytes = game.installBytes
        return entry
    }
}

// MARK: - Library section

struct EAGamesSection: View {
    let search: String
    var layout = "cards"
    var width: CGFloat = 390
    /// Opens a game's Game details page (LibraryView's details sheet).
    let open: (LibraryEntry) -> Void
    @ObservedObject private var ea = EALibrary.shared
    @ObservedObject private var library = LibraryModel.shared
    @AppStorage("madeiraLibraryHideEA") private var hidden = false
    @AppStorage("madeiraEAShowUninstalled") private var showUninstalled = true
    /// In the zoomable grid the section sits in a collection view cell: the grid's page attaches EASheets (LibraryGridPage.swift).
    var inGrid = false
    @ObservedObject private var sheets = LibraryStoreSheets.shared

    var body: some View {
        let items = EAGamesRules.items(ea, search: search)
        let mine = items.filter { $0.installed != nil || ea.downloads[$0.id] != nil }
        let others = items.filter { $0.installed == nil && ea.downloads[$0.id] == nil }
        let collapsible = SteamGamesSection.collapsible
        VStack(alignment: .leading, spacing: 14) {
            LibrarySectionHeader(title: "EA app", count: mine.count, collapsed: collapsible ? $hidden : nil) {
                if ea.refreshing { ProgressView().accessibilityLabel("正在刷新 EA 游戏库") }
            }
            if !(hidden && collapsible) {
                if !ea.signedIn {
                    EASignInCard { sheets.eaSignIn = true }
                }
                if !mine.isEmpty {
                    LibraryCells(items: mine, layout: layout, width: width) { item, list, dense in cell(item, list: list, dense: dense) }
                } else if ea.signedIn && !ea.refreshing && others.isEmpty && search.isEmpty {
                    Text(ea.libraryUpdated == nil ? "下拉以加载你的 EA 游戏库。"
                         : "此 EA 账户中没有找到 PC 游戏。").foregroundStyle(.secondary)
                }
                if ea.signedIn && !others.isEmpty {
                    Button {
                        withAnimation(UIAccessibility.isReduceMotionEnabled ? nil : .easeInOut(duration: 0.2)) { showUninstalled.toggle() }
                    } label: {
                        HStack {
                            Text("Not installed").font(.headline)
                            Text("\(others.count)").font(.subheadline).foregroundStyle(.secondary)
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                                .rotationEffect(.degrees(showUninstalled ? 90 : 0)).foregroundStyle(.secondary)
                        }.contentShape(Rectangle()).frame(minHeight: 44)
                    }.buttonStyle(.plain)
                        .accessibilityValue(showUninstalled ? "已显示" : "已隐藏")
                    if showUninstalled {
                        LibraryCells(items: others, layout: layout, width: width) { item, list, dense in cell(item, list: list, dense: dense) }
                    }
                }
            }
        }
        .modifier(EASheets(open: open, attached: !inGrid))
    }

    private func cell(_ item: EAItem, list: Bool, dense: Bool) -> some View {
        Button {
            if let installed = item.installed, ea.downloads[item.id] == nil {
                open(library.eaEntry(installed))
            } else {
                sheets.eaGame = .init(id: item.id)
            }
        } label: { EAGameCell(item: item, list: list, dense: dense) }
            .libraryCardButtonStyle(grid: !list)
    }
}

/// What the EA app section's page owns: the library's start and its reconcile after every session, the download and
/// sign-in sheets and the error alert. The section attaches it on the original page; the zoomable grid's page attaches it
/// itself, as it does Steam's (a sheet would belong to a collection view cell, which the grid can reuse).
struct EASheets: ViewModifier {
    let open: (LibraryEntry) -> Void
    var attached = true
    @ObservedObject private var ea = EALibrary.shared
    @ObservedObject private var sheets = LibraryStoreSheets.shared
    @Environment(\.scenePhase) private var scenePhase

    @ViewBuilder func body(content: Content) -> some View {
        if attached {
            content
            // The library reappears after every session: downloads continue then.
            .onAppear { if EALibrary.enabled { ea.start(); ea.reconcileSession() } }
            .onChange(of: scenePhase) { _, phase in if phase == .active && EALibrary.enabled { ea.reconcileSession() } }
            .sheet(item: $sheets.eaGame) { selection in
                EAGameSheet(offerID: selection.id) { entry in
                    // Let the download sheet finish dismissing before presenting the details page.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { open(entry) }
                }
            }
            .sheet(isPresented: $sheets.eaSignIn) { EASignInView() }
            .alert("EA app", isPresented: Binding(get: { ea.error != nil }, set: { if !$0 { ea.error = nil } })) {
                Button("OK", role: .cancel) { ea.error = nil }
            } message: { Text(ea.error ?? "") }
        } else {
            content
        }
    }
}

/// The signed-out section's invitation to sign in.
struct EASignInCard: View {
    var signIn: () -> Void
    var body: some View {
        Button(action: signIn) {
            HStack(spacing: 14) {
                Image(systemName: "person.crop.circle.badge.plus").font(.system(size: 30)).foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("登录 EA").font(.headline)
                    Text("在这里查看你的 EA app 游戏，无需 EA app 即可安装。")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }.padding(14)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
        }.buttonStyle(.plain)
    }
}

/// A game's artwork: the library entry's cover once installed, else EA's.
struct EAGameArtwork: View {
    let item: EAItem
    @ObservedObject private var library = LibraryModel.shared
    var body: some View {
        if let entry = library.entries.first(where: { $0.eaOfferID == item.id }), entry.coverFile != nil {
            LibraryArtwork(entry: entry)
        } else {
            GeometryReader { geometry in
                ZStack {
                    Color(uiColor: .secondarySystemFill)
                    Image(systemName: "gamecontroller.fill").font(.largeTitle).foregroundStyle(.secondary)
                    AsyncImage(url: item.cover) { image in
                        image.resizable().scaledToFill().frame(width: geometry.size.width, height: geometry.size.height).clipped()
                    } placeholder: { Color.clear }
                }.frame(width: geometry.size.width, height: geometry.size.height).clipped()
            }.accessibilityHidden(true)
        }
    }
}

struct EAGameCell: View {
    let item: EAItem
    var list = false
    var dense = false
    @ObservedObject private var ea = EALibrary.shared
    @ObservedObject private var library = LibraryModel.shared

    var body: some View {
        let download = ea.downloads[item.id]
        let entry = library.entries.first { $0.eaOfferID == item.id }
        Group {
            if list && dense {
                HStack(spacing: 10) {
                    EAGameArtwork(item: item).frame(width: 28, height: 42).clipShape(RoundedRectangle(cornerRadius: 5))
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer(minLength: 6)
                    pills(download, entry).fixedSize()
                }.padding(.horizontal, 8).padding(.vertical, 5)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            } else if list {
                HStack(spacing: 14) {
                    EAGameArtwork(item: item).frame(width: 48, height: 72)
                        .overlay { overlay(download) }.clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 8) {
                        Text(item.title).font(.headline).lineLimit(2)
                        if let download { EADownloadStatus(download: download) } else { pills(nil, entry) }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }.padding(10).background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    EAGameArtwork(item: item).aspectRatio(2.0 / 3.0, contentMode: .fit)
                        .overlay { overlay(download) }
                        .overlay { if item.installed == nil && download == nil { notDownloaded } }
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(2)
                    pills(download, entry)
                }.padding(4)
            }
        }
        .foregroundStyle(.primary)
        .accessibilityElement(children: .combine)
        .task(id: entry?.id, priority: .utility) { if let id = entry?.id { await library.refreshMetadata(id) } }
    }

    @ViewBuilder private func pills(_ download: EALibrary.Download?, _ entry: LibraryEntry?) -> some View {
        if let download {
            badge(state(download))
        } else if item.installed != nil, let entry {
            LibraryBadges(entry: entry, note: ea.updateAvailable(item.id) ? "可更新" : nil).foregroundStyle(.secondary)
        } else if item.installed == nil {
            badge(item.owned?.downloadable == false ? "无法下载" : "Not installed")
        }
    }

    private func state(_ download: EALibrary.Download) -> String {
        switch download.state {
        case .queued: return "等待中"
        case .active: return download.progress.phase == .verifying ? "正在检查文件" : "正在下载 \(Int(download.progress.fraction * 100))%"
        case .paused: return "已暂停"
        case .failed: return "下载失败"
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text).font(.caption2.weight(.medium)).lineLimit(1)
            .padding(.horizontal, 5).padding(.vertical, 4)
            .background(.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 6))
            .foregroundStyle(.secondary)
    }

    private var notDownloaded: some View {
        ZStack {
            Color.black.opacity(0.4)
            Image(systemName: "icloud.and.arrow.down").font(.largeTitle.weight(.medium)).foregroundStyle(.white.opacity(0.5))
        }
    }

    @ViewBuilder private func overlay(_ download: EALibrary.Download?) -> some View {
        if let download {
            ZStack {
                Color.black.opacity(0.45)
                switch download.state {
                case .active: ProgressView(value: download.progress.fraction).progressViewStyle(.circular).tint(.white)
                case .queued: Image(systemName: "clock").font(.title2).foregroundStyle(.white)
                case .paused: Image(systemName: "pause.circle.fill").font(.title).foregroundStyle(.white)
                case .failed: Image(systemName: "exclamationmark.triangle.fill").font(.title2).foregroundStyle(.yellow)
                }
            }
        }
    }
}

private func eaBytes(_ bytes: UInt64) -> String {
    ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
}

/// Progress, speed and the state of one download.
struct EADownloadStatus: View {
    let download: EALibrary.Download
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ProgressView(value: download.progress.fraction)
            Text(caption).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
    private var caption: String {
        let p = download.progress
        switch download.state {
        case .queued: return "正在等待另一个 EA 下载完成…"
        case .paused: return p.totalBytes > 0 ? "已暂停，进度 \(Int(p.fraction * 100))%" : "已暂停"
        case .failed(let message): return message
        case .active:
            switch p.phase {
            case .preparing: return p.step.map { $0 + "…" } ?? "正在准备下载…"
            case .verifying: return "正在检查已安装的文件… \(Int(p.fraction * 100))%"
            case .finishing: return "Finishing…"
            case .downloading:
                var parts = ["\(Int(p.fraction * 100))%", "\(eaBytes(p.doneBytes)) / \(eaBytes(p.totalBytes))"]
                if p.bytesPerSecond > 0 {
                    parts.append("\(eaBytes(UInt64(p.bytesPerSecond)))/s")
                    let left = Double(p.totalBytes - min(p.doneBytes, p.totalBytes)) / p.bytesPerSecond
                    if left.isFinite, left > 60 { parts.append("约剩 \(Int(left / 60) + 1) 分钟") }
                }
                return parts.joined(separator: " · ")
            }
        }
    }
}

// MARK: - Download sheet

struct EAGameSheet: View {
    let offerID: String
    /// Opens the installed game's Game details page (after this sheet closes).
    var open: (LibraryEntry) -> Void
    @ObservedObject private var ea = EALibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var freeSpace: Int64?
    @State private var confirmCancel = false

    var body: some View {
        let item = EAGamesRules.items(ea, search: "").first { $0.id == offerID }
        NavigationStack {
            Form {
                if let item {
                    Section {
                        HStack(spacing: 20) {
                            EAGameArtwork(item: item).frame(width: 120, height: 180).clipShape(RoundedRectangle(cornerRadius: 14))
                            VStack(alignment: .leading, spacing: 12) {
                                Text(item.title).font(.title2.bold())
                                primaryAction(item)
                            }
                        }.padding(.vertical, 24)
                    }
                    if let download = ea.downloads[offerID] {
                        Section("Download") {
                            EADownloadStatus(download: download)
                            Button("Cancel download", role: .destructive) { confirmCancel = true }
                            if case .failed = download.state {
                                Text("Finished files are kept. Try again to continue where it stopped.")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Section {
                        if item.installed == nil {
                            switch ea.sizes[offerID] {
                            case .known(let download, let install):
                                if download > 0 { LabeledContent("Download size", value: "约 " + ByteCountFormatter.string(fromByteCount: download, countStyle: .file)) }
                                if install > 0 { LabeledContent("Size on this device", value: "约 " + ByteCountFormatter.string(fromByteCount: install, countStyle: .file)) }
                            case .unavailable(let reason):
                                Text(reason).font(.caption).foregroundStyle(.secondary)
                            case nil:
                                if ea.signedIn { LabeledContent("Download size") { ProgressView() } }
                            }
                        }
                        if let freeSpace { LabeledContent("Free space on this device", value: ByteCountFormatter.string(fromByteCount: freeSpace, countStyle: .file)) }
                        Text("游戏将使用你的账户直接从 EA 下载到 C:\\Program Files\\EA Games。下载时请保持 Madeira 处于打开状态：iOS 只允许在后台运行很短时间，之后下载会暂停，回到 App 时再继续。游戏运行期间下载也会暂停。带有 EA 反作弊的游戏（Battlefield 2042 及之后的作品、EA SPORTS FC）无法在 Madeira 中运行。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                } else {
                    ContentUnavailableView("Game unavailable", systemImage: "questionmark.square.dashed",
                                           description: Text("请刷新你的 EA 游戏库后重试。"))
                }
            }
            .navigationTitle("EA app").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task(id: ea.downloads[offerID]?.state) {
                freeSpace = EADownloader.freeSpace(at: URL.documentsDirectory)
            }
            .task(id: offerID) { await ea.loadSize(offerID) }
            .confirmationDialog(ea.installed[offerID] == nil ? "Cancel this download? Downloaded files are deleted." : "要停止此下载吗？",
                                isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Cancel download", role: .destructive) { ea.cancel(offerID) }
                Button("Keep downloading", role: .cancel) {}
            }
        }
    }

    @ViewBuilder private func primaryAction(_ item: EAItem) -> some View {
        if let download = ea.downloads[offerID] {
            switch download.state {
            case .active, .queued:
                Button { ea.pause(offerID) } label: { steamActionLabel("暂停", symbol: "pause.fill") }.buttonStyle(.bordered)
            case .paused:
                Button { ea.install(offerID) } label: { steamActionLabel("继续", symbol: "arrow.down.circle.fill") }.buttonStyle(.borderedProminent)
            case .failed:
                Button { ea.install(offerID) } label: { steamActionLabel("Try again", symbol: "arrow.clockwise") }.buttonStyle(.borderedProminent)
            }
        } else if let installed = item.installed {
            Button {
                let entry = LibraryModel.shared.eaEntry(installed)
                dismiss(); open(entry)
            } label: {
                HStack(spacing: 10) { Image(systemName: "play.fill"); Text("Open").fontWeight(.semibold) }.frame(minWidth: 100, minHeight: 30)
            }.buttonStyle(.borderedProminent)
        } else if let owned = item.owned {
            Button { ea.install(offerID) } label: {
                steamActionLabel(ea.hasPartialDownload(offerID) ? "Resume download" : "安装", symbol: "arrow.down.circle.fill")
            }.buttonStyle(.borderedProminent).disabled(!ea.signedIn || !owned.downloadable)
        }
    }
}

// MARK: - Game details

/// The EA section of an EA game's Game details page.
struct EAEntrySection: View {
    @Binding var entry: LibraryEntry
    /// The game was uninstalled: the page closes without saving.
    var uninstalled: () -> Void
    @ObservedObject private var ea = EALibrary.shared
    @State private var confirmUninstall = false

    var body: some View {
        let id = entry.eaOfferID ?? ""
        let record = ea.installed[id]
        let download = ea.downloads[id]
        Section {
            if !ea.signedIn {
                Text("请在「设置 › EA app」中登录 EA，才能玩或更新此游戏。EA 游戏需要登录才能启动。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let download {
                EADownloadStatus(download: download)
                switch download.state {
                case .active, .queued: Button("Pause download") { ea.pause(id) }
                case .paused, .failed: Button("Resume download") { ea.install(id) }
                }
            } else if ea.updateAvailable(id) {
                Button { ea.install(id) } label: { Label("Update available — download", systemImage: "arrow.down.circle") }
                    .disabled(!ea.signedIn)
            }
            if download == nil, record != nil {
                Button { ea.repair(id) } label: { Label("Repair installed files", systemImage: "arrow.triangle.2.circlepath") }
                    .disabled(!ea.signedIn)
                Text("将每个已安装的文件与 EA 当前版本进行比对，并下载缺失或已更改的内容。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let record {
                LabeledContent("Version", value: record.version.isEmpty ? record.buildID : record.version)
                if !record.contentID.isEmpty { LabeledContent("内容 ID", value: record.contentID) }
            }
            LabeledContent("商品 ID", value: id)
            if record != nil, download == nil {
                Button("Uninstall", role: .destructive) { confirmUninstall = true }
            }
        } header: {
            Text("EA app")
        } footer: {
            Text("Madeira 会像 EA app 一样启动游戏：为你的账户获取游戏许可证，并在游戏运行期间代替 EA app 的本地服务。Madeira 中没有 EA app，因此好友、游戏内覆盖界面和云存档均不可用。")
        }
        .task(id: id) { await ea.checkForUpdate(id) }
        .confirmationDialog("要卸载 \(entry.title) 吗？其下载的文件将从本设备删除，存放在其他位置的存档会保留。",
                            isPresented: $confirmUninstall, titleVisibility: .visible) {
            Button("Uninstall", role: .destructive) {
                ea.uninstall(id)
                uninstalled()
            }
        }
    }
}

// MARK: - Settings

struct EASettingsSection: View {
    let open: (SettingsSheet) -> Void
    @ObservedObject private var ea = EALibrary.shared
    @State private var confirmSignOut = false

    var body: some View {
        Section {
            if ea.signedIn {
                LabeledContent("Signed in as", value: ea.accountName ?? "EA 账户")
                Button("退出 EA 登录", role: .destructive) { confirmSignOut = true }
            } else {
                Button { open(.eaSignIn) } label: { Label("登录 EA", systemImage: "person.crop.circle.badge.plus") }
            }
        } header: {
            Text("EA app")
        } footer: {
            Text("Madeira 会在本设备的钥匙串中保存一个 EA 登录令牌，仅限本设备使用。退出登录会将其删除；已安装的游戏会保留，但需要登录才能启动。")
        }
        .onAppear { ea.start() }
        .confirmationDialog("要退出 EA 登录吗？", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { ea.signOut() }
        }
    }
}

// MARK: - Sign-in

/// EA's own login page in a web view. When the login finishes, EA sends the page
/// to the EA app's private address (qrc:///html/login_successful.html) with a
/// one-use code; Madeira stops that navigation, reads the code and signs in. That
/// address can also be pasted, for logins the web view cannot complete.
struct EASignInView: View {
    @ObservedObject private var ea = EALibrary.shared
    @Environment(\.dismiss) private var dismiss
    @State private var busy = false
    @State private var failure: String?
    @State private var pasting = false
    @State private var pasted = ""
    @State private var reload = 0

    var body: some View {
        NavigationStack {
            Group {
                if ea.signedIn {
                    Form {
                        LabeledContent("Signed in as", value: ea.accountName ?? "EA 账户")
                        Button("Sign out", role: .destructive) { ea.signOut() }
                    }
                } else {
                    EALoginWebView(reload: reload) { code in submit(code) }
                        .ignoresSafeArea(edges: .bottom)
                        .overlay {
                            if busy {
                                ProgressView("Signing in…").padding(20)
                                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
                            }
                        }
                }
            }
            .navigationTitle("EA app").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                if !ea.signedIn {
                    ToolbarItem(placement: .primaryAction) {
                        Menu {
                            Button("Paste the sign-in address", systemImage: "doc.on.clipboard") { pasted = ""; pasting = true }
                            Button("Reload", systemImage: "arrow.clockwise") { reload += 1 }
                        } label: { Label("More", systemImage: "ellipsis.circle") }
                    }
                }
            }
            .alert("Sign in with an address", isPresented: $pasting) {
                TextField("qrc:///html/login_successful.html?code=…", text: $pasted).autocorrectionDisabled().textInputAutocapitalization(.never)
                Button("Sign in") { submit(pasted) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("如果页面显示一个以 login_successful.html 结尾并带有验证码的地址，请复制完整地址并粘贴到这里。")
            }
            .alert("EA app", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
                Button("OK", role: .cancel) { failure = nil; reload += 1 }
            } message: { Text(failure ?? "") }
        }
    }

    private func submit(_ text: String) {
        guard !busy else { return }
        guard let code = EAAPI.authorizationCode(in: text) else {
            failure = "这不是 EA 登录地址。请复制你登录 EA 后打开的页面地址。"
            return
        }
        busy = true
        Task {
            do {
                try await ea.signIn(code: code)
                busy = false
                dismiss()
            } catch {
                busy = false
                failure = error.localizedDescription
            }
        }
    }
}

/// WKWebView with EA's login page, in a private (non-persistent) data store. The
/// navigation to the EA app's private end-of-login address is stopped and handed on.
struct EALoginWebView: UIViewRepresentable {
    var reload: Int
    var onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.load(URLRequest(url: EALibrary.shared.loginURL()))
        context.coordinator.loadedReload = reload
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        context.coordinator.onCode = onCode
        if context.coordinator.loadedReload != reload {
            context.coordinator.loadedReload = reload
            context.coordinator.delivered = false
            view.load(URLRequest(url: EALibrary.shared.loginURL()))
        }
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        var onCode: (String) -> Void
        var loadedReload = 0
        var delivered = false
        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            if let url = navigationAction.request.url, EAAPI.isRedirectPage(url) {
                decisionHandler(.cancel)
                deliver(url)
                return
            }
            decisionHandler(.allow)
        }

        /// The private scheme could not load (the web view has no handler for it): its address has the code.
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            if let url = (error as NSError).userInfo[NSURLErrorFailingURLErrorKey] as? URL, EAAPI.isRedirectPage(url) { deliver(url) }
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let url = webView.url, EAAPI.isRedirectPage(url) { deliver(url) }
        }

        private func deliver(_ url: URL) {
            guard !delivered, EAAPI.authorizationCode(in: url.absoluteString) != nil else { return }
            delivered = true
            onCode(url.absoluteString)
        }

        /// Links that open a new window load in this one.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }
    }
}
