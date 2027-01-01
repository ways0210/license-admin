import Foundation
import SwiftUI

/// 卡密档位，跟卡密 Worker 里的 M / Q / Y / P 一一对应
enum CardType: String, CaseIterable, Identifiable {
    case month = "M"
    case quarter = "Q"
    case year = "Y"
    case permanent = "P"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .month: return "月卡"
        case .quarter: return "季卡"
        case .year: return "年卡"
        case .permanent: return "永久"
        }
    }

    var shortText: String {
        switch self {
        case .month: return "30 天"
        case .quarter: return "90 天"
        case .year: return "365 天"
        case .permanent: return "不过期"
        }
    }

    static func from(_ raw: String) -> CardType? {
        CardType(rawValue: raw.uppercased())
    }
}

/// 一次生成出来的一批卡密
struct CardBatch: Identifiable, Codable, Hashable {
    var id = UUID()
    var typeRaw: String
    var codes: [String]
    var createdAt = Date()
    /// 这批是不是已经发给别人了
    var issued = false

    var type: CardType { CardType.from(typeRaw) ?? .month }
    var count: Int { codes.count }
    var joinedText: String { codes.joined(separator: "\n") }

    var timeText: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: createdAt)
    }

    var summaryText: String {
        "\(type.title) · \(type.shortText) × \(count) 张 · \(timeText)"
    }
}

/// 一张卡密在服务端的状态：绑没绑设备、绑的是哪台
struct CodeStatus: Codable, Identifiable {
    var code: String
    var type: String?
    var days: Int?
    var bound: Bool
    var device: String?
    var at: Double?
    var until: String?
    var expired: Bool?
    var linked: Bool?
    /// 这张卡被作废了
    var revoked: Bool?
    /// 绑定的那台设备被停用了
    var blocked: Bool?
    /// 最后一次联网的日期（YYYY-MM-DD）
    var seen: String?
    /// 机型，比如 iPhone15,2
    var model: String?

    var id: String { code }

    /// 机型：iPhone15,2 → iPhone 15 Pro（认不出来的就显示原文）
    var modelText: String {
        guard let model = model, !model.isEmpty else { return "—" }
        return DeviceModelName.pretty(model)
    }

    var seenText: String {
        guard let seen = seen, !seen.isEmpty else { return "还没联网过" }
        return seen
    }

    var activatedText: String {
        guard let at = at, at > 0 else { return "—" }
        let date = Date(timeIntervalSince1970: at / 1000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M月d日 HH:mm"
        return formatter.string(from: date)
    }

    var deviceShort: String {
        guard let device = device, !device.isEmpty else { return "—" }
        if device.count <= 14 { return device }
        return String(device.prefix(6)) + "…" + String(device.suffix(4))
    }

    var untilText: String {
        guard bound else { return "—" }
        if let until = until, !until.isEmpty { return until }
        return "永久"
    }

    var badge: String {
        if revoked == true { return "已作废" }
        if blocked == true { return "设备已停用" }
        if !bound { return "未用" }
        if expired == true { return "已过期" }
        return "已用"
    }

    /// 现在的状态：用来决定按钮显示「停用」还是「恢复」
    var isStopped: Bool { revoked == true || blocked == true }
}

enum CardKeyError: LocalizedError {
    case noCloudflareToken
    case needToken
    case badBase
    case badToken(String)
    case network(String)
    case api(String)

    var errorDescription: String? {
        switch self {
        case .noCloudflareToken:
            return "还没有可用的令牌。去「设备名单」页填一次，或者在右上角齿轮里填一把卡密专用的令牌。"
        case .needToken:
            return "这两把令牌都读不到卡密口令。点右上角齿轮，直接把手里的卡密口令（ADMIN_TOKEN）填进去最快。"
        case .badBase:
            return "卡密服务地址不对，检查一下右上角齿轮里的地址"
        case .badToken(let detail):
            let tail = detail.isEmpty ? "" : "：\(String(detail.prefix(80)))"
            return "口令不对，卡密服务拒绝了这次请求\(tail)"
        case .network(let message):
            return "连不上卡密服务：\(message)"
        case .api(let message):
            return message
        }
    }
}

@MainActor
final class CardKeyStore: ObservableObject {
    /// 默认的卡密服务地址，她手机上的就是这个
    static let defaultBase = "https://wispy-art-113bsushenting-cardkey.ways0520.workers.dev"
    /// 卡密 Worker 的脚本名：口令留空时从 Cloudflare 的设置里自动读，不用手输
    static let workerScript = "wispy-art-113bsushenting-cardkey"

    @Published var batches: [CardBatch] = []
    @Published var generating = false
    @Published var errorMessage: String?
    @Published var toast: String?
    /// 刚生成的那一批，界面自动弹出结果
    @Published var lastGenerated: CardBatch?
    /// 每张卡密在服务端的状态，key 是归一化后的码
    @Published var statuses: [String: CodeStatus] = [:]
    /// 云端所有已激活的卡密（本机记录丢了也能找回来）
    @Published var cloudCodes: [CodeStatus] = []
    @Published var cloudLoading = false
    @Published var cloudComplete = false
    private var cloudCursor: String?
    @Published var statusLoading = false
    @Published var statusError: String?
    /// 停用名单：只有手动「停用这台设备」才会进这里
    @Published var bannedDevices: [BannedDevice] = []
    @Published var bannedLoading = false
    @Published var bannedError: String?

    @Published var serviceBase: String {
        didSet { UserDefaults.standard.set(serviceBase, forKey: Self.baseKey) }
    }
    /// 卡密口令（ADMIN_TOKEN），手填时优先用它
    @Published var manualToken: String {
        didSet { UserDefaults.standard.set(manualToken, forKey: Self.tokenKey) }
    }
    /// 卡密页专用的 Cloudflare 令牌：卡密 Worker 和设备名单可能是两把令牌，
    /// 所以这里单独存一把，存在钥匙串里，跟名单那把互不影响
    @Published var cardKeyToken: String {
        didSet {
            let trimmed = cardKeyToken.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                KeychainStore.clear(account: KeychainStore.cardKeyAccount)
            } else {
                KeychainStore.save(trimmed, account: KeychainStore.cardKeyAccount)
            }
        }
    }

    private static let baseKey = "licenseadmin.cardkey.base"
    private static let tokenKey = "licenseadmin.cardkey.token"
    private static let batchesKey = "licenseadmin.cardkey.batches.v1"

    init() {
        serviceBase = UserDefaults.standard.string(forKey: Self.baseKey) ?? Self.defaultBase
        manualToken = UserDefaults.standard.string(forKey: Self.tokenKey) ?? ""
        cardKeyToken = KeychainStore.load(account: KeychainStore.cardKeyAccount) ?? ""
        batches = Self.loadBatches()
    }

    // MARK: - 本地存档

    private static func loadBatches() -> [CardBatch] {
        guard let data = UserDefaults.standard.data(forKey: batchesKey),
              let decoded = try? JSONDecoder().decode([CardBatch].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(batches) else { return }
        UserDefaults.standard.set(data, forKey: Self.batchesKey)
    }

    // MARK: - 设置

    func applySettings(base: String, token: String, cloudflareToken: String) {
        let trimmedBase = base.trimmingCharacters(in: .whitespacesAndNewlines)
        serviceBase = trimmedBase.isEmpty ? Self.defaultBase : trimmedBase
        manualToken = token.trimmingCharacters(in: .whitespacesAndNewlines)
        cardKeyToken = cloudflareToken.trimmingCharacters(in: .whitespacesAndNewlines)
        showToast("已保存")
    }

    // MARK: - 生成

    func generate(type: CardType, count: Int) async {
        generating = true
        errorMessage = nil
        defer { generating = false }

        do {
            let token = try await resolveToken()
            let text = try await requestGen(token: token, type: type, count: count)
            let codes = Self.parseCodes(text)
            guard !codes.isEmpty else {
                throw CardKeyError.api("服务返回的内容里没读到卡密：\(String(text.prefix(120)))")
            }
            let batch = CardBatch(typeRaw: type.rawValue, codes: codes)
            batches.insert(batch, at: 0)
            persist()
            lastGenerated = batch
        } catch {
            errorMessage = message(from: error)
        }
    }

    /// 三档找口令：手填的 ADMIN_TOKEN → 卡密页专用令牌 → 名单页那把令牌
    /// （卡密 Worker 可能跟名单 Worker 用的不是同一把令牌，所以两把都试）
    private func resolveToken() async throws -> String {
        let manual = manualToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !manual.isEmpty { return manual }

        var keychainTokens: [String] = []
        let own = cardKeyToken.trimmingCharacters(in: .whitespacesAndNewlines)
        if !own.isEmpty { keychainTokens.append(own) }
        if let shared = KeychainStore.load() {
            let trimmed = shared.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty && !keychainTokens.contains(trimmed) {
                keychainTokens.append(trimmed)
            }
        }
        guard !keychainTokens.isEmpty else { throw CardKeyError.noCloudflareToken }

        for token in keychainTokens {
            let client = CloudflareClient(token: token)
            if let value = await client.plainBinding(script: Self.workerScript, name: "ADMIN_TOKEN"),
               !value.isEmpty {
                return value
            }
        }
        throw CardKeyError.needToken
    }

    /// 拼服务地址，顺手去掉末尾斜杠
    private func serviceURL(_ path: String) throws -> URL {
        var base = serviceBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, let url = URL(string: base + path) else { throw CardKeyError.badBase }
        return url
    }

    /// GET 一个返回 JSON 的接口，错误都翻成中文
    private func getJSON(_ url: URL) async throws -> [String: Any] {
        var request = URLRequest(url: url,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 25)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw CardKeyError.network(error.localizedDescription)
        }

        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        let text = String(decoding: result.0, as: UTF8.self)
        switch status {
        case 200:
            break
        case 403:
            throw CardKeyError.badToken(text)
        case 404:
            throw CardKeyError.badBase
        default:
            throw CardKeyError.api("卡密服务返回 \(status)：\(String(text.prefix(120)))")
        }
        guard let json = (try? JSONSerialization.jsonObject(with: result.0)) as? [String: Any] else {
            throw CardKeyError.api("卡密服务返回的内容看不懂：\(String(text.prefix(120)))")
        }
        return json
    }

    private func requestGen(token: String, type: CardType, count: Int) async throws -> String {
        var base = serviceBase.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        guard !base.isEmpty, var components = URLComponents(string: base + "/gen") else {
            throw CardKeyError.badBase
        }
        components.queryItems = [
            URLQueryItem(name: "token", value: token),
            URLQueryItem(name: "type", value: type.rawValue),
            URLQueryItem(name: "count", value: "\(count)"),
        ]
        guard let url = components.url else { throw CardKeyError.badBase }

        var request = URLRequest(url: url,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 25)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let result: (Data, URLResponse)
        do {
            result = try await URLSession.shared.data(for: request)
        } catch {
            throw CardKeyError.network(error.localizedDescription)
        }

        let text = String(decoding: result.0, as: UTF8.self)
        let status = (result.1 as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200:
            return text
        case 403:
            throw CardKeyError.badToken(text)
        case 404:
            throw CardKeyError.badBase
        default:
            throw CardKeyError.api("卡密服务返回 \(status)：\(String(text.prefix(120)))")
        }
    }

    /// 从返回的纯文本里挑出卡密行（第一行是「月卡（30 天）× 3」这种标题）
    static func parseCodes(_ raw: String) -> [String] {
        raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { looksLikeCode($0) }
    }

    static func looksLikeCode(_ text: String) -> Bool {
        let parts = text.uppercased().split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "STM" else { return false }
        return parts.dropFirst().allSatisfy { piece in
            piece.count == 5 && piece.allSatisfy { $0.isLetter || $0.isNumber }
        }
    }

    // MARK: - 查状态 / 解绑

    /// 卡密显示格式（STM-XXXXX-XXXXX-XXXXX）→ 服务端用的 15 位规范码
    static func normalized(_ code: String) -> String {
        var text = code.uppercased().filter { $0.isLetter || $0.isNumber }
        if text.hasPrefix("STM") { text = String(text.dropFirst(3)) }
        return text
    }

    /// 15 位规范码 → STM-XXXXX-XXXXX-XXXXX；本来就是显示格式的原样返回
    static func displayCode(_ raw: String) -> String {
        let text = raw.uppercased().filter { $0.isLetter || $0.isNumber }
        let body = text.hasPrefix("STM") ? String(text.dropFirst(3)) : text
        guard body.count == 15 else { return raw }
        let chars = Array(body)
        func piece(_ from: Int) -> String { String(chars[from..<(from + 5)]) }
        return "STM-\(piece(0))-\(piece(5))-\(piece(10))"
    }

    /// 从云端把「已激活过的卡密」全拉回来，一次 60 张，可分页
    func loadCloudCodes(reset: Bool = true) async {
        if reset {
            cloudCursor = nil
            cloudComplete = false
            cloudCodes = []
        }
        guard !cloudLoading else { return }
        cloudLoading = true
        statusError = nil
        defer { cloudLoading = false }
        do {
            let token = try await resolveToken()
            guard var components = URLComponents(url: try serviceURL("/all"),
                                                 resolvingAgainstBaseURL: false) else {
                throw CardKeyError.badBase
            }
            var items = [
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "limit", value: "60"),
            ]
            if let cursor = cloudCursor, !cursor.isEmpty {
                items.append(URLQueryItem(name: "cursor", value: cursor))
            }
            components.queryItems = items
            guard let url = components.url else { throw CardKeyError.badBase }
            let json = try await getJSON(url)
            guard let raw = json["items"] as? [[String: Any]] else {
                throw CardKeyError.api("云端卡密列表读不出来：\(String(String(describing: json).prefix(120)))")
            }
            for item in raw {
                guard let data = try? JSONSerialization.data(withJSONObject: item),
                      let decoded = try? JSONDecoder().decode(CodeStatus.self, from: data) else { continue }
                let shown = Self.displayCode(decoded.code)
                var patched = decoded
                patched.code = shown
                if let index = cloudCodes.firstIndex(where: { $0.code == shown }) {
                    cloudCodes[index] = patched
                } else {
                    cloudCodes.append(patched)
                }
                statuses[Self.normalized(shown)] = patched
            }
            cloudCursor = json["cursor"] as? String
            cloudComplete = (json["complete"] as? Bool) ?? (cloudCursor == nil)
        } catch {
            statusError = message(from: error)
        }
    }

    func status(for displayCode: String) -> CodeStatus? {
        statuses[Self.normalized(displayCode)]
    }

    /// 拉这一批卡密各自绑在哪台设备上
    func loadStatuses(for batch: CardBatch) async {
        await loadStatuses(codes: batch.codes)
    }

    /// 只刷某几张（卡密详情页停用/恢复之后用）
    func loadStatuses(for codes: [String]) async {
        await loadStatuses(codes: codes)
    }

    func loadStatuses(codes: [String]) async {
        guard !codes.isEmpty else { return }
        statusLoading = true
        statusError = nil
        defer { statusLoading = false }
        do {
            let token = try await resolveToken()
            guard var components = URLComponents(url: try serviceURL("/codes"),
                                                 resolvingAgainstBaseURL: false) else {
                throw CardKeyError.badBase
            }
            components.queryItems = [
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "list", value: codes.joined(separator: ",")),
            ]
            guard let url = components.url else { throw CardKeyError.badBase }
            let json = try await getJSON(url)
            guard let items = json["items"] as? [[String: Any]] else {
                throw CardKeyError.api("查状态的返回看不懂：\(String(String(describing: json).prefix(120)))")
            }
            for item in items {
                guard let data = try? JSONSerialization.data(withJSONObject: item),
                      var decoded = try? JSONDecoder().decode(CodeStatus.self, from: data) else { continue }
                decoded.code = Self.displayCode(decoded.code)
                statuses[Self.normalized(decoded.code)] = decoded
            }
        } catch {
            statusError = message(from: error)
        }
    }

    /// 列表页用：把所有批次的码一起查一遍（一次一块，最多 200 张）
    func loadAllStatuses(for batches: [CardBatch]) async {
        var all: [String] = []
        var seen = Set<String>()
        for batch in batches {
            for code in batch.codes where !seen.contains(code) {
                seen.insert(code)
                all.append(code)
            }
        }
        guard !all.isEmpty else { return }
        let chunks = stride(from: 0, to: all.count, by: 150).map {
            Array(all[$0..<min($0 + 150, all.count)])
        }
        for chunk in chunks {
            await loadStatuses(codes: chunk)
        }
    }

    /// 这一批里：用掉几张、还剩几张、作废几张
    func usage(of batch: CardBatch) -> (used: Int, left: Int, revoked: Int, known: Int) {
        var used = 0, left = 0, revoked = 0, known = 0
        for code in batch.codes {
            guard let status = status(for: code) else { continue }
            known += 1
            if status.revoked == true {
                revoked += 1
            } else if status.bound {
                used += 1
            } else {
                left += 1
            }
        }
        return (used, left, revoked, known)
    }

    /// 解绑：这张码放回未使用，原来那台设备立刻失效（换手机就用这个）
    @discardableResult
    func unbind(_ displayCode: String) async -> Bool {
        do {
            let token = try await resolveToken()
            guard var components = URLComponents(url: try serviceURL("/unbind"),
                                                 resolvingAgainstBaseURL: false) else {
                throw CardKeyError.badBase
            }
            components.queryItems = [
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "code", value: displayCode),
            ]
            guard let url = components.url else { throw CardKeyError.badBase }
            let json = try await getJSON(url)
            guard (json["ok"] as? Bool) == true else {
                throw CardKeyError.api("解绑没成功：\(json["reason"] ?? "未知原因")")
            }
            let key = Self.normalized(displayCode)
            if var status = statuses[key] {
                status.bound = false
                status.device = nil
                status.at = nil
                status.until = nil
                status.expired = nil
                statuses[key] = status
            }
            let unbound = json["unbound"] as? Bool ?? false
            showToast(unbound ? "已解绑，旧手机下次打开就进不去了" : "这张本来就没绑设备")
            return true
        } catch {
            errorMessage = message(from: error)
            return false
        }
    }

    // MARK: - 停用 / 作废

    /// 停用一台设备（卡密没过期也进不去）；恢复时传 on = false
    func setDeviceBanned(_ device: String, on: Bool, why: String = "") async -> Bool {
        await banRequest(target: "device", value: device, on: on, why: why)
    }

    /// 作废一张卡密（换设备也用不了）；恢复时传 on = false
    func setCodeRevoked(_ displayCode: String, on: Bool, why: String = "") async -> Bool {
        let ok = await banRequest(target: "code", value: displayCode, on: on, why: why)
        if ok {
            let key = Self.normalized(displayCode)
            if var status = statuses[key] {
                status.revoked = on
                if on {
                    status.bound = false
                    status.device = nil
                    status.at = nil
                    status.until = nil
                }
                statuses[key] = status
            }
        }
        return ok
    }

    /// 拉停用名单
    func loadBannedDevices() async {
        guard !bannedLoading else { return }
        bannedLoading = true
        bannedError = nil
        defer { bannedLoading = false }
        do {
            let token = try await resolveToken()
            guard var components = URLComponents(url: try serviceURL("/bans"),
                                                 resolvingAgainstBaseURL: false) else {
                throw CardKeyError.badBase
            }
            components.queryItems = [
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "limit", value: "500"),
            ]
            guard let url = components.url else { throw CardKeyError.badBase }
            let json = try await getJSON(url)
            guard let raw = json["items"] as? [[String: Any]] else {
                throw CardKeyError.api("停用名单读不出来：\(String(String(describing: json).prefix(120)))")
            }
            bannedDevices = raw.compactMap { item -> BannedDevice? in
                guard let device = item["device"] as? String else { return nil }
                let at = (item["at"] as? NSNumber)?.doubleValue
                return BannedDevice(device: device, at: at, why: item["why"] as? String)
            }
        } catch {
            bannedError = message(from: error)
        }
    }

    /// 把一台设备从停用名单里放出来
    @discardableResult
    func unbanDevice(_ device: String) async -> Bool {
        let ok = await banRequest(target: "device", value: device, on: false, why: "")
        if ok {
            bannedDevices.removeAll { $0.device == device }
        }
        return ok
    }

    /// 批量作废 / 恢复（一批泄露时一次搞定）。返回成功的张数
    @discardableResult
    func setCodesRevoked(_ codes: [String], on: Bool) async -> Int {
        guard !codes.isEmpty else { return 0 }
        let chunks = stride(from: 0, to: codes.count, by: 100).map {
            Array(codes[$0..<min($0 + 100, codes.count)])
        }
        var done = 0
        for chunk in chunks {
            let ok = await banRequest(target: "code", value: chunk.joined(separator: ","), on: on, why: "")
            if ok {
                done += chunk.count
                for code in chunk {
                    let key = Self.normalized(code)
                    guard var status = statuses[key] else { continue }
                    status.revoked = on
                    if on {
                        status.bound = false
                        status.device = nil
                        status.at = nil
                        status.until = nil
                    }
                    statuses[key] = status
                }
            }
        }
        if done > 0 {
            showToast(on ? "已作废 \(done) 张卡密" : "已恢复 \(done) 张卡密")
        }
        return done
    }

    private func banRequest(target: String, value: String, on: Bool, why: String) async -> Bool {
        do {
            let token = try await resolveToken()
            guard var components = URLComponents(url: try serviceURL(on ? "/ban" : "/unban"),
                                                 resolvingAgainstBaseURL: false) else {
                throw CardKeyError.badBase
            }
            var items = [
                URLQueryItem(name: "token", value: token),
                URLQueryItem(name: "target", value: target),
                URLQueryItem(name: "value", value: value),
            ]
            if on, !why.isEmpty { items.append(URLQueryItem(name: "why", value: why)) }
            components.queryItems = items
            guard let url = components.url else { throw CardKeyError.badBase }
            let json = try await getJSON(url)
            guard (json["ok"] as? Bool) == true else {
                throw CardKeyError.api("操作没成功：\(json["reason"] ?? "未知原因")")
            }
            if target == "device" {
                // 先收 key 再改，边遍历边改字典会崩
                let hit = statuses.filter { $0.value.device == value }.map(\.key)
                for code in hit {
                    guard var status = statuses[code] else { continue }
                    status.blocked = on
                    statuses[code] = status
                }
                showToast(on ? "已停用这台设备，它下次联网就进不去了" : "已恢复这台设备")
            } else {
                showToast(on ? "这张卡已作废，换设备也用不了" : "这张卡已恢复")
            }
            return true
        } catch {
            errorMessage = message(from: error)
            return false
        }
    }

    // MARK: - 记录管理
    func delete(_ batch: CardBatch) {
        batches.removeAll { $0.id == batch.id }
        persist()
    }

    /// 左滑删除走这里
    func delete(at offsets: IndexSet) {
        batches.remove(atOffsets: offsets)
        persist()
    }

    func toggleIssued(_ batch: CardBatch) {
        guard let index = batches.firstIndex(where: { $0.id == batch.id }) else { return }
        batches[index].issued.toggle()
        persist()
        showToast(batches[index].issued ? "已标记为发出" : "已取消发出标记")
    }

    var totalCodes: Int {
        batches.reduce(0) { $0 + $1.count }
    }

    // MARK: - 小工具

    func showToast(_ text: String) {
        toast = text
        Task {
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toast == text { toast = nil }
        }
    }

    private func message(from error: Error) -> String {
        if let localized = error as? LocalizedError, let text = localized.errorDescription {
            return text
        }
        return error.localizedDescription
    }
}


// MARK: - 机型代号转人话

enum DeviceModelName {
    /// iPhone15,2 → iPhone 15 Pro。认不出来的原样返回。
    static func pretty(_ raw: String) -> String {
        let table: [String: String] = [
            "iPhone12,1": "iPhone 11",
            "iPhone12,3": "iPhone 11 Pro",
            "iPhone12,5": "iPhone 11 Pro Max",
            "iPhone12,8": "iPhone SE 2",
            "iPhone13,1": "iPhone 12 mini",
            "iPhone13,2": "iPhone 12",
            "iPhone13,3": "iPhone 12 Pro",
            "iPhone13,4": "iPhone 12 Pro Max",
            "iPhone14,2": "iPhone 13 Pro",
            "iPhone14,3": "iPhone 13 Pro Max",
            "iPhone14,4": "iPhone 13 mini",
            "iPhone14,5": "iPhone 13",
            "iPhone14,6": "iPhone SE 3",
            "iPhone14,7": "iPhone 14",
            "iPhone14,8": "iPhone 14 Plus",
            "iPhone15,2": "iPhone 14 Pro",
            "iPhone15,3": "iPhone 14 Pro Max",
            "iPhone15,4": "iPhone 15",
            "iPhone15,5": "iPhone 15 Plus",
            "iPhone16,1": "iPhone 15 Pro",
            "iPhone16,2": "iPhone 15 Pro Max",
            "iPhone17,1": "iPhone 16 Pro",
            "iPhone17,2": "iPhone 16 Pro Max",
            "iPhone17,3": "iPhone 16",
            "iPhone17,4": "iPhone 16 Plus",
            "iPhone17,5": "iPhone 16e",
            "iPhone18,1": "iPhone 17 Pro",
            "iPhone18,2": "iPhone 17 Pro Max",
            "iPhone18,3": "iPhone 17",
            "iPhone18,4": "iPhone Air",
            "iPad13,18": "iPad 10",
            "iPad14,1": "iPad mini 6",
            "iPad14,10": "iPad Air 11 (M2)",
            "iPad16,3": "iPad Pro 11 (M4)",
            "iPad16,5": "iPad Pro 13 (M4)",
        ]
        if let name = table[raw] { return name }
        if raw.hasPrefix("iPhone") || raw.hasPrefix("iPad") { return raw }
        return raw
    }
}

// MARK: - 停用名单

struct BannedDevice: Identifiable, Equatable {
    var device: String
    var at: Double?
    var why: String?

    var id: String { device }

    /// 设备码太长，列表里只显示头尾
    var shortDevice: String {
        guard device.count > 18 else { return device }
        return "\(device.prefix(8))…\(device.suffix(4))"
    }

    var atText: String {
        guard let at else { return "时间未知" }
        let date = Date(timeIntervalSince1970: at / 1000)
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "MM-dd HH:mm"
        return formatter.string(from: date)
    }

    var whyText: String {
        guard let why, !why.isEmpty else { return "没写原因" }
        return why
    }
}
