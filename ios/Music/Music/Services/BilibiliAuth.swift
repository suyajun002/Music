// 用途：B站登录态。登录在 App 内 WKWebView 完成，成功后只把 cookie 存进钥匙串；
// 列表和日志都不打印 SESSDATA。
import Foundation

struct BilibiliConfig {
    /// `www.bilibili.com` / `m.bilibili.com` 由后缀覆盖；`b23.tv` 是分享短链。
    var hostSuffixes = ["bilibili.com", "b23.tv"]
    var apiBase = "https://api.bilibili.com"
    var webBase = "https://www.bilibili.com"
    var loginURL = URL(string: "https://passport.bilibili.com/login")!
    var userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"
    var referer = "https://www.bilibili.com/"
    var requestTimeout: TimeInterval = 30
}

/// 钥匙串里的登录 cookie。只存 name → value，读的时候拼成 Cookie 请求头。
enum BilibiliCookieStore {
    static let key = "bilibili.cookies"

    static func save(_ cookies: [HTTPCookie]) {
        var values: [String: String] = [:]
        for cookie in cookies where cookie.domain.hasSuffix("bilibili.com") {
            values[cookie.name] = cookie.value
        }
        guard values["SESSDATA"] != nil else { return }
        guard let data = try? JSONEncoder().encode(values),
              let text = String(data: data, encoding: .utf8)
        else { return }
        KeychainStore.set(text, forKey: key)
    }

    static func clear() {
        KeychainStore.set(nil, forKey: key)
    }

    static func values() -> [String: String] {
        guard let text = KeychainStore.string(forKey: key),
              let data = text.data(using: .utf8),
              let values = try? JSONDecoder().decode([String: String].self, from: data)
        else { return [:] }
        return values
    }

    static var hasCookies: Bool {
        values()["SESSDATA"] != nil
    }

    /// Cookie 请求头。没有登录态返回 nil。
    static func header() -> String? {
        var values = values()
        guard values["SESSDATA"] != nil else { return nil }
        // 普通视频接口缺少 buvid3 时容易被 412 风控；首次使用时补一个稳定标识。
        if values["buvid3"] == nil {
            values["buvid3"] = UUID().uuidString + "infoc"
            if let data = try? JSONEncoder().encode(values),
               let text = String(data: data, encoding: .utf8) {
                KeychainStore.set(text, forKey: key)
            }
        }
        return values.keys.sorted()
            .map { "\($0)=\(values[$0] ?? "")" }
            .joined(separator: "; ")
    }
}

struct BilibiliAccount: Equatable {
    let mid: Int
    let uname: String
    let vipStatus: Int
    let vipDueDate: Date?

    var isVIP: Bool { vipStatus == 1 }

    var vipText: String {
        guard isVIP else { return "未开通大会员" }
        guard let vipDueDate else { return "大会员" }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return "大会员 · 到期 \(formatter.string(from: vipDueDate))"
    }
}

enum BilibiliAuthError: LocalizedError {
    case notLoggedIn
    case apiFailed(String)

    var errorDescription: String? {
        switch self {
        case .notLoggedIn: return "还没登录 B 站：去设置 → B 站登录，登录后再试"
        case .apiFailed(let detail): return "B 站登录状态检查失败：\(detail)"
        }
    }
}

@MainActor
final class BilibiliAuthStore: ObservableObject {
    static let shared = BilibiliAuthStore()

    @Published private(set) var account: BilibiliAccount?
    @Published private(set) var hasCookies = BilibiliCookieStore.hasCookies
    @Published private(set) var lastError: String?
    @Published private(set) var isChecking = false

    private init() {}

    func save(cookies: [HTTPCookie]) {
        BilibiliCookieStore.save(cookies)
        hasCookies = BilibiliCookieStore.hasCookies
        lastError = nil
    }

    func clear() {
        BilibiliCookieStore.clear()
        hasCookies = false
        account = nil
        lastError = nil
    }

    func refreshAccount() async {
        guard hasCookies else {
            account = nil
            lastError = nil
            return
        }
        isChecking = true
        defer { isChecking = false }
        do {
            account = try await Self.fetchAccount()
            lastError = nil
        } catch {
            account = nil
            lastError = (error as? LocalizedError)?.errorDescription ?? "登录状态检查失败"
        }
    }

    private static func fetchAccount() async throws -> BilibiliAccount {
        let config = BilibiliConfig()
        guard let cookie = BilibiliCookieStore.header() else {
            throw BilibiliAuthError.notLoggedIn
        }
        guard let url = URL(string: "\(config.apiBase)/x/web-interface/nav") else {
            throw BilibiliAuthError.apiFailed("地址无效")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = config.requestTimeout
        request.setValue(config.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(config.referer, forHTTPHeaderField: "Referer")
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        let (data, _) = try await URLSession.shared.data(for: request)
        let response = try JSONDecoder().decode(NavResponse.self, from: data)
        guard response.code == 0, let payload = response.data, payload.isLogin else {
            if response.code == -101 { throw BilibiliAuthError.notLoggedIn }
            throw BilibiliAuthError.apiFailed(response.message ?? "code \(response.code)")
        }
        let due = payload.vipDueDate.map {
            Date(timeIntervalSince1970: Double($0) / 1000)
        }
        return BilibiliAccount(
            mid: payload.mid ?? 0,
            uname: payload.uname ?? "已登录",
            vipStatus: payload.vipStatus ?? 0,
            vipDueDate: due
        )
    }
}

private struct NavResponse: Decodable {
    let code: Int
    let message: String?
    let data: NavData?
}

private struct NavData: Decodable {
    let isLogin: Bool
    let uname: String?
    let mid: Int?
    let vipStatus: Int?
    let vipDueDate: Int64?
}
