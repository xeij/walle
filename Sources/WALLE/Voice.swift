import AVFoundation
import AppKit
import AudioToolbox

/// Seconds since a question was asked, for the timing lines in the log.
struct Lap: Sendable {
    let start = Date()
    func mark(_ what: String) { log(String(format: "+%.2fs %@", Date().timeIntervalSince(start), what)) }
}

/// Speaks answers in the ElevenLabs voice readback uses, or in the Mac's own voice when
/// ElevenLabs is not set up, fails, or is down to its credit reserve. The ElevenLabs voice is
/// played through a light robot effect (config: robotVoice, robotPitch, robotMetal); the Mac's
/// voice is left as it is.
///
/// An answer is fed in while it is still being written: `begin`, then `feed` each time the text
/// grows, then `feed(final: true)`. ElevenLabs audio is played as it downloads, and every piece
/// goes onto one player in order, so pieces follow each other with no gap and no overlap.
@MainActor
final class Voice: NSObject, AVSpeechSynthesizerDelegate {
    var onLevel: (Double) -> Void = { _ in }   // 0 to 1, how loud the voice is right now
    var onFinish: () -> Void = {}              // once per answer, when all of it has been spoken

    // The answer being spoken.
    private var config = Config()
    private var lap = Lap()
    private var generation = 0                 // goes up on stop(), so work for an older answer drops itself
    private var active = false                 // between begin() and the end of the speech
    private var open = false                   // more text may still come
    private var latest = ""                    // the cleaned answer so far
    private var sent = ""                      // how much of `latest` has been handed to a voice
    private var sentenceSeen: Date?            // when the first whole sentence showed up
    private var pending: [String] = []         // pieces waiting for the one before them to be requested
    private var worker: Task<Void, Never>?
    private var useSystem = false              // the rest of this answer goes to the Mac's voice
    private var firstText = false, firstSound = false

    // ElevenLabs.
    private var key = "", voiceId = "", reserve = 0
    private var creditsLeft: Int?
    private var creditsChecked = Date.distantPast
    private var creditCheck: Task<Void, Never>?
    private var spentDuringCheck = 0

    // Playing.
    private let engine = AVAudioEngine()
    private let node = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
    private let pitch = AVAudioUnitTimePitch()        // the robot voice: a little higher...
    private let comb = AVAudioUnitDelay()             // ...with a short echo that rings like metal
    private var chain: [Double]?                      // the robot settings the engine is wired for
    private var tail = 0.0                            // seconds the effect rings on after the last sound
    private var queuedEnd: AVAudioFramePosition = 0   // where the queued sound ends, in frames since the node started
    private var power: [Float] = []                   // loudness of the queued sound, one sum of squares per `window` frames
    private let window = 2048
    private let system = AVSpeechSynthesizer()
    private var systemPending: Set<ObjectIdentifier> = []
    private var meter: Timer?

    override init() {
        super.init()
        system.delegate = self
        // The credit count takes over a second to fetch, so it is fetched now and again in the
        // background at each question, never while an answer waits to be spoken.
        resolve(Config.load())
        refreshCredits()
        DispatchQueue.main.async { [weak self] in self?.wire(Config.load()) }
    }

    var isSpeaking: Bool { active }

    /// True from begin() until the final text has been fed.
    var expecting: Bool { active && open }

    func stop() {
        generation += 1
        active = false
        open = false
        worker?.cancel()
        worker = nil
        pending = []
        systemPending = []
        if chain != nil { node.stop() }
        engine.stop()
        if system.isSpeaking { system.stopSpeaking(at: .immediate) }
        meter?.invalidate()
        meter = nil
        onLevel(0)
    }

    /// Speaks a finished text.
    func speak(_ text: String, config: Config) {
        begin(config: config)
        feed(text, final: true)
    }

    /// Call when a question is asked: gets the player and the connection ready while the answer is written.
    func begin(config: Config, lap: Lap = Lap()) {
        stop()
        self.config = config
        self.lap = lap
        active = true
        open = true
        latest = ""
        sent = ""
        sentenceSeen = nil
        useSystem = false
        firstText = false
        firstSound = false
        queuedEnd = 0
        power = []
        resolve(config)
        refreshCredits()
        wire(config)
        if !key.isEmpty, !voiceId.isEmpty {
            do {
                try engine.start()
                node.play()
            } catch {
                log("voice: the sound engine did not start: \(error.localizedDescription)")
                useSystem = true
            }
        }
        meter = Timer.scheduledTimer(withTimeInterval: 0.07, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
    }

    /// Takes the answer so far, or the whole answer with `final`. True once some of it has gone to a voice.
    ///
    /// Before the final text only whole sentences are spoken, and only when (1) another sentence has
    /// begun after them, so a lone "let me look that up" before a web search stays silent, and
    /// (2) the answer is still being written 0.4s later, so a short answer goes out as one request
    /// and sounds exactly as before. If a new message replaces the text anyway, what was said is
    /// allowed to end and the new text is spoken from its start.
    @discardableResult
    func feed(_ text: String, final: Bool = false) -> Bool {
        guard active, open else { return active && !sent.isEmpty }
        let clean = Voice.speakable(text)
        if !firstText, !clean.isEmpty {
            firstText = true
            lap.mark("first text")
        }
        if !final, latest.hasPrefix(clean) { return !sent.isEmpty }   // an older, shorter update arriving late
        if !clean.hasPrefix(latest) { sentenceSeen = nil }             // new words replaced the old ones
        latest = clean
        if !clean.hasPrefix(sent) {
            log("voice: the answer changed after \(sent.count) spoken characters, starting over")
            pending = []
            sent = ""
            sentenceSeen = nil
        }
        if final {
            open = false
            lap.mark("final text, \(clean.count) characters to speak")
            enqueue(upTo: clean.count)
        } else {
            advance()
        }
        return !sent.isEmpty
    }

    /// Hands over the whole sentences written so far, when it is time to (see `feed`).
    private func advance() {
        guard active, open else { return }
        let rest = String(latest.dropFirst(sent.count))
        guard let end = Voice.sentenceEnd(in: rest, least: sent.isEmpty ? 20 : 1) else { return }
        if sent.isEmpty {
            let seen = sentenceSeen ?? Date()
            sentenceSeen = seen
            guard Date().timeIntervalSince(seen) >= 0.4 else { return }
        } else {
            // Later pieces wait for the final text, unless the voice is about to run out of words.
            guard worker == nil, pending.isEmpty, systemPending.isEmpty, secondsQueued < 2 else { return }
        }
        enqueue(upTo: sent.count + end)
    }

    private func enqueue(upTo count: Int) {
        let piece = String(latest.prefix(count).dropFirst(sent.count)).trimmingCharacters(in: .whitespaces)
        sent = String(latest.prefix(count))
        if !piece.isEmpty { pending.append(piece) }
        pump()
    }

    /// One request at a time, in order. Pieces that piled up meanwhile go out together.
    private func pump() {
        guard active, worker == nil, !pending.isEmpty else { return }
        let text = pending.joined(separator: " ")
        pending = []
        // What was said before and what comes next, so the voice keeps its tone across pieces. Not spoken.
        let spoken = sent.count - text.count
        let before = spoken > 0 ? String(sent.prefix(spoken).suffix(300)) : ""
        var after = String(latest.dropFirst(sent.count).prefix(200))
        if open { after = after.lastIndex(of: " ").map { String(after[..<$0]) } ?? "" }   // drop a half-written word
        let turn = generation
        worker = Task { [weak self] in
            await self?.say(text, before: before, after: after, turn: turn)
            guard let self, turn == self.generation else { return }
            self.worker = nil
            self.pump()
        }
    }

    private func say(_ text: String, before: String, after: String, turn: Int) async {
        if !useSystem {
            let played = await elevenLabs(text, before: before, after: after, turn: turn)
            guard turn == generation, !played else { return }
            useSystem = true
            log("voice: the Mac's own voice")
        }
        while turn == generation, secondsQueued > 0 {   // let the ElevenLabs sound end first, so the voices never overlap
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard turn == generation else { return }
        let utterance = AVSpeechUtterance(string: text)
        systemPending.insert(ObjectIdentifier(utterance))
        system.speak(utterance)
        if !firstSound {
            firstSound = true
            lap.mark("first sound (the Mac's voice)")
        }
    }

    // MARK: Playing

    /// Connects the player to the speakers, through the robot effect when it is switched on.
    /// Only called while the engine is stopped.
    private func wire(_ config: Config) {
        let metal = max(0, min(1, config.robotMetal))
        let want = config.robotVoice ? [config.robotPitch, metal, config.robotSpeed] : []
        guard chain != want else { return }
        if chain == nil {
            [node, pitch, comb].forEach(engine.attach)
        } else {
            [node, pitch, comb].forEach(engine.disconnectNodeOutput)
        }
        chain = want
        guard config.robotVoice else {
            node.volume = 1
            tail = 0
            engine.connect(node, to: engine.mainMixerNode, format: format)
            return
        }
        let wet = 0.6 * metal, feedback = 0.2 + 0.5 * metal
        pitch.pitch = Float(max(-1200, min(1200, config.robotPitch)))   // cents
        pitch.rate = Float(max(0.7, min(1.6, config.robotSpeed)))        // tempo only; the pitch is set above
        comb.delayTime = 0.008                                          // 8 ms: rings at 125 Hz and its multiples
        comb.feedback = Float(feedback * 100)
        comb.wetDryMix = Float(wet * 100)
        comb.lowPassCutoff = 12000
        // The echo can make its ringing notes louder, by `gain` at most. One voice into the mixer comes
        // out at 0.7, which leaves room for a gain of 1.3; past that it is turned down so it cannot clip.
        let gain = (1 - wet) + wet / (1 - feedback)
        node.volume = Float(min(1, 1.3 / gain))
        tail = 0.35
        engine.connect(node, to: pitch, format: format)
        engine.connect(pitch, to: comb, format: format)
        engine.connect(comb, to: engine.mainMixerNode, format: format)
    }

    /// Where the player is, in frames since it started. It keeps counting through silence.
    private var playhead: AVAudioFramePosition {
        guard engine.isRunning, let now = node.lastRenderTime, now.isSampleTimeValid,
              let at = node.playerTime(forNodeTime: now) else { return 0 }
        return max(0, at.sampleTime)
    }

    /// Sound still to be played. None when the engine was stopped under us, say by unplugged headphones.
    private var secondsQueued: Double {
        engine.isRunning ? max(0, Double(queuedEnd - playhead) / format.sampleRate) : 0
    }

    /// Adds sound to the end of what is queued. False when it belongs to an answer that was stopped.
    private func queue(_ buffer: AVAudioPCMBuffer, turn: Int) -> Bool {
        guard turn == generation, let samples = buffer.floatChannelData?[0] else { return false }
        if !engine.isRunning {                 // the output changed mid-answer: carry on with the new one
            guard (try? engine.start()) != nil else { return false }
            node.play()
            queuedEnd = 0
            power = []
        }
        queuedEnd = max(queuedEnd, playhead)   // the queue ran dry: this plays now, not in the past
        let start = Int(queuedEnd)
        let frames = Int(buffer.frameLength)
        let bins = (start + frames) / window + 1
        if power.count < bins { power.append(contentsOf: [Float](repeating: 0, count: bins - power.count)) }
        for i in 0..<frames { power[(start + i) / window] += samples[i] * samples[i] }
        node.scheduleBuffer(buffer)
        queuedEnd += AVAudioFramePosition(frames)
        if !firstSound {
            firstSound = true
            lap.mark("first sound")
        }
        return true
    }

    private func tick() {
        guard active else { return }
        let at = playhead
        if !systemPending.isEmpty {
            onLevel(Double.random(in: 0.15...0.9))               // the Mac's voice has no meter
        } else if at < queuedEnd, Int(at) / window < power.count {
            let rms = (power[Int(at) / window] / Float(window)).squareRoot()
            let db = 20 * log10(Double(max(rms, 0.000_01)))      // about -60 (quiet) to 0 (loud)
            onLevel(max(0, min(1, (db + 45) / 35)))
        } else {
            onLevel(0)
        }
        advance()
        let over = !engine.isRunning || Double(at - queuedEnd) / format.sampleRate >= tail   // the effect has rung out too
        if !open, worker == nil, pending.isEmpty, systemPending.isEmpty, over { finished() }
    }

    private func finished() {
        lap.mark("finished speaking")
        active = false
        meter?.invalidate()
        meter = nil
        onLevel(0)
        // The last sound is still on its way to the speakers (longer over Bluetooth), so the engine stays up a moment.
        let turn = generation
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
            guard let self, turn == self.generation, !self.active else { return }
            self.node.stop()
            self.engine.stop()
        }
        onFinish()
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let done = ObjectIdentifier(utterance)
        Task { @MainActor in self.systemPending.remove(done) }
    }

    // MARK: Text

    /// Markdown and links removed, in case an answer has some anyway.
    static func speakable(_ text: String) -> String {
        var s = text
        for (pattern, with) in [("```[\\s\\S]*?```", " "), ("https?://\\S+", " "), ("\\[([^\\]]+)\\]\\([^)]*\\)", "$1"),
                                ("[*_`#>]+", ""), ("\\s+", " ")] {
            s = s.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// How many characters of `text` make up its whole sentences, when at least `least` do and
    /// another sentence has clearly begun after them. Nil otherwise.
    static func sentenceEnd(in text: String, least: Int = 1) -> Int? {
        let c = Array(text)
        var found: Int?
        var i = 0
        while i < c.count {
            defer { i += 1 }
            guard ".!?".contains(c[i]) else { continue }
            var end = i + 1
            while end < c.count, "\"')”’".contains(c[end]) { end += 1 }
            guard end < c.count, c[end] == " ", c.count - end > 8, end >= least else { continue }
            if c[i] == "." {   // "Dr. Who", "e.g. this" and "2. that" do not end a sentence
                let word = String(c[..<i].reversed().prefix { $0 != " " }.reversed()).lowercased()
                if word.count < 2 || word.allSatisfy(\.isNumber) || word.contains(".")
                    || ["mr", "mrs", "ms", "dr", "st", "vs", "etc", "no", "approx"].contains(word) { continue }
            }
            found = end
        }
        return found
    }

    // MARK: ElevenLabs

    private func resolve(_ config: Config) {
        let shared = Config.readback()
        let id = config.voiceId.isEmpty ? shared.voiceId : config.voiceId
        voiceId = Secrets.validVoiceId(id) ? id : ""                    // it goes into a URL
        key = config.elevenLabs ? Secrets.elevenLabsKey(config: config) : ""   // off: always the Mac's voice
        reserve = config.reserve >= 0 ? config.reserve : shared.reserve
    }

    /// Plays `text` in the ElevenLabs voice as it downloads. False when none of it could be played,
    /// so the Mac's own voice should say it instead.
    private func elevenLabs(_ text: String, before: String, after: String, turn: Int) async -> Bool {
        guard !voiceId.isEmpty, !key.isEmpty else { return false }
        if reserve > 0 {
            // The count on hand is used as it is. The fetch under way is only waited for when there is
            // no count yet, it is over ten minutes old (as old as it was ever allowed to get), or it is
            // close enough to the reserve that what readback spent meanwhile could matter.
            let cost = Int((Double(text.count) * config.voiceCostPerChar).rounded(.up))
            let near = creditsLeft.map { $0 - cost < reserve + 1000 } ?? true
            if near || Date().timeIntervalSince(creditsChecked) > 600 { await creditCheck?.value }
            guard turn == generation else { return false }
            if let left = creditsLeft {
                if left - cost < reserve {
                    log("voice: \(left) ElevenLabs credits left, reserve is \(reserve); using the Mac's voice")
                    return false
                }
                creditsLeft = left - cost
                spentDuringCheck += cost
            }
        }
        guard let url = URL(string: "https://api.elevenlabs.io/v1/text-to-speech/\(voiceId)/stream?output_format=mp3_44100_128") else { return false }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var body = ["text": text, "model_id": config.voiceModel]
        if !before.isEmpty { body["previous_text"] = before }
        if !after.isEmpty { body["next_text"] = after }
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)
        lap.mark("speech request sent, \(text.count) characters")
        return await Voice.stream(req, format: format) { [weak self] buffer in
            self?.queue(buffer, turn: turn) ?? false
        }
    }

    /// Downloads off the main thread and hands over sound a fraction of a second at a time.
    /// True when some of it was played.
    private nonisolated static func stream(_ req: URLRequest, format: AVAudioFormat,
                                           play: @escaping @MainActor (AVAudioPCMBuffer) -> Bool) async -> Bool {
        var played = false
        do {
            let (bytes, response) = try await URLSession.shared.bytes(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                var detail = Data()
                for try await byte in bytes.prefix(200) { detail.append(byte) }
                log("voice: ElevenLabs answered \((response as? HTTPURLResponse)?.statusCode ?? 0): \(String(data: detail, encoding: .utf8) ?? "")")
                return false
            }
            let decoder = Mp3Decoder(output: format)
            var chunk = Data(capacity: 2048)
            var total = 0
            for try await byte in bytes {
                chunk.append(byte)
                guard chunk.count >= 2048 else { continue }   // about an eighth of a second of sound
                total += chunk.count
                if let buffer = decoder.decode(chunk) {
                    guard await play(buffer) else { return played }
                    played = true
                }
                chunk.removeAll(keepingCapacity: true)
            }
            total += chunk.count
            for buffer in [decoder.decode(chunk), decoder.finish()] {
                if let buffer, await play(buffer) { played = true }
            }
            log("voice: ElevenLabs, \(total / 1024) KB")
        } catch {
            if !(error is CancellationError), (error as? URLError)?.code != .cancelled {
                log("voice: \(error.localizedDescription)")
            }
        }
        return played
    }

    /// Fetches the credit count in the background, unless a fetch is already under way.
    private func refreshCredits() {
        guard creditCheck == nil, reserve > 0, !key.isEmpty else { return }
        let key = self.key
        spentDuringCheck = 0
        creditCheck = Task { [weak self] in
            let left = await Voice.credits(key: key)
            guard let self else { return }
            // Anything spent while the count was on its way may not be in it yet, so it comes off again.
            if let left {
                self.creditsLeft = left - self.spentDuringCheck
                self.creditsChecked = Date()
                log("voice: \(left) ElevenLabs credits left")
            }
            self.creditCheck = nil
        }
    }

    private static func credits(key: String) async -> Int? {
        guard let url = URL(string: "https://api.elevenlabs.io/v1/user/subscription") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 5)
        req.setValue(key, forHTTPHeaderField: "xi-api-key")
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let limit = obj["character_limit"] as? Int, let used = obj["character_count"] as? Int else { return nil }
        return limit - used
    }
}

/// Turns MP3 bytes into sound piece by piece as they arrive, so playing can start before the
/// download ends. Used from one task at a time.
private final class Mp3Decoder {
    private let output: AVAudioFormat
    private var parser: AudioFileStreamID?
    private var source: AVAudioFormat?
    private var converter: AVAudioConverter?
    private var packets: [Data] = []   // whole MP3 frames the parser has found, not yet decoded

    init(output: AVAudioFormat) {
        self.output = output
        let me = Unmanaged.passUnretained(self).toOpaque()
        AudioFileStreamOpen(me, { me, stream, property, _ in
            guard property == kAudioFileStreamProperty_DataFormat else { return }
            var description = AudioStreamBasicDescription()
            var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
            guard AudioFileStreamGetProperty(stream, property, &size, &description) == noErr else { return }
            Unmanaged<Mp3Decoder>.fromOpaque(me).takeUnretainedValue().source = AVAudioFormat(streamDescription: &description)
        }, { me, _, count, bytes, descriptions in
            guard let descriptions else { return }
            let decoder = Unmanaged<Mp3Decoder>.fromOpaque(me).takeUnretainedValue()
            for i in 0..<Int(count) {
                let d = descriptions[i]
                decoder.packets.append(Data(bytes: bytes + Int(d.mStartOffset), count: Int(d.mDataByteSize)))
            }
        }, kAudioFileMP3Type, &parser)
    }

    deinit {
        if let parser { AudioFileStreamClose(parser) }
    }

    /// The sound in these bytes, or nil when they do not complete an MP3 frame yet.
    func decode(_ data: Data) -> AVAudioPCMBuffer? {
        guard let parser, !data.isEmpty else { return nil }
        let status = data.withUnsafeBytes { AudioFileStreamParseBytes(parser, UInt32(data.count), $0.baseAddress, []) }
        guard status == noErr, !packets.isEmpty, let source else { return nil }
        if converter == nil { converter = AVAudioConverter(from: source, to: output) }
        let largest = packets.map(\.count).max() ?? 0
        let input = AVAudioCompressedBuffer(format: source, packetCapacity: AVAudioPacketCount(packets.count), maximumPacketSize: largest)
        var offset = 0
        for (i, packet) in packets.enumerated() {
            packet.copyBytes(to: input.data.advanced(by: offset).assumingMemoryBound(to: UInt8.self), count: packet.count)
            input.packetDescriptions?[i] = AudioStreamPacketDescription(mStartOffset: Int64(offset), mVariableFramesInPacket: 0,
                                                                        mDataByteSize: UInt32(packet.count))
            offset += packet.count
        }
        input.packetCount = AVAudioPacketCount(packets.count)
        input.byteLength = UInt32(offset)
        let frames = Double(packets.count) * Double(max(source.streamDescription.pointee.mFramesPerPacket, 1152))
        packets.removeAll(keepingCapacity: true)
        return convert(input, frames: frames * output.sampleRate / source.sampleRate)
    }

    /// The last bit of sound the decoder was still holding when the bytes ended.
    func finish() -> AVAudioPCMBuffer? {
        converter == nil ? nil : convert(nil, frames: 4096)
    }

    private func convert(_ input: AVAudioCompressedBuffer?, frames: Double) -> AVAudioPCMBuffer? {
        guard let converter, let out = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(frames) + 4096) else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: out, error: &error) { _, state in
            if given || input == nil {
                state.pointee = input == nil ? .endOfStream : .noDataNow
                return nil
            }
            given = true
            state.pointee = .haveData
            return input
        }
        return error == nil && out.frameLength > 0 ? out : nil
    }
}
