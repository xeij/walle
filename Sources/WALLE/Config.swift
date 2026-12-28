import Foundation

/// Settings, kept in ~/.config/walle/config.json. Every key is optional in the file.
struct Config: Codable {
    var model = "haiku"            // any name the `claude` command accepts
    var voice = true               // speak answers aloud
    var seeWindow = true           // attach a screenshot of the front window to each question
    var webSearch = true           // let him search the web
    var memory = true              // keep a notebook about the person and learn how they talk
    var openAtLogin = false        // start with the Mac, so he is always in the notch
    var hotkeyKeyCode = 49         // space
    var hotkeyModifiers = ["control", "option"]
    var elevenLabs = true          // false: always the Mac's own voice
    var voiceId = ""               // ElevenLabs voice. Empty: the one readback uses
    var voiceModel = "eleven_flash_v2_5"
    var voiceCostPerChar = 0.5
    var envFile = ""               // file holding ELEVENLABS_API_KEY. Empty: the one readback uses
    var reserve = -1               // ElevenLabs credits to leave untouched. -1: readback's reserve
    var robotVoice = true          // play the ElevenLabs voice through a friendly robot effect
    var robotPitch = 250.0         // how much higher the robot speaks, in cents (100 is one semitone)
    var robotSpeed = 1.12          // how fast the robot voice talks; 1 is the voice as recorded
    var robotMetal = 0.5           // 0 to 1, how strong the metallic ring is
    var claudePath = ""            // empty: looked up in the usual places

    static let dir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/walle")
    static let file = dir.appendingPathComponent("config.json")

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        voice = try c.decodeIfPresent(Bool.self, forKey: .voice) ?? d.voice
        seeWindow = try c.decodeIfPresent(Bool.self, forKey: .seeWindow) ?? d.seeWindow
        webSearch = try c.decodeIfPresent(Bool.self, forKey: .webSearch) ?? d.webSearch
        memory = try c.decodeIfPresent(Bool.self, forKey: .memory) ?? d.memory
        openAtLogin = try c.decodeIfPresent(Bool.self, forKey: .openAtLogin) ?? d.openAtLogin
        hotkeyKeyCode = try c.decodeIfPresent(Int.self, forKey: .hotkeyKeyCode) ?? d.hotkeyKeyCode
        hotkeyModifiers = try c.decodeIfPresent([String].self, forKey: .hotkeyModifiers) ?? d.hotkeyModifiers
        elevenLabs = try c.decodeIfPresent(Bool.self, forKey: .elevenLabs) ?? d.elevenLabs
        voiceId = try c.decodeIfPresent(String.self, forKey: .voiceId) ?? d.voiceId
        voiceModel = try c.decodeIfPresent(String.self, forKey: .voiceModel) ?? d.voiceModel
        voiceCostPerChar = try c.decodeIfPresent(Double.self, forKey: .voiceCostPerChar) ?? d.voiceCostPerChar
        envFile = try c.decodeIfPresent(String.self, forKey: .envFile) ?? d.envFile
        reserve = try c.decodeIfPresent(Int.self, forKey: .reserve) ?? d.reserve
        robotVoice = try c.decodeIfPresent(Bool.self, forKey: .robotVoice) ?? d.robotVoice
        robotPitch = try c.decodeIfPresent(Double.self, forKey: .robotPitch) ?? d.robotPitch
        robotSpeed = try c.decodeIfPresent(Double.self, forKey: .robotSpeed) ?? d.robotSpeed
        robotMetal = try c.decodeIfPresent(Double.self, forKey: .robotMetal) ?? d.robotMetal
        claudePath = try c.decodeIfPresent(String.self, forKey: .claudePath) ?? d.claudePath
    }

    static func load() -> Config {
        guard let data = try? Data(contentsOf: file), let cfg = try? JSONDecoder().decode(Config.self, from: data) else {
            return Config()
        }
        return cfg
    }

    func save() {
        let fm = FileManager.default
        try? fm.createDirectory(at: Config.dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(self) else { return }
        try? data.write(to: Config.file, options: .atomic)
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: Config.file.path)  // readable by this user only
    }

    /// The voice readback is set up with, so both speak as the same WALLE.
    struct Shared { var voiceId = "", envFile = "", reserve = 0 }

    static func readback() -> Shared {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".config/readback/config.json")
        guard let data = try? Data(contentsOf: url),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let el = root["elevenlabs"] as? [String: Any] else { return Shared() }
        return Shared(voiceId: el["voice_id"] as? String ?? "", envFile: el["env_file"] as? String ?? "",
                      reserve: el["reserve"] as? Int ?? 0)
    }
}

func log(_ message: String) {
    let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/WALLE.log")
    let stamp = ISO8601DateFormatter().string(from: Date())
    guard let data = "\(stamp) \(message)\n".data(using: .utf8) else { return }
    if let handle = try? FileHandle(forWritingTo: url) {
        handle.seekToEndOfFile()
        handle.write(data)
        try? handle.close()
    } else {
        try? data.write(to: url)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
