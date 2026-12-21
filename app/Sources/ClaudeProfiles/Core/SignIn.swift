import Foundation
import SQLite3

/// Whether a profile is signed in to Claude, read from the claude.ai
/// `sessionKey` cookie in its Electron cookie store. Only the cookie's name
/// and expiry are read; its value stays encrypted and is never touched.
enum SignIn {
    enum State: Equatable {
        case signedIn
        case signedOut
        /// Never launched, or the cookie store couldn't be read right now.
        case unknown
    }

    static func state(of dataDir: URL) -> State {
        let db = dataDir.appendingPathComponent("Cookies")
        guard FileManager.default.fileExists(atPath: db.path) else { return .unknown }
        // immutable=1: read without taking a lock, so a running Claude is
        // never blocked or disturbed.
        var url = URLComponents(url: db, resolvingAgainstBaseURL: false)!
        url.scheme = "file"
        url.query = "immutable=1"
        var handle: OpaquePointer?
        defer { sqlite3_close(handle) }
        guard sqlite3_open_v2(url.string, &handle, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil) == SQLITE_OK
        else { return .unknown }

        // Chromium stores expiry as microseconds since 1601-01-01; 0 means a
        // session cookie.
        let now = Int64((Date().timeIntervalSince1970 + 11_644_473_600) * 1_000_000)
        let sql = """
            SELECT COUNT(*) FROM cookies
            WHERE host_key IN ('.claude.ai', 'claude.ai') AND name = 'sessionKey'
              AND (expires_utc = 0 OR expires_utc > ?1)
            """
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(handle, sql, -1, &stmt, nil) == SQLITE_OK else { return .unknown }
        sqlite3_bind_int64(stmt, 1, now)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return .unknown }
        return sqlite3_column_int64(stmt, 0) > 0 ? .signedIn : .signedOut
    }

    /// Known states by profile id; unknown ones are left out.
    static func states(_ profiles: [Profile]) -> [String: State] {
        var out: [String: State] = [:]
        for p in profiles {
            let s = state(of: p.dataDir)
            if s != .unknown { out[p.id] = s }
        }
        return out
    }
}
