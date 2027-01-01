import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct RootView: View {
    @StateObject private var store = AdminStore()
    @StateObject private var cardKeys = CardKeyStore()
    @StateObject private var lock = AppLock()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            TabView {
                DeviceRoot(store: store, lock: lock)
                    .tabItem {
                        Label("设备名单", systemImage: "person.text.rectangle")
                    }

                CardKeyView(store: cardKeys, lock: lock)
                    .tabItem {
                        Label("生成卡密", systemImage: "key.fill")
                    }
            }
            .environmentObject(lock)

            if lock.locked {
                LockScreenView(lock: lock)
                    .zIndex(10)
            }
        }
        .animation(.easeInOut(duration: 0.18), value: lock.locked)
        .task { lock.bootstrap() }
        .onChange(of: scenePhase) { phase in
            if phase == .background { lock.lockIfNeeded() }
        }
    }
}

/// 名单这一页：没填令牌先显示填令牌，填了就显示名单
private struct DeviceRoot: View {
    @ObservedObject var store: AdminStore
    @ObservedObject var lock: AppLock

    var body: some View {
        if store.token.isEmpty {
            TokenView(store: store)
        } else {
            DeviceListView(store: store, lock: lock)
        }
    }
}

// MARK: - 首次填令牌

struct TokenView: View {
    @ObservedObject var store: AdminStore
    @State private var input = ""
    @State private var showHelp = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    Image(systemName: "key.shield.fill")
                        .font(.system(size: 46))
                        .foregroundStyle(Color.accentColor)
                        .padding(.top, 34)

                    Text("随身听授权")
                        .font(.system(size: 22, weight: .semibold))

                    Text("这里管随身听的设备名单。\n第一次用要先填一个 Cloudflare 令牌，令牌只存在这台手机里。")
                        .font(.system(size: 13))
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 26)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Cloudflare API 令牌")
                            .font(.system(size: 12))
                            .foregroundStyle(Color.secondary)

                        SecureField("粘在这里", text: $input)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(.system(size: 13, design: .monospaced))
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(Color(.secondarySystemGroupedBackground))
                            )
                    }
                    .padding(.horizontal, 24)
                    .padding(.top, 6)

                    Button {
                        Task {
                            if await store.signIn(with: input) { input = "" }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if store.loading {
                                ProgressView().controlSize(.small).tint(.white)
                            }
                            Text(store.loading ? "正在验证…" : "验证并进入")
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(input.isEmpty ? Color.accentColor.opacity(0.4) : Color.accentColor)
                        )
                        .foregroundStyle(Color.white)
                    }
                    .buttonStyle(.plain)
                    .disabled(store.loading || input.isEmpty)
                    .padding(.horizontal, 24)

                    Button {
                        showHelp = true
                    } label: {
                        Text("令牌怎么弄？")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.accentColor)
                    }

                    if let error = store.errorMessage {
                        VStack(spacing: 8) {
                            Text(error)
                                .font(.system(size: 12))
                                .foregroundStyle(Color.red)
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                            Button {
                                UIPasteboard.general.string = error
                                store.showToast("错误详情已复制")
                            } label: {
                                Text("复制错误详情")
                                    .font(.system(size: 12))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                        .padding(12)
                        .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                        .padding(.horizontal, 24)
                    }

                    Spacer(minLength: 20)
                }
            }
            .background(Color(.systemGroupedBackground))
            .sheet(isPresented: $showHelp) { TokenHelpView() }
        }
    }
}

struct TokenHelpView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    step(1, "电脑或手机打开 dash.cloudflare.com，登录")
                    step(2, "右上角头像 → 我的个人资料（My Profile）→ API 令牌")
                    step(3, "点「创建令牌」→ 选「编辑 Cloudflare Workers」这个模板")
                    step(4, "权限那一栏只保留 Workers Scripts 的「编辑」，其它都删掉")
                    step(5, "点「继续以显示摘要」→「创建令牌」")
                    step(6, "把显示出来的那串令牌复制，粘到 App 里")

                    Divider().padding(.vertical, 4)

                    Text("这个令牌只能改你的 Worker，碰不到域名和账单。如果哪天不想用了，回同一个页面点删除就失效。")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .padding(20)
            }
            .navigationTitle("令牌怎么弄")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("知道了") { dismiss() }
                }
            }
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Color.white)
                .frame(width: 20, height: 20)
                .background(Circle().fill(Color.accentColor))
            Text(text)
                .font(.system(size: 13))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - 名单

struct DeviceListView: View {
    @ObservedObject var store: AdminStore
    @ObservedObject var lock: AppLock
    @State private var showLockSettings = false
    @State private var editingEntry: LicenseEntry?
    @State private var adding = false
    @State private var confirmSignOut = false
    @State private var confirmDiscard = false
    @State private var showImporter = false
    @State private var showBackups = false
    @State private var showExport = false
    @State private var pendingRestore: BackupPayload?

    private var errorBinding: Binding<Bool> {
        Binding(
            get: { store.errorMessage != nil },
            set: { if !$0 { store.errorMessage = nil } }
        )
    }

    var body: some View {
        NavigationStack {
            List {
                if store.dirty {
                    Section {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .foregroundStyle(Color.orange)
                            Text("改动还没保存 · 点右上角「保存」")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Color.orange)
                        }
                        .padding(.vertical, 4)
                    }
                }

                Section {
                    if store.entries.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(store.loading ? "正在读取…" : "名单里还没有设备")
                                .font(.system(size: 14))
                            Text("点右上角 + 把设备码加进来")
                                .font(.system(size: 12))
                                .foregroundStyle(Color.secondary)
                            if !store.loading {
                                Text(store.rawWhitelist.isEmpty
                                     ? "云端 WHITELIST 现在是空的"
                                     : "云端 WHITELIST 原文：\(String(store.rawWhitelist.prefix(80)))")
                                    .font(.system(size: 11))
                                    .foregroundStyle(Color.secondary)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 6)
                    } else {
                        ForEach(store.sortedEntries) { entry in
                            Button {
                                editingEntry = entry
                            } label: {
                                rowView(entry)
                            }
                            .buttonStyle(.plain)
                            .listRowBackground(store.highlightCode == entry.code
                                               ? Color.orange.opacity(0.18)
                                               : nil)
                            .contextMenu {
                                Button {
                                    store.togglePin(entry.code)
                                    store.showToast(store.meta(for: entry.code).pinned ? "已置顶" : "已取消置顶")
                                } label: {
                                    Label(store.meta(for: entry.code).pinned ? "取消置顶" : "置顶",
                                          systemImage: store.meta(for: entry.code).pinned ? "pin.slash" : "pin")
                                }
                                Button {
                                    UIPasteboard.general.string = entry.code
                                    store.showToast("设备码已复制")
                                } label: {
                                    Label("复制设备码", systemImage: "doc.on.doc")
                                }
                                Button {
                                    editingEntry = entry
                                } label: {
                                    Label("改到期日", systemImage: "calendar")
                                }
                                Button(role: .destructive) {
                                    store.remove(entry.code)
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    HStack {
                        Text("设备（\(store.entries.count) 台）")
                        Spacer()
                        Text(store.sortMode.title)
                            .font(.system(size: 11))
                            .foregroundStyle(Color.secondary)
                    }
                } footer: {
                    if let synced = store.lastSynced {
                        Text("上次同步：\(synced.formatted(date: .omitted, time: .shortened))　长按一行可以置顶")
                    } else {
                        Text("长按一行可以置顶")
                    }
                }

            }
            .listStyle(.insetGrouped)
            .navigationTitle("授权管理")
            .navigationBarTitleDisplayMode(.inline)
            .task { await store.start() }
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        adding = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(store.saving ? "保存中…" : "保存") {
                        Task { await store.save() }
                    }
                    .fontWeight(store.dirty ? .semibold : .regular)
                    .disabled(!store.dirty || store.saving)
                }
                ToolbarItem(placement: .navigationBarLeading) {
                    Menu {
                        Button {
                            if store.dirty {
                                confirmDiscard = true
                            } else {
                                Task { await store.reload() }
                            }
                        } label: {
                            Label("刷新名单", systemImage: "arrow.clockwise")
                        }

                        Menu {
                            ForEach(SortMode.allCases) { mode in
                                Button {
                                    store.sortMode = mode
                                } label: {
                                    if store.sortMode == mode {
                                        Label(mode.title, systemImage: "checkmark")
                                    } else {
                                        Text(mode.title)
                                    }
                                }
                            }
                        } label: {
                            Label("排序：\(store.sortMode.title)", systemImage: "arrow.up.arrow.down")
                        }

                        Divider()

                        Button {
                            if store.exportBackup() != nil {
                                showExport = true
                            }
                        } label: {
                            Label("立即备份", systemImage: "square.and.arrow.up")
                        }

                        Button {
                            showImporter = true
                        } label: {
                            Label("从备份恢复…", systemImage: "arrow.down.doc")
                        }

                        Button {
                            showBackups = true
                        } label: {
                            Label("备份记录（\(BackupStore.allFiles().count) 份）", systemImage: "clock.arrow.circlepath")
                        }

                        Menu {
                            ForEach(AutoBackupMode.allCases) { mode in
                                Button {
                                    store.autoBackupMode = mode
                                } label: {
                                    if store.autoBackupMode == mode {
                                        Label(mode.title, systemImage: "checkmark")
                                    } else {
                                        Text(mode.title)
                                    }
                                }
                            }
                        } label: {
                            Label("自动备份：\(store.autoBackupMode.title)", systemImage: "timer")
                        }

                        Divider()

                        Button {
                            showLockSettings = true
                        } label: {
                            Label(lock.enabled ? "App 锁：已开" : "App 锁：关着", systemImage: lock.enabled ? "lock.fill" : "lock.open")
                        }

                        Divider()

                        Button(role: .destructive) {
                            confirmSignOut = true
                        } label: {
                            Label("退出并清除令牌", systemImage: "rectangle.portrait.and.arrow.right")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .refreshable {
                if store.dirty {
                    confirmDiscard = true
                    return
                }
                await store.reload()
            }
            .overlay(alignment: .bottom) {
                if let toast = store.toast {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Capsule().fill(Color.black.opacity(0.78)))
                        .padding(.bottom, 22)
                        .transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.2), value: store.toast)
            .overlay {
                if store.loading && store.entries.isEmpty {
                    ProgressView("正在读取…").padding(20)
                }
            }
            .sheet(isPresented: $adding) {
                EntryEditorView(store: store, original: nil)
            }
            .sheet(item: $editingEntry) { entry in
                EntryEditorView(store: store, original: entry)
            }
            .sheet(isPresented: $showBackups) {
                BackupListView(store: store)
            }
            .sheet(isPresented: $showLockSettings) {
                LockSettingsView(lock: lock)
            }
            .sheet(isPresented: $showExport) {
                if let url = store.exportURL {
                    ExportView(url: url)
                }
            }
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.json],
                          allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls):
                    guard let url = urls.first else { return }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let payload = try BackupStore.load(from: url)
                        pendingRestore = payload
                    } catch {
                        store.errorMessage = "这个文件读不出来，可能不是本 App 的备份文件"
                    }
                case .failure:
                    store.errorMessage = "没选到文件"
                }
            }
            .alert("出错了", isPresented: errorBinding) {
                Button("好", role: .cancel) { store.errorMessage = nil }
            } message: {
                Text(store.errorMessage ?? "")
            }
            .alert("用这份备份覆盖现在的名单？", isPresented: Binding(
                get: { pendingRestore != nil },
                set: { if !$0 { pendingRestore = nil } }
            )) {
                Button("取消", role: .cancel) { pendingRestore = nil }
                Button("覆盖并上传", role: .destructive) {
                    if let payload = pendingRestore {
                        pendingRestore = nil
                        Task { await store.restore(payload) }
                    }
                }
            } message: {
                Text("备份里有 \(pendingRestore?.entries.count ?? 0) 台设备，恢复后云端名单也会一起变。")
            }
            .alert("改动还没保存", isPresented: $confirmDiscard) {
                Button("继续改", role: .cancel) {}
                Button("放弃改动并刷新", role: .destructive) {
                    Task { await store.reload() }
                }
            } message: {
                Text("刷新会把云端名单重新读一遍，刚才的改动会丢掉。")
            }
            .alert("退出管理", isPresented: $confirmSignOut) {
                Button("取消", role: .cancel) {}
                Button("退出", role: .destructive) { store.signOut() }
            } message: {
                Text("会把这台手机里存的令牌删掉，下次要重新填。名单和备份不受影响。")
            }
        }
    }

    private func rowView(_ entry: LicenseEntry) -> some View {
        let meta = store.meta(for: entry.code)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    if meta.pinned {
                        Image(systemName: "pin.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Color.orange)
                    }
                    if !entry.note.isEmpty {
                        Text(entry.note)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Color.primary)
                    }
                }
                Text(entry.code)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                HStack(spacing: 8) {
                    Text(entry.expiryText)
                        .font(.system(size: 11))
                        .foregroundStyle(statusColor(entry))
                    Text(meta.summaryText)
                        .font(.system(size: 11))
                        .foregroundStyle(Color.secondary)
                }
            }

            Spacer(minLength: 6)

            Text(badgeText(entry))
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(statusColor(entry))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    Capsule().fill(statusColor(entry).opacity(0.12))
                )
        }
        .padding(.vertical, 3)
        .contentShape(Rectangle())
    }

    private func statusColor(_ entry: LicenseEntry) -> Color {
        if entry.isPermanent { return .green }
        guard let days = entry.daysLeft else { return .green }
        if days < 0 { return .red }
        if days <= 7 { return .orange }
        return .secondary
    }

    private func badgeText(_ entry: LicenseEntry) -> String {
        if entry.isPermanent { return "永久" }
        guard let days = entry.daysLeft else { return "永久" }
        if days < 0 { return "已过期" }
        if days == 0 { return "今天到期" }
        return "\(days) 天"
    }
}

// MARK: - App 锁设置

struct LockSettingsView: View {
    @ObservedObject var lock: AppLock
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                AppLockSection(lock: lock)
            }
            .navigationTitle("App 锁")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 分享导出

struct ExportView: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "doc.badge.arrow.up")
                    .font(.system(size: 40))
                    .foregroundStyle(Color.accentColor)
                Text("备份已经存到手机里了")
                    .font(.system(size: 16, weight: .semibold))
                Text(url.lastPathComponent)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 20)
                Text("想存到别的 App（文件、微信、网盘）就点下面的分享。不分享也行，App 里一直留着这份。")
                    .font(.system(size: 12))
                    .foregroundStyle(Color.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 24)

                ShareLink(item: url) {
                    Text("分享备份文件")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(Color.accentColor)
                        )
                        .foregroundStyle(Color.white)
                }
                .padding(.horizontal, 24)
            }
            .navigationTitle("备份")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 备份记录

struct BackupListView: View {
    @ObservedObject var store: AdminStore
    @Environment(\.dismiss) private var dismiss
    @State private var files: [URL] = []
    @State private var pendingRestore: (URL, BackupPayload)?
    @State private var shareItem: ShareItem?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if files.isEmpty {
                        Text("还没有备份。点左上角菜单里的「立即备份」立马存一份。")
                            .font(.system(size: 13))
                            .foregroundStyle(Color.secondary)
                    } else {
                        ForEach(files, id: \.self) { url in
                            Button {
                                if let payload = try? BackupStore.load(from: url) {
                                    pendingRestore = (url, payload)
                                } else {
                                    store.errorMessage = "这份备份读不出来"
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(url.deletingPathExtension().lastPathComponent)
                                        .font(.system(size: 13, weight: .medium))
                                        .foregroundStyle(Color.primary)
                                    Text(fileDetail(url))
                                        .font(.system(size: 11))
                                        .foregroundStyle(Color.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .contextMenu {
                                Button {
                                    shareItem = ShareItem(url: url)
                                } label: {
                                    Label("分享", systemImage: "square.and.arrow.up")
                                }
                                Button(role: .destructive) {
                                    BackupStore.delete(url)
                                    reload()
                                } label: {
                                    Label("删除这份", systemImage: "trash")
                                }
                            }
                        }
                    }
                } header: {
                    Text("手机里的备份（最多留 20 份）")
                } footer: {
                    Text("点一份可以恢复到那时候的名单，恢复后会自动上传云端。")
                }
            }
            .listStyle(.insetGrouped)
            .navigationTitle("备份记录")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear(perform: reload)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(item: $shareItem) { item in
                ExportView(url: item.url)
            }
            .alert("恢复这份备份？", isPresented: Binding(
                get: { pendingRestore != nil },
                set: { if !$0 { pendingRestore = nil } }
            )) {
                Button("取消", role: .cancel) { pendingRestore = nil }
                Button("恢复并上传", role: .destructive) {
                    if let item = pendingRestore {
                        pendingRestore = nil
                        Task {
                            await store.restore(item.1)
                            dismiss()
                        }
                    }
                }
            } message: {
                Text("会用这份备份覆盖当前名单，云端也会跟着变。")
            }
        }
    }

    private func reload() {
        files = BackupStore.allFiles()
    }

    private func fileDetail(_ url: URL) -> String {
        guard let payload = try? BackupStore.load(from: url) else { return "读不出来" }
        let day = payload.exportedAt.formatted(date: .numeric, time: .shortened)
        return "\(day) · \(payload.entries.count) 台设备"
    }
}

struct ShareItem: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

// MARK: - 添加 / 修改

struct EntryEditorView: View {
    @ObservedObject var store: AdminStore
    let original: LicenseEntry?

    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var note = ""
    @State private var mode = 0
    @State private var customDate = Date()
    @State private var loaded = false

    private let modeTitles = ["永久", "1 个月", "3 个月", "6 个月", "1 年", "自定义"]

    private var isEditing: Bool { original != nil }

    private var trimmedCode: String {
        code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var duplicate: Bool {
        !isEditing && store.isDuplicate(trimmedCode)
    }

    private var history: DeviceMeta? {
        store.history(of: trimmedCode)
    }

    private var canSubmit: Bool {
        trimmedCode.count >= 6 && !duplicate
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    if isEditing {
                        Text(original?.code ?? "")
                            .font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(Color.secondary)
                    } else {
                        TextField("粘贴设备码", text: $code)
                            .font(.system(size: 13, design: .monospaced))
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()

                        if !trimmedCode.isEmpty {
                            historyLine
                        }
                    }

                    TextField("备注（只有你看得到，比如「小李的手机」）", text: $note)
                        .font(.system(size: 13))
                } header: {
                    Text(isEditing ? "设备" : "新设备")
                } footer: {
                    if duplicate {
                        Text("这个设备码已经在名单里了，不能重复添加。返回列表能看到是哪一台（会闪橙色）。")
                            .foregroundStyle(Color.red)
                    }
                }

                Section {
                    Picker("有效期", selection: $mode) {
                        ForEach(0..<modeTitles.count, id: \.self) { index in
                            Text(modeTitles[index]).tag(index)
                        }
                    }
                    .pickerStyle(.menu)

                    if mode == 5 {
                        DatePicker("到期日", selection: $customDate, displayedComponents: .date)
                            .environment(\.locale, Locale(identifier: "zh_CN"))
                    }

                    Text(previewText)
                        .font(.system(size: 12))
                        .foregroundStyle(Color.secondary)
                } header: {
                    Text("到期时间")
                } footer: {
                    Text("点「确定」会直接上传，不用再点保存。到期后对方会在启动时被挡在授权页。")
                }
            }
            .navigationTitle(isEditing ? "修改设备" : "添加设备")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(store.saving ? "保存中…" : "确定") { submit() }
                        .disabled(!canSubmit || store.saving)
                }
            }
            .onAppear {
                guard !loaded else { return }
                loaded = true
                if let original {
                    code = original.code
                    note = store.note(for: original.code)
                    if let expiry = original.expiry, let date = DateHelpers.parse(expiry) {
                        customDate = date
                        mode = inferMode(for: date)
                    } else {
                        mode = 0
                    }
                } else {
                    mode = 0
                }
            }
        }
    }

    /// 输入框下面那行：这个码以前加过几次
    @ViewBuilder
    private var historyLine: some View {
        if duplicate {
            Label("已经在名单里了", systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.red)
        } else if let history {
            Label {
                Text("这个码以前加过 \(history.addCount) 次，\(history.renewText)")
            } icon: {
                Image(systemName: "clock.arrow.circlepath")
            }
            .font(.system(size: 12))
            .foregroundStyle(Color.orange)
        } else {
            Label("第一次添加这个码", systemImage: "checkmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(Color.green)
        }
    }

    private func inferMode(for date: Date) -> Int {
        let days = DateHelpers.daysBetweenTodayAnd(date)
        switch days {
        case 28...32: return 1
        case 85...95: return 2
        case 175...185: return 3
        case 360...370: return 4
        default: return 5
        }
    }

    private var previewText: String {
        switch mode {
        case 0:
            return "选了永久：这台以后不会被拦"
        case 1:
            return "到期日：\(DateHelpers.text(from: DateHelpers.adding(months: 1)))"
        case 2:
            return "到期日：\(DateHelpers.text(from: DateHelpers.adding(months: 3)))"
        case 3:
            return "到期日：\(DateHelpers.text(from: DateHelpers.adding(months: 6)))"
        case 4:
            return "到期日：\(DateHelpers.text(from: DateHelpers.adding(months: 12)))"
        default:
            return "到期日：\(DateHelpers.text(from: customDate))"
        }
    }

    private var expiryValue: String? {
        switch mode {
        case 0: return nil
        case 1: return DateHelpers.text(from: DateHelpers.adding(months: 1))
        case 2: return DateHelpers.text(from: DateHelpers.adding(months: 3))
        case 3: return DateHelpers.text(from: DateHelpers.adding(months: 6))
        case 4: return DateHelpers.text(from: DateHelpers.adding(months: 12))
        default: return DateHelpers.text(from: customDate)
        }
    }

    private func submit() {
        // 再查一次重复，防止刚才在别处加过
        if !isEditing, store.isDuplicate(trimmedCode) {
            store.flash(trimmedCode)
            store.showToast("这个设备码已经在名单里了")
            dismiss()
            return
        }
        let target = isEditing ? (original?.code ?? trimmedCode) : trimmedCode
        store.upsert(LicenseEntry(code: target, expiry: expiryValue))
        store.setNote(note, for: target)
        dismiss()
        // 点确定直接生效：自己在后台上传
        Task { await store.saveAfterEdit() }
    }
}
