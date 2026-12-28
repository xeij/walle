import Foundation
import Security

/// The ElevenLabs API key. It is kept in the login Keychain, where only this app can read it
/// without a prompt, and never in the config file or the log.
enum Secrets {
    private static let service = "local.walle.notch"
    private static let account = "elevenlabs-api-key"

    private static var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: account]
    }

    static func saveKey(_ key: String) -> Bool {
        SecItemDelete(query as CFDictionary)
        guard !key.isEmpty, let data = key.data(using: .utf8) else { return true }
        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "WALLE: ElevenLabs API key"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    static func keychainKey() -> String {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return "" }
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// KEY=value lines, as in a .env file. Only the one name asked for is read.
    static func fromEnvFile(_ file: String, name: String = "ELEVENLABS_API_KEY") -> String {
        let path = (file as NSString).expandingTildeInPath
        guard !file.isEmpty, let text = try? String(contentsOfFile: path, encoding: .utf8) else { return "" }
        for line in text.split(separator: "\n") {
            var entry = line.trimmingCharacters(in: .whitespaces)
            if entry.hasPrefix("export ") { entry = String(entry.dropFirst(7)) }
            let parts = entry.split(separator: "=", maxSplits: 1).map(String.init)
            if parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == name {
                return parts[1].trimmingCharacters(in: CharacterSet(charactersIn: " '\""))
            }
        }
        return ""
    }

    /// The key to use: the environment, then the Keychain, then an env file named in the config,
    /// then the env file readback is set up with. "" if there is none.
    static func elevenLabsKey(config: Config) -> String {
        if let key = ProcessInfo.processInfo.environment["ELEVENLABS_API_KEY"], !key.isEmpty { return key }
        let stored = keychainKey()
        if !stored.isEmpty { return stored }
        let own = fromEnvFile(config.envFile)
        if !own.isEmpty { return own }
        return fromEnvFile(Config.readback().envFile)
    }

    /// A voice id goes into a URL path, so anything but letters and digits is refused.
    static func validVoiceId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 64 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }
}
