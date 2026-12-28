import SwiftUI

/// Where the notch is and how big the island is around it.
struct Geometry {
    var notchW: CGFloat = 180
    var notchH: CGFloat = 32
    var wing: CGFloat = 44          // the black area added on each side of the notch
    var expandedW: CGFloat = 392
    var windowH: CGFloat = 460      // room for the tallest answer
    var pad: CGFloat = 28           // clear room around the open island, for its shadow
    var idleW: CGFloat { notchW + wing * 2 }
}

/// Everything the view shows. The controller in App.swift changes it.
@MainActor
final class BuddyModel: ObservableObject {
    enum Phase { case idle, ask, listening, thinking, answer }

    @Published var phase: Phase = .idle
    @Published var expanded = false
    @Published var input = ""
    @Published var question = ""
    @Published var shown = ""        // the answer as typed out so far
    @Published var context = ""      // which window he is looking at
    @Published var note = ""         // a hint, such as a missing permission
    @Published var speaking = false
    @Published var level = 0.0
    @Published var hovering = false { didSet { if hovering { lookArmed = true } } }
    /// He may look at the screen for a question only after the pointer has been on his island
    /// since it last closed. A question asked by hotkey alone is answered without a screenshot.
    var lookArmed = false
    @Published var focusToken = 0
    @Published var voiceOn = true { didSet { if voiceOn != oldValue { onSettings() } } }
    @Published var seeWindow = true { didSet { if seeWindow != oldValue { onSettings() } } }
    @Published var webSearch = true { didSet { if webSearch != oldValue { onSettings() } } }
    @Published var remember = true { didSet { if remember != oldValue { onSettings() } } }
    @Published var loginItem = false { didSet { if loginItem != oldValue { onSettings() } } }

    var geo = Geometry()
    var hotkeyLabel = ""
    var onSubmit: (String) -> Void = { _ in }
    var onOpen: () -> Void = {}
    var onNote: () -> Void = {}
    var onSettings: () -> Void = {}
    var onForget: () -> Void = {}

    /// The full answer so far. `shown` catches up with it a few letters per frame.
    var target = "" { didSet { if !target.hasPrefix(shown) { shown = "" }; startTyping() } }
    private var typing: Timer?

    private func startTyping() {
        guard typing == nil, shown.count < target.count else { return }
        typing = Timer.scheduledTimer(withTimeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.shown.count < self.target.count {
                    self.shown = String(self.target.prefix(self.shown.count + 2))
                } else {
                    self.typing?.invalidate()
                    self.typing = nil
                }
            }
        }
    }
}
