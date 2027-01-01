import Foundation

enum CFError: LocalizedError {
    case badToken
    case missingWhitelist
    case hasSecret
    case noSource(String)
    case decode
    case network(String)
    case api(String)

    var errorDescription: String? {
        switch self {
        case .badToken:
            return "令牌不对或者权限不够，检查一下再试"
        case .missingWhitelist:
            return "这个 Worker 里没找到 WHITELIST 变量"
        case .hasSecret:
            return "这个 Worker 里有带密码的变量，本 App 不支持直接改，去网页改吧"
        case .noSource(let detail):
            return "读不到这个 Worker 的源码（\(detail)），这次没敢改，先去网页后台改一次"
        case .decode:
            return "Cloudflare 返回的内容看不懂，可能接口变了"
        case .network(let msg):
            return "网络不通：\(msg)"
        case .api(let msg):
            return msg
        }
    }
}

/// multipart 里的一块内容
struct WorkerPart {
    var name: String
    var filename: String?
    var contentType: String
    var data: Data
}

/// 当前 Worker 的完整快照：配置 + 源码文件
struct WorkerSnapshot {
    /// Worker 的 metadata（main_module、compatibility_date、bindings 都在里面），原样保留
    var metadata: [String: Any]
    /// 源码等文件，原样回传，绝不改内容
    var files: [WorkerPart]

    var bindings: [[String: Any]] {
        (metadata["bindings"] as? [[String: Any]]) ?? []
    }

    /// 当前 WHITELIST 的原文
    var whitelistText: String = ""
}

struct CloudflareClient {
    static let accountID = "f7979dcd1b4d5109198a13a3931530ba"
    static let scriptName = "sushenting-license"
    static let checkBase = "https://sushenting-license.ways0520.workers.dev"
    private static let base = "https://api.cloudflare.com/client/v4"

    let token: String

    // MARK: - 地址

    private var settingsURL: URL {
        URL(string: "\(Self.base)/accounts/\(Self.accountID)/workers/scripts/\(Self.scriptName)/settings")!
    }

    private var deploymentsURL: URL {
        URL(string: "\(Self.base)/accounts/\(Self.accountID)/workers/scripts/\(Self.scriptName)/deployments")!
    }

    private var scriptURL: URL {
        URL(string: "\(Self.base)/accounts/\(Self.accountID)/workers/scripts/\(Self.scriptName)")!
    }

    private func authorized(_ url: URL, method: String) -> URLRequest {
        var request = URLRequest(url: url,
                                 cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 30)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        return request
    }

    // MARK: - 请求

    private func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw CFError.decode }
            return (data, http)
        } catch let error as CFError {
            throw error
        } catch {
            throw CFError.network(error.localizedDescription)
        }
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func detail(json: [String: Any]?, status: Int) -> String {
        guard let json else { return "没有返回内容" }
        let errors = json["errors"] as? [[String: Any]] ?? []
        let parts: [String] = errors.compactMap { item in
            let code = item["code"].map { "\($0)" } ?? ""
            let message = item["message"] as? String ?? ""
            if message.isEmpty && code.isEmpty { return nil }
            return code.isEmpty ? message : "[\(code)] \(message)"
        }
        if parts.isEmpty {
            let messages = json["messages"] as? [[String: Any]] ?? []
            let text = messages.compactMap { $0["message"] as? String }.joined(separator: "；")
            return text.isEmpty ? "没给具体原因" : text
        }
        return parts.joined(separator: "；")
    }

    private func ensureOK(data: Data, response: HTTPURLResponse) throws {
        let json = Self.jsonObject(data)
        if (200...299).contains(response.statusCode) && (json?["success"] as? Bool) != false {
            return
        }
        let msg = Self.detail(json: json, status: response.statusCode)
        if response.statusCode == 401 || response.statusCode == 403 {
            throw CFError.api("Cloudflare 拒绝了这次请求（HTTP \(response.statusCode)）：\(msg)")
        }
        if !(200...299).contains(response.statusCode) {
            throw CFError.api("Cloudflare 报错（HTTP \(response.statusCode)）：\(msg)")
        }
        throw CFError.api("Cloudflare 说这次没成功：\(msg)")
    }

    /// 令牌本身有没有效，用来把「令牌错」和「权限不够」分开
    private func tokenStateHint() async -> String {
        let paths = [
            "/accounts/\(Self.accountID)/tokens/verify",
            "/user/tokens/verify",
        ]
        var sawReject = false
        for path in paths {
            guard let url = URL(string: Self.base + path) else { continue }
            do {
                let (data, response) = try await send(authorized(url, method: "GET"))
                if (200...299).contains(response.statusCode) {
                    if (Self.jsonObject(data)?["success"] as? Bool) == true {
                        return "令牌本身是有效的，问题出在权限或 Worker 名称上"
                    }
                } else {
                    sawReject = true
                }
            } catch {
                continue
            }
        }
        return sawReject ? "令牌被 Cloudflare 拒了，可能已经过期或被删，重新建一个吧" : "没法确认令牌状态，先检查网络"
    }

    // MARK: - multipart

    private static func boundary(from contentType: String) -> String? {
        guard let range = contentType.range(of: "boundary=") else { return nil }
        var value = String(contentType[range.upperBound...]).trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("\"") {
            value.removeFirst()
            if let end = value.firstIndex(of: "\"") { value = String(value[..<end]) }
        }
        return value.isEmpty ? nil : value
    }

    private static func parseMultipart(_ data: Data, boundary: String) -> [WorkerPart] {
        let separator = Data("--\(boundary)".utf8)
        let crlf = Data("\r\n".utf8)
        let doubleCRLF = Data("\r\n\r\n".utf8)
        var parts: [WorkerPart] = []

        guard let first = data.range(of: separator) else { return [] }
        var cursor = first.upperBound

        while cursor < data.endIndex {
            if data[cursor...].starts(with: Data("--".utf8)) { break }
            if data[cursor...].starts(with: crlf) {
                cursor = data.index(cursor, offsetBy: 2)
            }
            guard let next = data.range(of: separator, options: [], in: cursor..<data.endIndex) else { break }
            var chunk = data[cursor..<next.lowerBound]
            if chunk.count >= 2, chunk.suffix(2) == crlf {
                chunk = chunk.dropLast(2)
            }
            if let headerEnd = chunk.range(of: doubleCRLF) {
                let headerText = String(decoding: chunk[chunk.startIndex..<headerEnd.lowerBound], as: UTF8.self)
                    .replacingOccurrences(of: "\r\n", with: "\n")
                let bodyData = Data(chunk[headerEnd.upperBound...])
                var name = ""
                var filename: String?
                var contentType = "application/octet-stream"
                for line in headerText.split(separator: "\n") {
                    let lower = line.lowercased()
                    if lower.hasPrefix("content-disposition:") {
                        if let r = line.range(of: "name=\"") {
                            let rest = line[r.upperBound...]
                            if let end = rest.firstIndex(of: "\"") { name = String(rest[..<end]) }
                        }
                        if let r = line.range(of: "filename=\"") {
                            let rest = line[r.upperBound...]
                            if let end = rest.firstIndex(of: "\"") { filename = String(rest[..<end]) }
                        }
                    } else if lower.hasPrefix("content-type:") {
                        if let colon = line.firstIndex(of: ":") {
                            contentType = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                        }
                    }
                }
                if !name.isEmpty {
                    parts.append(WorkerPart(name: name, filename: filename, contentType: contentType, data: bodyData))
                }
            }
            cursor = next.upperBound
        }
        return parts
    }

    // MARK: - 对外能力

    /// 验证令牌能不能读到这个 Worker
    func verify() async throws {
        let (data, response) = try await send(authorized(settingsURL, method: "GET"))
        if (200...299).contains(response.statusCode),
           (Self.jsonObject(data)?["success"] as? Bool) != false {
            return
        }
        let msg = Self.detail(json: Self.jsonObject(data), status: response.statusCode)
        let hint = await tokenStateHint()
        throw CFError.api("读不到这个 Worker（HTTP \(response.statusCode)）：\(msg)\n\(hint)")
    }

    /// 配置从 settings 读、源码从脚本接口读，保存时一起传回去，只改变量
    func loadSnapshot() async throws -> WorkerSnapshot {
        // 1) 设置：拿了 bindings 和 compatibility_date
        let (settingsData, settingsResponse) = try await send(authorized(settingsURL, method: "GET"))
        try ensureOK(data: settingsData, response: settingsResponse)
        guard let root = Self.jsonObject(settingsData),
              let result = root["result"] as? [String: Any],
              let bindings = result["bindings"] as? [[String: Any]] else {
            throw CFError.decode
        }
        guard bindings.contains(where: { ($0["name"] as? String) == "WHITELIST" }) else {
            throw CFError.missingWhitelist
        }
        if bindings.contains(where: { ($0["type"] as? String) == "secret_text" }) {
            throw CFError.hasSecret
        }
        let whitelist = bindings.first { ($0["name"] as? String) == "WHITELIST" }?["text"] as? String ?? ""

        // 2) 不再读线上源码：改用 App 内置的标准脚本
        //    线上源码那一步接口不稳定（405 / 格式不符），读错了还会把脚本传坏。
        let source = Data(EmbeddedWorkerScript.source.utf8)
        guard source.count > 200 else {
            throw CFError.noSource("内置脚本异常，只有 \(source.count) 字节")
        }
        let files = [WorkerPart(name: EmbeddedWorkerScript.fileName,
                                filename: EmbeddedWorkerScript.fileName,
                                contentType: "application/javascript+module",
                                data: source)]

        // 3) 组装 metadata
        var metadata: [String: Any] = ["bindings": bindings]
        metadata["main_module"] = EmbeddedWorkerScript.fileName
        if let date = result["compatibility_date"] as? String {
            metadata["compatibility_date"] = date
        }
        if let flags = result["compatibility_flags"] as? [String], !flags.isEmpty {
            metadata["compatibility_flags"] = flags
        }
        if let observability = result["observability"] as? [String: Any] {
            metadata["observability"] = observability
        }

        return WorkerSnapshot(metadata: metadata, files: files, whitelistText: whitelist)
    }

    /// 上传即部署：配置改好，源码原封不动一起传回去
    func save(whitelist: String, snapshot: WorkerSnapshot) async throws {
        var metadata = snapshot.metadata
        var bindings = snapshot.bindings
        var found = false
        for index in bindings.indices {
            guard (bindings[index]["name"] as? String) == "WHITELIST" else { continue }
            bindings[index]["type"] = "plain_text"
            bindings[index]["text"] = whitelist
            bindings[index].removeValue(forKey: "secret_text")
            found = true
        }
        guard found else { throw CFError.missingWhitelist }

        // 源码必须是实打实的内容，宁可报错也不能传空的上线
        for file in snapshot.files where file.data.count < 60 {
            throw CFError.noSource("脚本内容只有 \(file.data.count) 字节，不敢上传")
        }

        metadata["bindings"] = bindings
        let metadataData = try JSONSerialization.data(withJSONObject: metadata, options: [])

        let boundary = "----LicenseAdminBoundary\(UUID().uuidString)"
        var body = Data()
        func append(_ text: String) {
            if let data = text.data(using: .utf8) { body.append(data) }
        }

        append("--\(boundary)\r\n")
        append("Content-Disposition: form-data; name=\"metadata\"\r\n")
        append("Content-Type: application/json\r\n\r\n")
        body.append(metadataData)
        append("\r\n")

        for file in snapshot.files {
            append("--\(boundary)\r\n")
            let filename = file.filename ?? file.name
            append("Content-Disposition: form-data; name=\"\(file.name)\"; filename=\"\(filename)\"\r\n")
            append("Content-Type: \(file.contentType)\r\n\r\n")
            body.append(file.data)
            append("\r\n")
        }
        append("--\(boundary)--\r\n")

        var request = authorized(scriptURL, method: "PUT")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body

        let (data, response) = try await send(request)
        try ensureOK(data: data, response: response)

        // 新架构下上传只算「建了一个新版本」，还要点名让它上线
        if let result = Self.jsonObject(data)?["result"] as? [String: Any],
           let versionID = result["id"] as? String {
            await deploy(versionID: versionID)
        }
    }

    /// 把刚上传的版本部署到 100%，失败就算了（老的架构上传即生效）
    private func deploy(versionID: String) async {
        var request = authorized(deploymentsURL, method: "POST")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "strategy": "percentage",
            "versions": [["version_id": versionID, "percentage": 100]],
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return }
        request.httpBody = body
        _ = try? await send(request)
    }

    /// 保存完再读一遍，确认真的写进去了
    func readBackWhitelist() async throws -> String {
        let (data, response) = try await send(authorized(settingsURL, method: "GET"))
        try ensureOK(data: data, response: response)
        guard let root = Self.jsonObject(data),
              let result = root["result"] as? [String: Any],
              let bindings = result["bindings"] as? [[String: Any]] else {
            throw CFError.decode
        }
        return bindings.first { ($0["name"] as? String) == "WHITELIST" }?["text"] as? String ?? ""
    }

    /// 读某个 Worker 里一个明文变量的值。
    /// 卡密口令（ADMIN_TOKEN）就存在卡密 Worker 的设置里，这样 App 不用再让用户手输一次。
    func plainBinding(script: String, name: String) async -> String? {
        guard let url = URL(string: "\(Self.base)/accounts/\(Self.accountID)/workers/scripts/\(script)/settings") else {
            return nil
        }
        guard let (data, response) = try? await send(authorized(url, method: "GET")),
              (200...299).contains(response.statusCode) else { return nil }
        guard let root = Self.jsonObject(data),
              let result = root["result"] as? [String: Any],
              let bindings = result["bindings"] as? [[String: Any]] else { return nil }
        guard let binding = bindings.first(where: { ($0["name"] as? String) == name }) else { return nil }
        // 只有 plain_text 能读到 text；secret_text 是读不出来的
        guard let text = binding["text"] as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// 保存后顺手问一下线上 Worker，确认真的生效了
    func checkOnline(device: String) async -> Bool? {
        guard var components = URLComponents(string: "\(Self.checkBase)/check") else { return nil }
        components.queryItems = [URLQueryItem(name: "device", value: device)]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        guard let (data, response) = try? await send(request),
              (200...299).contains(response.statusCode) else { return nil }
        return Self.jsonObject(data)?["ok"] as? Bool
    }
}