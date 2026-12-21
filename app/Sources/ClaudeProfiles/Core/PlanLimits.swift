import CommonCrypto
import CryptoKit
import Foundation
import Security
import SQLite3

// Plan limits: how much of each account's 5-hour and weekly allowance is used,
// and when each resets. Claude Desktop shows this under Settings › Usage; it
// comes from claude.ai, which answers for whichever account a profile is
// signed in to. To ask as that account the app reads the profile's claude.ai
// session cookie, which Electron keeps encrypted with a key in the login
// keychain ("Claude Safe Storage"). macOS asks the user before handing that
// key over. The key and the session stay in memory and go only to claude.ai;
// only the percentages and reset times are saved.

/// One limit window, such as the 5-hour session or the weekly allowance.
struct LimitWindow: Codable, Equatable, Identifiable {
    /// claude.ai's name for it: five_hour, seven_day, seven_day_opus, …
    let key: String
    /// Percent of the allowance used, 0–100 (can briefly read over 100).
    let percent: Double
    let resetsAt: Date?

    var id: String { key }

    var isSession: Bool { key == "five_hour" }
    var isWeekly: Bool { key == "seven_day" }

    /// "5-hour limit", "Weekly limit", "Weekly · Opus".
    var title: String {
        switch key {
        case "five_hour": return "5-hour limit"
        case "seven_day": return "Weekly limit"
        case "extra_usage": return "Extra usage"
        default:
            guard key.hasPrefix("seven_day_") else { return Self.words(key) }
            return "Weekly · " + Self.words(String(key.dropFirst("seven_day_".count)))
        }
    }

    /// "5h", "7d", "Opus" for tight spaces.
    var shortTitle: String {
        switch key {
        case "five_hour": return "5h"
        case "seven_day": return "7d"
        case "extra_usage": return "Extra"
        default:
            return key.hasPrefix("seven_day_") ? Self.words(String(key.dropFirst("seven_day_".count))) : Self.words(key)
        }
    }

    private static func words(_ s: String) -> String {
        let special = ["oauth": "OAuth", "apps": "Apps", "opus": "Opus", "sonnet": "Sonnet", "cowork": "Cowork"]
        return s.split(separator: "_").map { w in special[String(w)] ?? w.prefix(1).uppercased() + w.dropFirst() }
            .joined(separator: " ")
    }

    var clampedPercent: Double { min(max(percent, 0), 100) }
    var isLimited: Bool { percent >= 99.5 }
    var level: Level { percent >= 90 ? .critical : percent >= 75 ? .warning : .normal }
    enum Level { case normal, warning, critical }

    /// Once its reset time has passed the window starts over, so it reads as
    /// empty until the next refresh says otherwise.
    func current(at now: Date) -> LimitWindow {
        guard let r = resetsAt, r <= now else { return self }
        return LimitWindow(key: key, percent: 0, resetsAt: nil)
    }
}

/// Everything claude.ai reported for one account at one moment.
struct PlanLimits: Codable, Equatable {
    var windows: [LimitWindow]
    var fetchedAt: Date

    var session: LimitWindow? { windows.first { $0.isSession } }
    var weekly: LimitWindow? { windows.first { $0.isWeekly } }
    /// Model and feature windows (Opus, Sonnet, …) and extra usage.
    var others: [LimitWindow] { windows.filter { !$0.isSession && !$0.isWeekly } }

    /// The window that's holding this account back, if any: the one used up
    /// that resets last.
    var blocking: LimitWindow? {
        windows.filter { $0.isLimited && $0.key != "extra_usage" }
            .max { ($0.resetsAt ?? .distantFuture) < ($1.resetsAt ?? .distantFuture) }
    }

    /// The highest of the 5-hour and weekly use: how close the account is to
    /// being stopped.
    var pressure: Double { max(session?.percent ?? 0, weekly?.percent ?? 0) }

    func current(at now: Date) -> PlanLimits {
        PlanLimits(windows: windows.map { $0.current(at: now) }, fetchedAt: fetchedAt)
    }

    /// The next moment a window resets, to refresh right after it.
    var nextReset: Date? { windows.compactMap(\.resetsAt).min() }

    /// Windows claude.ai documents in its own usage page. Anything else it
    /// sends (internal code names) stays out of sight.
    static let knownKeys: Set<String> = [
        "five_hour", "seven_day", "seven_day_opus", "seven_day_sonnet", "seven_day_cowork",
        "seven_day_oauth_apps", "extra_usage",
    ]

    /// Reads claude.ai's usage answer: every known window with a numeric
    /// `utilization`. Extra usage counts only when it's turned on.
    static func parse(_ data: Data, at now: Date) throws -> PlanLimits {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LimitsProblem.failed("claude.ai sent an answer this app can't read.")
        }
        var windows: [LimitWindow] = []
        for (key, value) in json {
            guard knownKeys.contains(key), let obj = value as? [String: Any],
                  let percent = number(obj["utilization"]) else { continue }
            if key == "extra_usage", (obj["is_enabled"] as? Bool) != true { continue }
            let reset = (obj["resets_at"] as? String).flatMap(date) ?? (obj["resetsAt"] as? String).flatMap(date)
            windows.append(LimitWindow(key: key, percent: percent, resetsAt: reset))
        }
        guard !windows.isEmpty else { throw LimitsProblem.failed("claude.ai didn't report any limits for this account.") }
        windows.sort { order($0.key) < order($1.key) }
        return PlanLimits(windows: windows, fetchedAt: now)
    }

    private static func order(_ key: String) -> String {
        switch key {
        case "five_hour": return "0"
        case "seven_day": return "1"
        case "extra_usage": return "9"
        default: return "5" + key
        }
    }

    private static func number(_ v: Any?) -> Double? {
        if let n = v as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID() { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// ISO 8601 with or without fractional seconds (claude.ai sends six digits).
    static func date(_ s: String) -> Date? {
        let full = ISO8601DateFormatter()
        full.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = full.date(from: s) { return d }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        if let d = plain.date(from: s) { return d }
        // Trim the fraction to milliseconds, which every formatter accepts.
        if let dot = s.firstIndex(of: ".") {
            var end = s.index(after: dot)
            while end < s.endIndex, s[end].isNumber { end = s.index(after: end) }
            let digits = s[s.index(after: dot)..<end]
            let ms = String(digits.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0)
            return full.date(from: String(s[..<dot]) + "." + ms + s[end...])
        }
        return nil
    }
}

/// Why a profile's limits couldn't be read.
enum LimitsProblem: Error, Codable, Equatable {
    /// macOS asked for the Claude Safe Storage key and the user said no.
    case accessDenied
    /// The profile has no claude.ai session (never signed in, or signed out).
    case signedOut
    case offline
    case failed(String)

    var message: String {
        switch self {
        case .accessDenied: return "Keychain access was declined, so limits can't be read."
        case .signedOut: return "Sign in to see this account's limits."
        case .offline: return "Couldn't reach claude.ai."
        case .failed(let why): return why
        }
    }
}

// MARK: - Keychain

/// The key Electron encrypts cookies with, derived from the "Claude Safe
/// Storage" keychain password. Read once per launch; macOS asks the user the
/// first time (and again after each update of this app, whose ad-hoc
/// signature changes).
enum SafeStorage {
    static let service = "Claude Safe Storage"
    static let account = "Claude Key"

    private static let lock = NSLock()
    private static var cachedKey: Data?

    /// Blocks while macOS shows its prompt, so never call it on the main thread.
    static func key() throws -> Data {
        lock.lock()
        defer { lock.unlock() }
        if let cachedKey { return cachedKey }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess:
            guard let password = item as? Data, !password.isEmpty else {
                throw LimitsProblem.failed("Claude's keychain item is empty.")
            }
            let key = derive(password)
            cachedKey = key
            return key
        case errSecUserCanceled, errSecAuthFailed:
            throw LimitsProblem.accessDenied
        case errSecItemNotFound:
            throw LimitsProblem.failed("Claude's keychain item wasn't found. Open Claude once, then try again.")
        case errSecInteractionNotAllowed:
            throw LimitsProblem.failed("The keychain is locked. Unlock your Mac and try again.")
        default:
            throw LimitsProblem.failed("The keychain answered with error \(status).")
        }
    }

    static var hasKey: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cachedKey != nil
    }

    /// Chromium on macOS: PBKDF2-HMAC-SHA1, salt "saltysalt", 1003 rounds, 16 bytes.
    static func derive(_ password: Data) -> Data {
        var out = Data(count: kCCKeySizeAES128)
        let salt = Array("saltysalt".utf8)
        _ = out.withUnsafeMutableBytes { outPtr in
            password.withUnsafeBytes { pw in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2),
                                     pw.bindMemory(to: CChar.self).baseAddress, password.count,
                                     salt, salt.count,
                                     CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA1), 1003,
                                     outPtr.bindMemory(to: UInt8.self).baseAddress, kCCKeySizeAES128)
            }
        }
        return out
    }
}

// MARK: - Cookies

/// Reads claude.ai cookies from a profile's Electron cookie store.
enum ClaudeCookies {
    struct Session {
        let sessionKey: String
        let organization: String?
    }

    static func session(in dataDir: URL, key: Data) throws -> Session {
        let db = dataDir.appendingPathComponent("Cookies")
        guard FileManager.default.fileExists(atPath: db.path) else { throw LimitsProblem.signedOut }
        var url = URLComponents(url: db, resolvingAgainstBaseURL: false)!
        url.scheme = "file"
        url.query = "immutable=1"
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(url.string, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK else {
            throw LimitsProblem.failed("Couldn't open this profile's cookies.")
        }
        let now = Int64((Date().timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
        let sql = """
            SELECT name, host_key, value, encrypted_value FROM cookies
            WHERE host_key IN ('.claude.ai', 'claude.ai') AND name IN ('sessionKey', 'lastActiveOrg')
              AND (expires_utc = 0 OR expires_utc > ?1)
            ORDER BY last_access_utc DESC
            """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else {
            throw LimitsProblem.failed("Couldn't read this profile's cookies.")
        }
        sqlite3_bind_int64(stmt, 1, now)
        var found: [String: String] = [:]
        while sqlite3_step(stmt) == SQLITE_ROW {
            let name = String(cString: sqlite3_column_text(stmt, 0))
            guard found[name] == nil else { continue }
            let host = String(cString: sqlite3_column_text(stmt, 1))
            if let plain = sqlite3_column_text(stmt, 2), plain.pointee != 0 {
                found[name] = String(cString: plain)
            } else if let bytes = sqlite3_column_blob(stmt, 3) {
                let blob = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 3)))
                if let value = decrypt(blob, host: host, key: key) { found[name] = value }
            }
        }
        guard let session = found["sessionKey"], !session.isEmpty else { throw LimitsProblem.signedOut }
        let org = found["lastActiveOrg"].flatMap { isUUID($0) ? $0 : nil }
        return Session(sessionKey: session, organization: org)
    }

    /// Chromium "v10" cookie: AES-128-CBC, IV of 16 spaces. Newer stores put a
    /// SHA-256 of the host in front of the value, which is dropped here.
    static func decrypt(_ blob: Data, host: String, key: Data) -> String? {
        guard blob.count > 3, blob.prefix(3) == Data("v10".utf8) else { return nil }
        let payload = blob.dropFirst(3)
        guard let plain = aes(CCOperation(kCCDecrypt), Data(payload), key: key) else { return nil }
        var value = plain
        let digest = Data(SHA256.hash(data: Data(host.utf8)))
        if value.count >= 32, value.prefix(32) == digest { value = value.dropFirst(32) }
        return String(data: Data(value), encoding: .utf8)
    }

    static func aes(_ op: CCOperation, _ input: Data, key: Data) -> Data? {
        let iv = [UInt8](repeating: 0x20, count: kCCBlockSizeAES128)
        var out = Data(count: input.count + kCCBlockSizeAES128)
        var moved = 0
        let outCount = out.count
        let status = out.withUnsafeMutableBytes { outPtr in
            input.withUnsafeBytes { inPtr in
                key.withUnsafeBytes { keyPtr in
                    CCCrypt(op, CCAlgorithm(kCCAlgorithmAES), CCOptions(kCCOptionPKCS7Padding),
                            keyPtr.baseAddress, key.count, iv,
                            inPtr.baseAddress, input.count,
                            outPtr.baseAddress, outCount, &moved)
                }
            }
        }
        guard status == kCCSuccess else { return nil }
        return out.prefix(moved)
    }

    static func isUUID(_ s: String) -> Bool { UUID(uuidString: s) != nil }
}

// MARK: - claude.ai

enum PlanLimitsClient {
    private static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.timeoutIntervalForRequest = 20
        return URLSession(configuration: c)
    }()

    /// Reads the limits of the account `profile` is signed in to.
    static func fetch(_ profile: Profile, now: @escaping () -> Date = Date.init) async throws -> PlanLimits {
        // The keychain may hold this call for as long as its prompt is up.
        let key = try await withCheckedThrowingContinuation { (done: CheckedContinuation<Data, Error>) in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(with: Result { try SafeStorage.key() }) }
        }
        let cookie = try ClaudeCookies.session(in: profile.dataDir, key: key)
        let org: String
        if let o = cookie.organization {
            org = o
        } else {
            org = try await organization(cookie)
        }
        let data = try await get("/api/organizations/\(org)/usage", cookie)
        return try PlanLimits.parse(data, at: now())
    }

    /// The account's chat organization, for stores without lastActiveOrg.
    private static func organization(_ cookie: ClaudeCookies.Session) async throws -> String {
        let data = try await get("/api/organizations", cookie)
        guard let list = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw LimitsProblem.failed("claude.ai sent an answer this app can't read.")
        }
        let chat = list.first { (($0["capabilities"] as? [String]) ?? []).contains("chat") } ?? list.first
        guard let id = chat?["uuid"] as? String, ClaudeCookies.isUUID(id) else {
            throw LimitsProblem.failed("This account has no Claude organization.")
        }
        return id
    }

    private static func get(_ path: String, _ cookie: ClaudeCookies.Session) async throws -> Data {
        var request = URLRequest(url: URL(string: "https://claude.ai" + path)!)
        var cookies = "sessionKey=\(cookie.sessionKey)"
        if let org = cookie.organization { cookies += "; lastActiveOrg=\(org)" }
        request.setValue(cookies, forHTTPHeaderField: "Cookie")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("ClaudeProfiles/\(AppInfo.version)", forHTTPHeaderField: "User-Agent")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch let e as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut,
                                           .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed].contains(e.code) {
            throw LimitsProblem.offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200: return data
        case 401: throw LimitsProblem.signedOut
        case 403:
            // claude.ai answers 403 with a JSON error for a dead session;
            // Cloudflare's challenge page is HTML.
            if let text = String(data: data, encoding: .utf8), text.contains("permission_error") || text.contains("session") {
                throw LimitsProblem.signedOut
            }
            throw LimitsProblem.failed("claude.ai refused the request (403).")
        case 429: throw LimitsProblem.failed("claude.ai asked to slow down. Trying again later.")
        default: throw LimitsProblem.failed("claude.ai answered with an error (\(status)).")
        }
    }
}

// MARK: - Saved copy

/// Last known limits per profile, so they show at launch before the first
/// refresh. Holds percentages and times only.
enum LimitsFile {
    static var url: URL { Paths.toolDir.appendingPathComponent("plan-limits.json") }

    static func load() -> [String: PlanLimits] {
        guard let data = try? Data(contentsOf: url) else { return [:] }
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return (try? d.decode([String: PlanLimits].self, from: data)) ?? [:]
    }

    static func save(_ limits: [String: PlanLimits]) {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        guard let data = try? e.encode(limits) else { return }
        try? FileManager.default.createDirectory(at: Paths.toolDir, withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

// MARK: - Wording

enum ResetTime {
    /// "2h 14m", "38m", "<1m", or "Fri 9 AM" when a day or more away.
    static func short(_ date: Date, now: Date = Date()) -> String {
        let s = date.timeIntervalSince(now)
        if s <= 0 { return "now" }
        if s < 60 { return "<1m" }
        if s < 86_400 {
            let m = Int((s / 60).rounded(.up))
            return m < 60 ? "\(m)m" : "\(m / 60)h \(m % 60)m"
        }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEE j")
        return f.string(from: date)
    }

    /// "in 2h 14m" within a day, else "Fri 9 AM": reads after "Back".
    static func back(_ date: Date, now: Date = Date()) -> String {
        let s = date.timeIntervalSince(now)
        return s < 86_400 ? (s <= 0 ? "now" : "in " + short(date, now: now)) : short(date, now: now)
    }

    /// "Resets in 2 hr 14 min, at 3:40 PM" / "Resets Friday at 9:00 AM".
    static func long(_ date: Date, now: Date = Date()) -> String {
        let s = date.timeIntervalSince(now)
        if s <= 0 { return "Resetting now" }
        let time = date.formatted(date: .omitted, time: .shortened)
        if s < 86_400 {
            let f = DateComponentsFormatter()
            f.allowedUnits = s < 3600 ? [.minute] : [.hour, .minute]
            f.unitsStyle = .short
            let span = f.string(from: s < 60 ? 60 : s.rounded(.up)) ?? ""
            let sameDay = Calendar.current.isDate(date, inSameDayAs: now)
            return "Resets in \(span), at \(time)" + (sameDay ? "" : " tomorrow")
        }
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate(s < 6 * 86_400 ? "EEEE" : "EEE MMM d")
        return "Resets \(f.string(from: date)) at \(time)"
    }
}
