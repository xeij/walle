import Foundation

/// `WALLE setup`: a few questions in the terminal, then the config file and the Keychain are written.
enum Setup {
    private static func ask(_ question: String, default fallback: String = "") -> String {
        print(fallback.isEmpty ? "\(question): " : "\(question) [\(fallback)]: ", terminator: "")
        guard let line = readLine() else { print(""); return fallback }
        let answer = line.trimmingCharacters(in: .whitespaces)
        return answer.isEmpty ? fallback : answer
    }

    private static func yes(_ question: String, default fallback: Bool) -> Bool {
        let answer = ask(question + (fallback ? " (Y/n)" : " (y/N)")).lowercased()
        return answer.isEmpty ? fallback : answer.hasPrefix("y")
    }

    private static func choose(_ title: String, _ options: [String], default fallback: Int = 0) -> Int {
        print("\n\(title)")
        for (i, option) in options.enumerated() { print("  \(i + 1). \(option)") }
        while true {
            let answer = ask("Choice", default: String(fallback + 1))
            if let n = Int(answer), (1...options.count).contains(n) { return n - 1 }
            print("Type a number from 1 to \(options.count).")
        }
    }

    private static func get(_ path: String, key: String) -> Any? {
        guard let url = URL(string: "https://api.elevenlabs.io/v1" + path) else { return nil }
        var request = URLRequest(url: url, timeoutInterval: 15)
        request.setValue(key, forHTTPHeaderField: "xi-api-key")
        var result: Any?
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: request) { data, response, _ in
            if (response as? HTTPURLResponse)?.statusCode == 200, let data {
                result = try? JSONSerialization.jsonObject(with: data)
            }
            done.signal()
        }.resume()
        done.wait()
        return result
    }

    static func run() -> Never {
        var config = Config.load()
        print("WALLE setup\n")

        if let claude = Brain.findClaude(config.claudePath) {
            print("Brain: Claude Code at \(claude).")
        } else {
            print("Brain: the `claude` command was not found. Install Claude Code (https://code.claude.com), sign in")
            print("by running `claude` once, then run this setup again or set claudePath in the config file.")
        }
        let models = ["haiku", "sonnet", "opus"]
        let notes = ["haiku: quickest answers", "sonnet: slower, better at hard questions", "opus: slowest, most capable"]
        config.model = models[choose("Which model answers?", notes, default: models.firstIndex(of: config.model) ?? 0)]

        let shared = Config.readback()
        var voices = ["ElevenLabs, with your own API key", "The Mac's built-in voice (free, nothing leaves the Mac)", "No voice, text only"]
        let hasShared = !shared.voiceId.isEmpty && !Secrets.fromEnvFile(shared.envFile).isEmpty
        if hasShared { voices.append("The ElevenLabs voice readback already uses on this Mac") }
        switch choose("How should he speak?", voices, default: hasShared ? 3 : 0) {
        case 0:
            setUpElevenLabs(&config)
        case 1:
            config.voice = true
            config.elevenLabs = false
        case 2:
            config.voice = false
        default:
            config.voice = true
            config.elevenLabs = true
            config.voiceId = ""
            config.envFile = ""
            _ = Secrets.saveKey("")
        }

        print("")
        config.seeWindow = yes("Let him see the window you are using? Each question then sends a screenshot of it to Claude", default: config.seeWindow)
        config.webSearch = yes("Let him search the web?", default: config.webSearch)
        config.openAtLogin = yes("Open him when you log in, so he is always there?", default: true)

        let keys: [(String, Int, [String])] = [("Ctrl+Opt+Space", 49, ["control", "option"]), ("Opt+Space", 49, ["option"]),
                                               ("Ctrl+Opt+J", 38, ["control", "option"]), ("Cmd+Shift+J", 38, ["command", "shift"])]
        let current = keys.firstIndex { $0.1 == config.hotkeyKeyCode && $0.2 == config.hotkeyModifiers } ?? 0
        let picked = keys[choose("Hotkey (tap to type, hold to talk)", keys.map { $0.0 }, default: current)]
        config.hotkeyKeyCode = picked.1
        config.hotkeyModifiers = picked.2

        config.save()
        print("\nSaved \(Config.file.path).")
        print("To open him any time, type: walle   (also: walle quit, walle restart, walle setup)")
        print("On first use macOS asks for Screen Recording (to see your window) and Microphone and Speech")
        print("Recognition (to hear you). After allowing Screen Recording, quit and reopen WALLE once.")
        exit(0)
    }

    private static func setUpElevenLabs(_ config: inout Config) {
        print("\nAn API key comes from elevenlabs.io: Developers, then API keys. It is stored in your Keychain.")
        while true {
            guard let typed = getpass("API key (hidden, Enter to skip): ") else { break }
            let key = String(cString: typed).trimmingCharacters(in: .whitespacesAndNewlines)
            if key.isEmpty { break }
            guard let root = get("/voices", key: key) as? [String: Any], let list = root["voices"] as? [[String: Any]],
                  !list.isEmpty else {
                print("That key was not accepted, or it cannot list voices. Try again.")
                continue
            }
            let found = list.compactMap { v -> (String, String)? in
                guard let id = v["voice_id"] as? String, let name = v["name"] as? String, Secrets.validVoiceId(id) else { return nil }
                return (id, name)
            }.prefix(25)
            let preferred = found.firstIndex { $0.1.lowercased().hasPrefix("jessica") } ?? 0
            let voice = Array(found)[choose("Which voice?", found.map { $0.1 }, default: preferred)]
            guard Secrets.saveKey(key) else {
                print("The key could not be saved to the Keychain. Using the Mac's voice instead.")
                break
            }
            config.voice = true
            config.elevenLabs = true
            config.voiceId = voice.0
            config.envFile = ""
            print("Voice: \(voice.1).")
            return
        }
        print("No key given. Using the Mac's built-in voice.")
        config.voice = true
        config.elevenLabs = false
    }
}
