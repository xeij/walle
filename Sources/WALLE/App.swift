import AppKit
import SwiftUI
import ServiceManagement

/// A borderless panel that can take typing without making WALLE the active app, so the window
/// the person was using stays in front and is still the one he looks at.
final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var config = Config.load()
    private let model = BuddyModel()
    private var panel: NotchPanel!
    private let brain = Brain()
    private let voice = Voice()
    private let ears = Ears()
    private let hotkey = Hotkey()
    private let memory = Memory()

    private var job: Task<Void, Never>?
    private var history: [(q: String, a: String)] = []
    private var lastAnswer = Date.distantPast
    private var keyHeld = false
    private var holdTimer: Timer?
    private var closeTimer: Timer?
    private var quickClose = false
    private var lightOwner = 0   // which question may switch the privacy light off

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.voiceOn = config.voice
        model.seeWindow = config.seeWindow
        model.webSearch = config.webSearch
        model.remember = config.memory
        model.onForget = { [weak self] in self?.memory.forget() }
        // Setup may have asked for him to start with the Mac. Only the installed copy signs up for that.
        if config.openAtLogin, SMAppService.mainApp.status != .enabled, Bundle.main.bundlePath.hasPrefix("/Applications/") {
            do { try SMAppService.mainApp.register() } catch { log("open at login: \(error.localizedDescription)") }
        }
        model.loginItem = SMAppService.mainApp.status == .enabled
        model.hotkeyLabel = Hotkey.label(keyCode: config.hotkeyKeyCode, modifiers: config.hotkeyModifiers)
        model.onSubmit = { [weak self] in self?.submit($0) }
        model.onOpen = { [weak self] in self?.open() }
        model.onNote = { Screen.openPermissionSettings() }
        model.onSettings = { [weak self] in self?.settingsChanged() }
        voice.onLevel = { [weak self] in self?.model.level = $0 }
        voice.onFinish = { [weak self] in
            self?.model.speaking = false
            self?.scheduleClose()
        }

        measure()
        panel = NotchPanel(contentRect: frame(expanded: false), styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) + 3)  // over the menu bar
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        panel.isMovable = false
        panel.hidesOnDeactivate = false
        let host = NSHostingView(rootView: NotchView(m: model))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()

        hotkey.onDown = { [weak self] in self?.hotkeyDown() }
        hotkey.onUp = { [weak self] in self?.hotkeyUp() }
        hotkey.register(keyCode: config.hotkeyKeyCode, modifiers: config.hotkeyModifiers)

        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if event.keyCode == 12, event.modifierFlags.contains(.command) {  // Cmd+Q while his panel is open
                NSApp.terminate(nil)
                return nil
            }
            if event.keyCode == 53 {  // escape
                self?.close()
                return nil
            }
            return event
        }
        NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.clickedElsewhere() }
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.measure()
                self.panel.setFrame(self.frame(expanded: self.model.expanded), display: true)
            }
        }
        runTestArguments()
        log("started, hotkey \(model.hotkeyLabel), model \(config.model)")
    }

    // MARK: Where the notch is

    private var screen: NSScreen? {
        NSScreen.screens.first { $0.safeAreaInsets.top > 0 } ?? NSScreen.screens.first  // not .main, which follows focus
    }

    private func measure() {
        guard let screen else { return }
        var geo = Geometry()
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea, screen.safeAreaInsets.top > 0 {
            geo.notchW = right.minX - left.maxX
            geo.notchH = screen.safeAreaInsets.top
        } else {  // no notch: a small island at the top of the screen instead
            geo.notchW = 150
            geo.notchH = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
        }
        model.geo = geo
    }

    private func frame(expanded: Bool) -> NSRect {
        guard let screen else { return .zero }
        let geo = model.geo
        var mid = screen.frame.midX
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            mid = (left.maxX + right.minX) / 2
        }
        let size = expanded ? CGSize(width: geo.expandedW + geo.pad * 2, height: geo.windowH) : CGSize(width: geo.idleW, height: geo.notchH)
        return NSRect(x: (mid - size.width / 2).rounded(), y: screen.frame.maxY - size.height, width: size.width, height: size.height)
    }

    // MARK: Opening and closing

    private func expand() {
        closeTimer?.invalidate()
        if !model.expanded {
            panel.setFrame(frame(expanded: true), display: true)
            model.expanded = true
        }
    }

    private func open() {
        if model.phase == .idle || model.phase == .answer {
            if Date().timeIntervalSince(lastAnswer) > 90 {
                model.question = ""
                model.target = ""
                model.shown = ""
                model.context = ""
            }
            if model.phase == .idle { model.phase = .ask }
        }
        expand()
        panel.makeKeyAndOrderFront(nil)
        model.focusToken += 1
    }

    private func close() {
        job?.cancel()
        brain.cancel()
        voice.stop()
        closeTimer?.invalidate()
        if ears.listening { Task { _ = await ears.finish() } }
        model.speaking = false
        model.phase = .idle
        model.input = ""
        model.note = ""
        memory.reflect(config: config)  // what was just said goes into the notebook, now that he is free
        model.look = .ifNeeded  // "always" and "never" are chosen again each time he is opened
        lightOwner += 1
        model.seeing = false
        guard model.expanded else { return }
        model.expanded = false
        if panel.isKeyWindow {  // hand the keyboard back to the app the person was in
            panel.orderOut(nil)
            panel.orderFrontRegardless()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, !self.model.expanded else { return }
            self.panel.setFrame(self.frame(expanded: false), display: true)
        }
    }

    private func clickedElsewhere() {
        guard model.expanded, !model.speaking else { return }
        if model.phase == .ask || model.phase == .answer { close() }
    }

    private func scheduleClose() {
        closeTimer?.invalidate()
        closeTimer = Timer.scheduledTimer(withTimeInterval: quickClose ? 2 : 12, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.model.phase == .answer, !self.model.speaking else { return }
                if self.model.hovering || !self.model.input.isEmpty {
                    self.scheduleClose()
                } else {
                    self.close()
                }
            }
        }
    }

    // MARK: Hotkey: tap to type, hold to talk

    private func hotkeyDown() {
        guard !keyHeld else { return }  // key repeat, if the system ever sends it
        log("hotkey down")
        keyHeld = true
        holdTimer?.invalidate()
        holdTimer = Timer.scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.startListening() }
        }
    }

    private func hotkeyUp() {
        log("hotkey up, \(holdTimer?.isValid == true ? "tap" : "after a hold"), listening \(ears.listening)")
        keyHeld = false
        if holdTimer?.isValid == true {  // a tap
            holdTimer?.invalidate()
            model.expanded ? close() : open()
        } else if ears.listening {
            Task {
                let text = await ears.finish()
                model.input = ""
                if text.isEmpty {
                    model.phase = .ask
                    open()
                } else {
                    submit(text)
                }
            }
        }
    }

    private func startListening() {
        Task {
            log("hold: asking for microphone and speech access")
            let allowed = await Ears.allowed()
            log("hold: access \(allowed ? "allowed" : "refused"), key still held \(keyHeld)")
            guard allowed else {
                open()
                model.note = "To hear you I need Microphone and Speech Recognition access in System Settings."
                model.onNote = {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                        NSWorkspace.shared.open(url)
                    }
                }
                return
            }
            guard keyHeld else {  // let go while macOS was asking for permission
                open()
                return
            }
            job?.cancel()
            brain.cancel()
            voice.stop()
            model.speaking = false
            model.input = ""
            model.note = ""
            do {
                try ears.start { [weak self] in self?.model.input = $0 }
                log("hold: listening")
                model.phase = .listening
                expand()
            } catch {
                log("listening failed: \(error)")
                open()
                model.note = "I couldn't start the microphone."
            }
        }
    }

    // MARK: Asking

    private func submit(_ raw: String) {
        let question = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        if question.hasPrefix("/") {  // a command for him, not a question: nothing is sent anywhere
            runCommand(question)
            return
        }
        job?.cancel()
        brain.cancel()
        voice.stop()
        model.speaking = false
        model.input = ""
        model.note = ""
        model.question = question
        model.target = ""
        model.shown = ""
        model.phase = .thinking
        expand()
        let config = self.config
        let lap = Lap()
        if config.voice { voice.begin(config: config, lap: lap) }  // sound and connection get ready meanwhile
        if Date().timeIntervalSince(lastAnswer) > 600 { history.removeAll() }
        let earlier = history
        let look: BuddyModel.Look = config.seeWindow ? model.look : .never

        lightOwner += 1
        let owner = lightOwner
        model.seeing = false
        job = Task {
            // The light goes off when this question is over, however it ends, unless a newer one owns it.
            defer { if self.lightOwner == owner { self.model.seeing = false } }
            var shot = Screen.Shot()
            let notebook = config.memory ? Memory.read() : ""
            let started = Date()

            // Takes the picture, with the privacy light on, and says so if macOS has not allowed it yet.
            @MainActor func takeLook() async {
                shot = await lookAtScreen()
                if shot.needsPermission {
                    Screen.requestPermission()
                    model.note = "I can't see your window yet. Click here, switch on WALLE under Screen Recording, then restart me."
                    model.onNote = { Screen.openPermissionSettings() }
                }
                model.context = AppDelegate.contextLine(shot)
            }
            // One call to the brain. While the text could still turn out to be the word LOOK, it is neither shown nor spoken.
            @MainActor func think(mayAskToLook: Bool) async throws -> String {
                let prompt = AppDelegate.prompt(question: question, shot: shot, earlier: earlier, notebook: notebook,
                                                mayAskToLook: mayAskToLook)
                return try await brain.ask(prompt: prompt, jpeg: shot.jpeg, config: config) { [weak self] text in
                    Task { @MainActor in
                        guard let self, self.model.question == question,
                              self.model.phase == .thinking || self.voice.expecting else { return }
                        if mayAskToLook, AppDelegate.couldBeLookRequest(text) { return }
                        self.model.target = text
                        if self.voice.feed(text) {  // he has begun to say it while the rest is written
                            self.model.phase = .answer
                            self.model.speaking = true
                        }
                    }
                }
            }

            model.context = ""
            do {
                if look == .always {
                    await takeLook()
                    guard !Task.isCancelled else { return }  // closed or asked again while the picture was taken
                }
                var answer = try await think(mayAskToLook: look == .ifNeeded)
                if look == .ifNeeded, AppDelegate.isLookRequest(answer) {  // he says he has to see the screen
                    guard !Task.isCancelled else { return }
                    log("the question needs the screen: looking")
                    await takeLook()
                    guard !Task.isCancelled else { return }
                    answer = try await think(mayAskToLook: false)
                }
                guard !Task.isCancelled else { return }
                lap.mark("answer complete")
                log(String(format: "answered in %.1fs, %d characters, screenshot %@", Date().timeIntervalSince(started),
                           answer.count, shot.jpeg != nil ? "\((shot.jpeg?.count ?? 0) / 1024) KB" : "none"))
                model.target = answer
                model.phase = .answer
                history.append((question, answer))
                if config.memory { memory.heard(question: question, answer: answer) }
                if history.count > 5 { history.removeFirst() }
                lastAnswer = Date()
                if config.voice {
                    model.speaking = true
                    voice.feed(answer, final: true)
                } else {
                    scheduleClose()
                }
            } catch is CancellationError {
            } catch {
                guard !Task.isCancelled else { return }
                log("ask failed: \(error.localizedDescription)")
                voice.stop()
                model.speaking = false
                model.target = "Oops, that didn't work. " + error.localizedDescription
                model.phase = .answer
                scheduleClose()
            }
        }
    }

    /// Commands typed into his panel, such as /soundoff. They change a setting and answer in text only.
    private func runCommand(_ typed: String) {
        let name = typed.dropFirst().split(separator: " ").first.map { $0.lowercased() } ?? ""
        let reply: String
        switch name {
        case "soundoff", "mute", "quiet":
            model.voiceOn = false
            reply = "Voice off. I'll answer in text only. /soundon brings it back."
        case "soundon", "unmute":
            model.voiceOn = true
            reply = "Voice on."
        case "lookoff":
            model.seeWindow = false
            reply = "I can't look at your screen at all now. /lookon lets me again."
        case "lookon":
            model.seeWindow = true
            reply = "I can look again, but only when the eye in this panel is on."
        case "weboff":
            model.webSearch = false
            reply = "Web search off."
        case "webon":
            model.webSearch = true
            reply = "Web search on."
        case "memoryoff":
            model.remember = false
            reply = "I'll stop taking notes about you. /forget also wipes what I have."
        case "memoryon":
            model.remember = true
            reply = "I'll keep getting to know you."
        case "forget":
            memory.forget()
            history.removeAll()
            reply = "Done. My notebook about you is wiped."
        case "quit":
            NSApp.terminate(nil)
            return
        default:
            reply = "Commands: /soundoff /soundon, /lookoff /lookon, /weboff /webon, /memoryoff /memoryon, /forget, /quit."
        }
        job?.cancel()
        brain.cancel()
        voice.stop()
        model.speaking = false
        model.input = ""
        model.note = ""
        model.context = ""
        model.question = typed
        model.shown = ""
        model.target = reply
        model.phase = .answer
        expand()
        scheduleClose()
        model.focusToken += 1
    }

    /// He answers a question he cannot do without the screen with just this word.
    static func isLookRequest(_ answer: String) -> Bool {
        let word = answer.trimmingCharacters(in: CharacterSet.alphanumerics.inverted).uppercased()
        return word == "LOOK"
    }

    /// True while streamed text is still a beginning of that word, so it is not flashed on screen.
    static func couldBeLookRequest(_ text: String) -> Bool {
        let seen = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return seen.count <= 6 && ("LOOK".hasPrefix(seen) || seen.hasPrefix("LOOK"))
    }

    /// The only place the screen is read. The privacy light goes on before the picture is taken
    /// and stays on while the picture is in use; with no picture it goes straight off again.
    private func lookAtScreen() async -> Screen.Shot {
        model.seeing = true
        let shot = await Screen.capture()
        if shot.jpeg == nil { model.seeing = false }
        return shot
    }

    private static func contextLine(_ shot: Screen.Shot) -> String {
        guard !shot.app.isEmpty else { return "" }
        return shot.title.isEmpty ? shot.app : "\(shot.app) \u{00B7} \(shot.title)"
    }

    private static func prompt(question: String, shot: Screen.Shot, earlier: [(q: String, a: String)], notebook: String,
                               mayAskToLook: Bool = false) -> String {
        let now = DateFormatter.localizedString(from: Date(), dateStyle: .full, timeStyle: .short)
        var lines = ["It is \(now)."]
        if !shot.app.isEmpty {
            lines.append("The person's front window is in the app \"\(shot.app)\"" +
                         (shot.title.isEmpty ? "." : ", titled \"\(shot.title)\"."))
        }
        if shot.jpeg != nil {
            lines.append("A screenshot of that window is attached.")
        } else if mayAskToLook {
            lines.append("You have not been shown their screen. Answer normally whenever you can. Only if the question " +
                         "cannot be answered without seeing what is on their screen right now (they point at something " +
                         "there, like \"this\", \"here\", an error, a page, what they are looking at), or they ask you to " +
                         "look, reply with the single word LOOK and nothing else. You will then be shown their front window.")
        } else {
            lines.append("You cannot see their screen for this question. If the answer needs it, say so in a few words.")
        }
        if !notebook.isEmpty {
            lines.append("\nYour notebook about this person:\n\(notebook)")
        }
        if !earlier.isEmpty {
            lines.append("\nEarlier in this chat:")
            for turn in earlier {
                lines.append("They asked: \(turn.q)")
                lines.append("You said: \(turn.a)")
            }
        }
        lines.append("\nThey now ask: \(question)")
        return lines.joined(separator: "\n")
    }

    // MARK: Settings

    private func settingsChanged() {
        config.voice = model.voiceOn
        config.seeWindow = model.seeWindow
        config.webSearch = model.webSearch
        config.memory = model.remember
        config.openAtLogin = model.loginItem
        config.save()
        if !model.voiceOn { voice.stop(); model.speaking = false }
        let wanted = model.loginItem
        if wanted != (SMAppService.mainApp.status == .enabled) {
            do {
                if wanted { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            } catch {
                log("open at login: \(error.localizedDescription)")
            }
        }
    }

    // MARK: For checking the app from a terminal

    /// `--ask "question"` asks once at launch. `--demo thinking|answer|listening|ask` shows that state
    /// with sample text and asks nothing.
    private func runTestArguments() {
        let args = CommandLine.arguments
        if args.contains("--quiet") {  // for tests: no voice this run, and close soon after an answer
            config.voice = false
            quickClose = true
        }
        if let i = args.firstIndex(of: "--ask"), i + 1 < args.count {
            let question = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.submit(question) }
        }
        if let i = args.firstIndex(of: "--listen"), i + 1 < args.count, let seconds = Double(args[i + 1]) {
            // Acts out a hold of the hotkey for that many seconds, then a release.
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in self?.hotkeyDown() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1 + seconds) { [weak self] in self?.hotkeyUp() }
        }
        if let i = args.firstIndex(of: "--snap"), i + 1 < args.count {  // save a picture of the island
            let path = args[i + 1]
            let wait = Double(args.firstIndex(of: "--snap-after").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil } ?? "") ?? 3
            DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
                guard let view = self?.panel.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
                view.cacheDisplay(in: view.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
        }
        if let i = args.firstIndex(of: "--demo"), i + 1 < args.count {
            let state = args[i + 1]
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                guard let self else { return }
                AppDelegate.applyDemo(state, to: self.model)
                self.expand()
            }
        }
    }

    /// Sample content for one state: idle, ask, listening, thinking, answer (talking) or done.
    static func applyDemo(_ state: String, to model: BuddyModel) {
        model.context = "LOOKING AT SAFARI - WEATHER IN BARCELONA"
        model.question = "what should I wear today?"
        model.expanded = state != "idle"
        model.look = state == "thinking" || state == "done" ? .always : .ifNeeded
        model.seeing = state == "thinking"
        switch state {
        case "idle": model.phase = .idle; model.question = ""; model.context = ""
        case "thinking": model.phase = .thinking
        case "listening": model.phase = .listening; model.question = ""; model.input = "what does this error mean"
        case "ask": model.phase = .ask; model.question = ""; model.context = ""
        default:
            model.phase = .answer
            model.speaking = state != "done"
            model.level = 0.6
            model.target = "It's sunny and around eighteen degrees, so a light jacket will do. No rain on the page, so skip the umbrella."
        }
    }

    /// `--render <state> <file.png>`: draws one state into a picture without showing anything, then quits.
    /// It runs beside an installed, running WALLE, so the look can be checked while he is in use.
    static func render(state: String, to path: String) {
        let model = BuddyModel()
        applyDemo(state, to: model)
        let size = CGSize(width: model.geo.expandedW + model.geo.pad * 2, height: state == "idle" ? model.geo.notchH + 20 : 340)
        let window = NSWindow(contentRect: NSRect(origin: CGPoint(x: -4000, y: -4000), size: size),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.backgroundColor = NSColor(white: 0.55, alpha: 1)  // stands in for the desktop behind the island
        let host = NSHostingView(rootView: NotchView(m: model))
        host.sizingOptions = []
        window.contentView = host
        window.orderBack(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) {
            if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                host.cacheDisplay(in: host.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            exit(0)
        }
    }
}

@main
enum WALLEApp {
    static func main() {
        signal(SIGPIPE, SIG_IGN)  // a cancelled question closes claude's pipe mid-write; that must not kill the app
        let args = CommandLine.arguments
        if args.dropFirst().first == "setup" { Setup.run() }
        if let i = args.firstIndex(of: "--render"), i + 2 < args.count {
            let app = NSApplication.shared
            app.setActivationPolicy(.accessory)
            AppDelegate.render(state: args[i + 1], to: args[i + 2])
            app.run()
            return
        }
        let me = NSRunningApplication.current
        if let id = me.bundleIdentifier,
           NSRunningApplication.runningApplications(withBundleIdentifier: id).contains(where: { $0 != me }) {
            return  // already running
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { app.run() }
    }
}
