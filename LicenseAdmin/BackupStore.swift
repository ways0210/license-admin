import Foundation
import CryptoKit

/// 备份文件里装的东西
struct BackupEntry: Codable, Hashable {
    var code: String
    var expiry: String?
    var note: String
}

struct BackupPayload: Codable {
    var version: Int = 1
    var exportedAt: Date
    var entries: [BackupEntry]
    var metas: [String: DeviceMeta]
    var rawWhitelist: String

    /// 内容指纹：两次内容一样就跳过自动备份
    var contentHash: String {
        let pieces = entries
            .sorted { $0.code < $1.code }
            .map { "\($0.code)@\($0.expiry ?? "-")" }
        let text = pieces.joined(separator: "|")
        let digest = SHA256.hash(data: Data(text.utf8))
        return digest.map { String(format: "%02x", $0) }.joined().prefix(16).description
    }
}

/// 什么时候自动备份
enum AutoBackupMode: String, CaseIterable, Identifiable {
    case off
    case afterAdd
    case onOpen
    case daily
    case every3Days
    case every7Days

    var id: String { rawValue }

    var title: String {
        switch self {
        case .off: return "不自动备份"
        case .afterAdd: return "每次添加后"
        case .onOpen: return "每次打开 App"
        case .daily: return "每天一次"
        case .every3Days: return "每 3 天"
        case .every7Days: return "每 7 天"
        }
    }

    /// 定时类备份的最小间隔（秒），0 表示不限
    var minimumInterval: TimeInterval {
        switch self {
        case .off, .afterAdd, .onOpen: return 0
        case .daily: return 86400
        case .every3Days: return 86400 * 3
        case .every7Days: return 86400 * 7
        }
    }
}

/// 备份文件在手机里的读写
enum BackupStore {
    static let folderName = "随身听授权备份"
    /// 最多留多少份，多了删最旧的
    static let keepCount = 20

    static var folderURL: URL {
        let base = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let url = base.appendingPathComponent(folderName, isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        }
        return url
    }

    static func newFileURL() -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let name = "随身听授权备份-\(formatter.string(from: Date())).json"
        return folderURL.appendingPathComponent(name)
    }

    static func write(_ payload: BackupPayload) throws -> URL {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(payload)
        let url = newFileURL()
        try data.write(to: url, options: .atomic)
        trim()
        return url
    }

    static func load(from url: URL) throws -> BackupPayload {
        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(BackupPayload.self, from: data)
    }

    /// 所有备份，新的在前
    static func allFiles() -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(
            at: folderURL,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        )) ?? []
        return items
            .filter { $0.pathExtension.lowercased() == "json" }
            .sorted { lhs, rhs in
                let l = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let r = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return l > r
            }
    }

    static func delete(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
    }

    private static func trim() {
        let files = allFiles()
        guard files.count > keepCount else { return }
        for url in files.dropFirst(keepCount) {
            delete(url)
        }
    }
}