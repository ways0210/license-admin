import Foundation

/// 白名单里的一条设备
struct LicenseEntry: Identifiable, Hashable {
    var code: String
    /// 到期日，格式 yyyy-MM-dd；nil 表示永久
    var expiry: String?
    /// 备注只存在本机，不会上传
    var note: String = ""

    var id: String { code }

    var isPermanent: Bool {
        guard let expiry else { return true }
        return expiry.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var expiryDate: Date? {
        guard !isPermanent, let expiry else { return nil }
        return DateHelpers.parse(expiry)
    }

    /// 还剩几天，负数代表已经过期
    var daysLeft: Int? {
        guard let date = expiryDate else { return nil }
        return DateHelpers.daysBetweenTodayAnd(date)
    }

    var isExpired: Bool {
        guard let days = daysLeft else { return false }
        return days < 0
    }

    var expiryText: String {
        if isPermanent { return "永久" }
        guard let expiry else { return "永久" }
        if let days = daysLeft {
            if days < 0 { return "已过期（\(expiry)）" }
            if days == 0 { return "今天到期（\(expiry)）" }
            return "\(expiry) · 还剩 \(days) 天"
        }
        return expiry
    }
}


/// 每台设备的本地记录：加了多久、续过几次、有没有置顶
struct DeviceMeta: Codable, Hashable {
    /// 第一次加进名单的时间
    var addedAt: Date = Date()
    /// 改过几次到期日（续期次数）
    var renewCount: Int = 0
    /// 一共被添加过几次（删掉再加会 +1）
    var addCount: Int = 1
    /// 在列表里置顶
    var pinned: Bool = false
}

extension DeviceMeta {
    var addCountText: String { "第 \(addCount) 次" }
    var renewText: String {
        renewCount == 0 ? "没续过" : "续期 \(renewCount) 次"
    }
    var summaryText: String {
        addCount > 1 ? "\(addCountText)添加 · \(renewText)" : renewText
    }
}

/// 列表排序方式
enum SortMode: String, CaseIterable, Identifiable {
    /// 按到期时间：快到期的排前面
    case expiry
    /// 按添加时间：最近加的排前面
    case added

    var id: String { rawValue }
    var title: String {
        switch self {
        case .expiry: return "按到期时间"
        case .added: return "按添加时间"
        }
    }
}

enum DateHelpers {
    static let dayFormat = "yyyy-MM-dd"

    static var formatter: DateFormatter {
        let f = DateFormatter()
        f.dateFormat = dayFormat
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "Asia/Shanghai")
        return f
    }

    static func parse(_ text: String) -> Date? {
        formatter.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    static func text(from date: Date) -> String {
        formatter.string(from: date)
    }

    static func daysBetweenTodayAnd(_ date: Date) -> Int {
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let target = cal.startOfDay(for: date)
        return cal.dateComponents([.day], from: today, to: target).day ?? 0
    }

    static func adding(months: Int) -> Date {
        Calendar.current.date(byAdding: .month, value: months, to: Date()) ?? Date()
    }

    static func adding(days: Int) -> Date {
        Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
    }
}

/// 白名单文本 ←→ 条目数组
enum WhitelistCodec {
    static func parse(_ raw: String) -> [LicenseEntry] {
        let pieces = raw
            .components(separatedBy: CharacterSet(charactersIn: ",;，；\n\r\t "))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var seen = Set<String>()
        var result: [LicenseEntry] = []
        for piece in pieces {
            let parts = piece.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
            let code = String(parts[0]).trimmingCharacters(in: .whitespaces).lowercased()
            guard !code.isEmpty else { continue }
            let exp = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: .whitespaces) : ""
            let entry = LicenseEntry(code: code, expiry: exp.isEmpty ? nil : exp)
            if seen.insert(entry.code).inserted {
                result.append(entry)
            }
        }
        return result
    }

    static func serialize(_ entries: [LicenseEntry]) -> String {
        entries.map { entry in
            if entry.isPermanent || entry.expiry == nil {
                return entry.code
            }
            return "\(entry.code)@\(entry.expiry!)"
        }
        .joined(separator: ", ")
    }
}