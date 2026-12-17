import Foundation
import Security
import SQLite3

struct KeychainStore {
    private static var service:String { Bundle.main.bundleIdentifier ?? "org.fridaymac.FRIDAY" }
    private static func account(_ provider:ProviderKind) -> String {
        provider == .compatible ? provider.rawValue+"@"+(UserDefaults.standard.string(forKey:"compatibleBase") ?? "") : provider.rawValue
    }
    static func read(_ provider: ProviderKind) throws -> String {
        if provider == .ollama { return "" }
        return try read(account:account(provider))
    }
    static func read(account:String) throws -> String {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var value: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &value)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = value as? Data, let string = String(data: data, encoding: .utf8) else { throw StoreError.keychain(status) }
        return string
    }
    static func save(_ key: String, provider: ProviderKind) throws {
        try save(key,account:account(provider))
    }
    static func save(_ key:String, account:String) throws {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        if key.isEmpty {
            let status = SecItemDelete(query as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw StoreError.keychain(status) }
            return
        }
        let data = Data(key.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if status == errSecItemNotFound {
            var item = query; item[kSecValueData as String] = data; item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw StoreError.keychain(added) }
        } else if status != errSecSuccess { throw StoreError.keychain(status) }
    }
}
enum StoreError: LocalizedError {
    case database, keychain(OSStatus)
    var errorDescription: String? { switch self { case .database: "Local history storage failed. Check available space and folder permissions."; case .keychain(let status): "Keychain operation failed (\(status)). Unlock your login keychain and try again." } }
}
actor HistoryStore {
    private final class Handle { var pointer:OpaquePointer?; deinit { if let pointer { sqlite3_close(pointer) } } }
    private let handle = Handle()
    private var db:OpaquePointer? { handle.pointer }
    init(testDirectory:URL? = nil) throws {
        let directory = try testDirectory ?? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true).appendingPathComponent("FRIDAY", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let path = directory.appendingPathComponent("history.sqlite").path
        guard sqlite3_open(path, &handle.pointer) == SQLITE_OK else { throw StoreError.database }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: path)
        guard sqlite3_exec(handle.pointer, "PRAGMA secure_delete=ON; CREATE TABLE IF NOT EXISTS messages (id TEXT PRIMARY KEY, payload BLOB NOT NULL);", nil, nil, nil) == SQLITE_OK else { throw StoreError.database }
    }
    func load() throws -> [ChatMessage] {
        var stmt: OpaquePointer?; defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT payload FROM (SELECT rowid, payload FROM messages ORDER BY rowid DESC LIMIT 200) ORDER BY rowid ASC", -1, &stmt, nil) == SQLITE_OK else { throw StoreError.database }
        var result: [ChatMessage] = []
        var status = sqlite3_step(stmt)
        while status == SQLITE_ROW {
            if let bytes = sqlite3_column_blob(stmt, 0) {
                let data = Data(bytes: bytes, count: Int(sqlite3_column_bytes(stmt, 0)))
                result.append(try JSONDecoder().decode(ChatMessage.self, from: data))
            }
            status = sqlite3_step(stmt)
        }
        guard status == SQLITE_DONE else { throw StoreError.database }
        return result
    }
    func add(_ message: ChatMessage) throws {
        var stmt: OpaquePointer?; defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "INSERT INTO messages(id,payload) VALUES(?,?)", -1, &stmt, nil) == SQLITE_OK else { throw StoreError.database }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
        _ = message.id.uuidString.withCString { sqlite3_bind_text(stmt, 1, $0, -1, transient) }
        let data = try JSONEncoder().encode(message)
        _ = data.withUnsafeBytes { sqlite3_bind_blob(stmt, 2, $0.baseAddress, Int32(data.count), transient) }
        guard sqlite3_step(stmt) == SQLITE_DONE else { throw StoreError.database }
        guard sqlite3_exec(db, "DELETE FROM messages WHERE rowid NOT IN (SELECT rowid FROM messages ORDER BY rowid DESC LIMIT 200)", nil, nil, nil) == SQLITE_OK else { throw StoreError.database }
    }
    func clear() throws {
        guard sqlite3_exec(db, "DELETE FROM messages; VACUUM;", nil, nil, nil) == SQLITE_OK else { throw StoreError.database }
    }
}

extension KeychainStore {
    static func presence(_ provider:ProviderKind) -> String {
        presence(account:account(provider))
    }
    static func presence(account:String) -> String {
        let q:[String:Any] = [kSecClass as String:kSecClassGenericPassword,kSecAttrService as String:service,kSecAttrAccount as String:account,kSecReturnAttributes as String:true,kSecMatchLimit as String:kSecMatchLimitOne]
        let code = SecItemCopyMatching(q as CFDictionary,nil)
        return code == errSecSuccess ? "Key saved" : code == errSecItemNotFound ? "No key saved" : "Keychain unavailable"
    }
}
