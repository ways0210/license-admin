import Foundation
import SwiftUI

@MainActor
final class AdminStore: ObservableObject {
    @Published var token: String = KeychainStore.load() ?? ""
    @Published var entries: [LicenseEntry] = []
    @Published var loading = false
    @Published var saving = false
    @Published var errorMessage: String?
    @Published var toast: String?
    @Published var dirty = false
    @Published var lastSynced: Date?
    /// 云端 WHITELIST 的原文，空状态时给用户看一眼，方便判断是真空还是没解析出来
    @Published var rawWhitelist: String = ""

    // MARK: 本地记录

    /// 每台设备的本地档案：加过几次、续过几次、置不置顶
    @Published var metas: [String: DeviceMeta] = [:] {
        didSet { persistMetas() }
    }
    /// 列表排序
    @Published var sortMode: SortMode = .expiry {
        didSet { UserDefaults.standard.set(sortMode.rawValue, forKey: Self.sortKey) }
    }
    /// 刚提示过「重复」的那一条，界面高亮一下
    @Published var highlightCode: String?

    // MARK: 备份

    @Published var autoBackupMode: AutoBackupMode = .onOpen {
        didSet { UserDefaults.standard.set(autoBackupMode.rawValue, forKey: Self.backupModeKey) }
    }
    @Published var lastBackupAt: Date? {
        didSet { UserDefaults.standard.set(lastBackupAt, forKey: Self.lastBackupKey) }
    }
    @Published var lastBackupHash: String? {
        didSet { UserDefaults.standard.set(lastBackupHash, forKey: Self.lastHashKey) }
    }
    /// 要分享出去的备份文件
    @Published var exportURL: URL?

    private var snapshot: WorkerSnapshot?
    private let notesKey = "licenseadmin.notes"
    private let metasKey = "licenseadmin.metas.v1"
    private static let sortKey = "licenseadmin.sort"
    private static let backupModeKey = "licenseadmin.backupMode"
    private static let lastBackupKey = "licenseadmin.lastBackupAt"
    private static let lastHashKey = "licenseadmin.lastBackupHash"

    init() {
        if let raw = UserDefaults.standard.string(forKey: Self.sortKey),
           let mode = SortMode(rawValue: raw) {
            sortMode = mode
        }
        if let raw = UserDefaults.standard.string(forKey: Self.backupModeKey),
           let mode = AutoBackupMode(rawValue: raw) {
            autoBackupMode = mode
        }
        lastBackupAt = UserDefaults.standard.object(forKey: Self.lastBackupKey) as? Date
        lastBackupHash = UserDefaults.standard.string(forKey: Self.lastHashKey)
        metas = Self.loadMetas()
    }

    private static func loadMetas() -> [String: DeviceMeta] {
        guard let data = UserDefaults.standard.data(forKey: "licenseadmin.metas.v1"),
              let decoded = try? JSONDecoder().decode([String: DeviceMeta].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private func persistMetas() {
        guard let data = try? JSONEncoder().encode(metas) else { return }
        UserDefaults.standard.set(data, forKey: metasKey)
    }

    // MARK: - 备注（只在本机）

    private var storedNotes: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: notesKey) as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: notesKey) }
    }

    func note(for code: String) -> String {
        storedNotes[code] ?? ""
    }

    func setNote(_ note: String, for code: String) {
        var all = storedNotes
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            all.removeValue(forKey: code)
        } else {
            all[code] = trimmed
        }
        storedNotes = all
        if let index = entries.firstIndex(where: { $0.code == code }) {
            entries[index].note = trimmed
        }
    }

    // MARK: - 档案

    func meta(for code: String) -> DeviceMeta {
        metas[code.lowercased()] ?? DeviceMeta()
    }

    /// 这个码以前加过没有（包括已经被删掉的）
    func history(of code: String) -> DeviceMeta? {
        metas[code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()]
    }

    /// 是不是已经在当前名单里
    func isDuplicate(_ code: String) -> Bool {
        let key = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return entries.contains { $0.code.lowercased() == key }
    }

    func togglePin(_ code: String) {
        var meta = metas[code] ?? DeviceMeta()
        meta.pinned.toggle()
        metas[code] = meta
    }

    /// 排好序的列表：置顶的永远在最前
    var sortedEntries: [LicenseEntry] {
        let sorted: [LicenseEntry]
        switch sortMode {
        case .added:
            sorted = entries.sorted {
                let l = metas[$0.code]?.addedAt ?? .distantPast
                let r = metas[$1.code]?.addedAt ?? .distantPast
                if l == r { return $0.code < $1.code }
                return l > r
            }
        case .expiry:
            sorted = entries.sorted { lhs, rhs in
                let l = lhs.expiryDate ?? Date.distantFuture
                let r = rhs.expiryDate ?? Date.distantFuture
                if l == r { return lhs.code < rhs.code }
                return l < r
            }
        }
        let pinned = sorted.filter { metas[$0.code]?.pinned == true }
        let rest = sorted.filter { metas[$0.code]?.pinned != true }
        return pinned + rest
    }

    // MARK: - 令牌

    func signIn(with raw: String) async -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            errorMessage = "先把令牌粘进来"
            return false
        }
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            try await CloudflareClient(token: trimmed).verify()
            token = trimmed
            KeychainStore.save(trimmed)
            return true
        } catch {
            errorMessage = message(from: error)
            return false
        }
    }

    func signOut() {
        KeychainStore.clear()
        token = ""
        entries = []
        snapshot = nil
        dirty = false
        lastSynced = nil
    }

    // MARK: - 读

    func start() async {
        guard !token.isEmpty else { return }
        await reload()
        // 读完云端名单再考虑备份，不然备出来的是空名单
        autoBackupIfNeeded(because: .appOpen)
    }

    func reload() async {
        guard !token.isEmpty else { return }
        loading = true
        errorMessage = nil
        defer { loading = false }
        do {
            let client = CloudflareClient(token: token)
            let snap = try await client.loadSnapshot()
            snapshot = snap
            let text = snap.whitelistText
            rawWhitelist = text
            var parsed = WhitelistCodec.parse(text)
            let notes = storedNotes

            // 云端第一次出现的设备，补一份本地档案
            var changed = false
            for index in parsed.indices {
                let code = parsed[index].code
                if metas[code] == nil {
                    metas[code] = DeviceMeta(addedAt: Date(), renewCount: 0, addCount: 1, pinned: false)
                    changed = true
                }
                parsed[index].note = notes[code] ?? ""
            }
            if changed { persistMetas() }

            entries = parsed
            dirty = false
            lastSynced = Date()
        } catch {
            errorMessage = message(from: error)
        }
    }

    // MARK: - 改

    /// 加进来 / 改日期都走这里。改日期算一次续期，加进来算一次添加。
    func upsert(_ entry: LicenseEntry) {
        var meta = metas[entry.code] ?? DeviceMeta(addedAt: Date(), renewCount: 0, addCount: 0, pinned: false)
        if let index = entries.firstIndex(where: { $0.code == entry.code }) {
            if entries[index].expiry != entry.expiry {
                meta.renewCount += 1
            }
            entries[index].expiry = entry.expiry
        } else {
            meta.addCount += 1
            if meta.addCount < 1 { meta.addCount = 1 }
            if meta.addCount == 1 { meta.addedAt = Date() }
            entries.append(entry)
        }
        metas[entry.code] = meta
        dirty = true
    }

    func remove(_ code: String) {
        entries.removeAll { $0.code == code }
        if var meta = metas[code] {
            meta.pinned = false
            metas[code] = meta
        }
        dirty = true
    }

    // MARK: - 写

    func save() async {
        guard let snapshot else {
            errorMessage = "还没读到云端数据，先下拉刷新一下"
            return
        }
        saving = true
        errorMessage = nil
        defer { saving = false }

        let text = WhitelistCodec.serialize(entries)
        let client = CloudflareClient(token: token)
        do {
            try await client.save(whitelist: text, snapshot: snapshot)
            // 传完立刻回读，确认 Cloudflare 真的把新名单写进去了
            let readBack = try await client.readBackWhitelist()
            guard readBack.trimmingCharacters(in: .whitespacesAndNewlines)
                == text.trimmingCharacters(in: .whitespacesAndNewlines) else {
                errorMessage = "Cloudflare 说保存成功，但读回来的还是旧名单：\n\(readBack.isEmpty ? "（空）" : readBack)"
                return
            }
            dirty = false
            lastSynced = Date()

            // 拿一台没过期的设备去问线上真实结果，比看接口返回值靠谱
            var tip = "已保存"
            let probe = entries.first(where: { !$0.isExpired })?.code
                ?? entries.first?.code
            if let probe, !probe.isEmpty {
                if let ok = await client.checkOnline(device: probe) {
                    tip = ok ? "已保存，线上确认生效" : "已保存，线上还没生效"
                }
            }
            showToast(tip)
            rawWhitelist = text
            await reload()
        } catch {
            errorMessage = message(from: error)
        }
    }

    /// 编辑完直接生效：改完日期点确定就走这里
    func saveAfterEdit() async {
        await save()
        autoBackupIfNeeded(because: .afterAdd)
    }

    private func message(from error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return error.localizedDescription
    }

    func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == text { toast = nil }
        }
    }

    /// 把某一条高亮两秒，用来指出「跟这个重复了」
    func flash(_ code: String) {
        highlightCode = code
        Task {
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if highlightCode == code { highlightCode = nil }
        }
    }

    // MARK: - 备份

    func makePayload(raw: String? = nil) -> BackupPayload {
        let notes = storedNotes
        let items = entries.map { entry in
            BackupEntry(code: entry.code, expiry: entry.expiry, note: notes[entry.code] ?? entry.note)
        }
        return BackupPayload(
            exportedAt: Date(),
            entries: items,
            metas: metas,
            rawWhitelist: raw ?? rawWhitelist
        )
    }

    /// 手动导出：写一个文件出来给系统分享
    @discardableResult
    func exportBackup() -> URL? {
        do {
            let payload = makePayload()
            let url = try BackupStore.write(payload)
            exportURL = url
            lastBackupAt = Date()
            lastBackupHash = payload.contentHash
            return url
        } catch {
            errorMessage = "备份没写成：\(error.localizedDescription)"
            return nil
        }
    }

    enum BackupTrigger {
        case appOpen
        case afterAdd
    }

    /// 按设置自动备份；内容跟上次一样就跳过
    func autoBackupIfNeeded(because trigger: BackupTrigger) {
        guard autoBackupMode != .off else { return }
        switch trigger {
        case .appOpen:
            guard autoBackupMode == .onOpen || autoBackupMode.minimumInterval > 0 else { return }
        case .afterAdd:
            guard autoBackupMode == .afterAdd || autoBackupMode.minimumInterval > 0 else { return }
        }
        if autoBackupMode.minimumInterval > 0, let last = lastBackupAt,
           Date().timeIntervalSince(last) < autoBackupMode.minimumInterval {
            return
        }
        // 名单是空的就不备份，没意义
        guard !entries.isEmpty else { return }
        let payload = makePayload()
        guard payload.contentHash != lastBackupHash else { return }
        do {
            _ = try BackupStore.write(payload)
            lastBackupAt = Date()
            lastBackupHash = payload.contentHash
        } catch {
            // 自动备份失败不打扰用户
        }
    }

    /// 从备份文件恢复：本地覆盖 + 上传云端
    func restore(_ payload: BackupPayload) async {
        entries = payload.entries.map {
            LicenseEntry(code: $0.code, expiry: $0.expiry, note: $0.note)
        }
        metas = payload.metas
        var notes: [String: String] = [:]
        for item in payload.entries where !item.note.isEmpty {
            notes[item.code] = item.note
        }
        storedNotes = notes
        dirty = true
        showToast("已恢复到本机，正在上传…")
        await save()
    }
}