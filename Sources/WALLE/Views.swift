import SwiftUI

extension Font {
    static func ui(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .rounded)
    }
}

/// The few whites everything is drawn in, over black and over dark glass.
enum Ink {
    static let primary = Color.white.opacity(0.96)
    static let secondary = Color.white.opacity(0.62)
    static let faint = Color.white.opacity(0.40)
    static let field = Color.white.opacity(0.11)
    static let hairline = Color.white.opacity(0.14)
    static let warm = MascotArt.orange
}

/// The island's outline: flat against the top of the screen, small concave shoulders where it
/// meets the edge, and rounded bottom corners. `shoulder` is taken out of the width on each side.
struct IslandShape: Shape {
    var radius: CGFloat
    var shoulder: CGFloat = 6

    var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }

    func path(in r: CGRect) -> Path {
        let s = shoulder
        let body = r.insetBy(dx: s, dy: 0)
        let corner = min(radius, body.height / 2, body.width / 2)
        var p = UnevenRoundedRectangle(bottomLeadingRadius: corner, bottomTrailingRadius: corner, style: .continuous)
            .path(in: body)
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: body.minX, y: r.minY))
        p.addLine(to: CGPoint(x: body.minX, y: r.minY + s))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.minY), control: CGPoint(x: body.minX, y: r.minY))
        p.closeSubpath()
        p.move(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: body.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: body.maxX, y: r.minY + s))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY), control: CGPoint(x: body.maxX, y: r.minY))
        p.closeSubpath()
        return p
    }
}

/// Frosted dark glass that blurs whatever is on the desktop behind the window.
private struct Glass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .hudWindow
        v.blendingMode = .behindWindow
        v.state = .active
        v.appearance = NSAppearance(named: .darkAqua)
        return v
    }

    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}

/// Lets its content be as tall as it likes up to `height`, and no taller than it needs.
private struct CapLayout: Layout {
    var height: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: height)) ?? .zero
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

private struct Capped: ViewModifier {
    var height: CGFloat
    func body(content: Content) -> some View { CapLayout(height: height) { content } }
}

/// Content arrives slightly small and blurred and settles into place.
private struct Settle: ViewModifier {
    var amount: CGFloat  // 1 is not there yet, 0 is in place

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 - 0.08 * amount, anchor: .top)
            .blur(radius: 8 * amount)
            .opacity(1 - amount)
    }
}

/// The black island around the notch: the robot on the left, a live indicator on the right,
/// and the panel that drops down below.
struct NotchView: View {
    @ObservedObject var m: BuddyModel

    private static let shoulder: CGFloat = 6
    private static let melt: CGFloat = 16  // how far the black of the notch row fades into the glass

    var body: some View {
        let shape = IslandShape(radius: m.expanded ? 26 : 9, shoulder: Self.shoulder)
        VStack(spacing: 0) {
            topRow.frame(height: m.geo.notchH)
            if m.expanded {
                Dialog(m: m)
                    .padding(.horizontal, Self.shoulder)
                    .transition(.asymmetric(insertion: .modifier(active: Settle(amount: 1), identity: Settle(amount: 0)),
                                            removal: .opacity))
            }
        }
        .frame(width: m.expanded ? m.geo.expandedW : m.geo.idleW)
        .background(alignment: .top) {
            // Dark glass below, with the black of the notch row melting into it.
            ZStack(alignment: .top) {
                Glass()
                Color.black.opacity(0.32)
                VStack(spacing: 0) {
                    Color.black.frame(height: m.geo.notchH)
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: .top, endPoint: .bottom)
                        .frame(height: Self.melt)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .clipShape(shape)
        .overlay {
            shape.stroke(Ink.hairline, lineWidth: 1)
                .mask(alignment: .top) { fadeIn }
                .opacity(m.expanded ? 1 : 0)
                .allowsHitTesting(false)
        }
        .background {
            // A soft shadow that falls only outside the glass, so it does not darken it.
            shape.fill(Color.black)
                .shadow(color: .black.opacity(m.expanded ? 0.38 : 0), radius: 12, y: 6)
                .mask {
                    Rectangle().padding(-40)
                        .overlay(shape.blendMode(.destinationOut))
                        .compositingGroup()
                }
                .allowsHitTesting(false)
        }
        .environment(\.colorScheme, .dark)
        .contentShape(shape)
        .onHover { m.hovering = $0 }
        .contextMenu {
            Toggle("Speak answers", isOn: $m.voiceOn)
            Toggle("Look at my window", isOn: $m.seeWindow)
            Toggle("Search the web", isOn: $m.webSearch)
            Toggle("Get to know me", isOn: $m.remember)
            Button("Forget what you learned") { m.onForget() }
            Toggle("Open at login", isOn: $m.loginItem)
            Divider()
            Button("Quit WALLE") { NSApp.terminate(nil) }
        }
        .animation(m.expanded ? .spring(response: 0.34, dampingFraction: 0.72)
                              : .spring(response: 0.26, dampingFraction: 0.9), value: m.expanded)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    /// Nothing over the notch row, then rising to full strength where the glass begins.
    private var fadeIn: some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: m.geo.notchH)
            LinearGradient(colors: [.black.opacity(0), .black], startPoint: .top, endPoint: .bottom)
                .frame(height: Self.melt)
            Color.black.frame(height: 600)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var topRow: some View {
        HStack(spacing: 0) {
            MascotView(m: m)
                .frame(width: m.geo.wing - Self.shoulder).padding(.leading, Self.shoulder)
            Color.clear.frame(width: m.geo.notchW)
            Indicator(m: m)
                .frame(width: m.geo.wing - Self.shoulder, height: m.geo.notchH)
                .overlay(alignment: .topTrailing) { PrivacyLight(m: m).padding(.top, 5).padding(.trailing, 1) }
                .padding(.trailing, Self.shoulder)
        }
        .frame(maxWidth: .infinity)
        .contentShape(Rectangle())
        .onTapGesture { m.onOpen() }
    }
}

/// The privacy light, at the top corner of the right wing beside the notch. Green and glowing while a picture of the
/// screen is being taken or is in use, amber while the next question is set to take one, and
/// absent the rest of the time. It follows the code that reads the screen, not the panel's state.
struct PrivacyLight: View {
    @ObservedObject var m: BuddyModel

    var body: some View {
        let green = Color(red: 0.19, green: 0.82, blue: 0.35), amber = Color(red: 1.0, green: 0.62, blue: 0.04)
        ZStack {
            if m.seeing {
                Circle().fill(green).frame(width: 7, height: 7).shadow(color: green.opacity(0.9), radius: 4)
            } else if m.look == .always && m.expanded {
                Circle().fill(amber).frame(width: 6, height: 6)
            }
        }
        .frame(width: 8, height: 8)
        .help(m.seeing ? "WALLE is looking at your front window for this question."
                       : "WALLE will look at your front window with the next question.")
        .accessibilityLabel(m.seeing ? "Looking at the screen" : (m.look == .always && m.expanded ? "Will look at the screen" : ""))
    }
}

/// The small live indicator on the other side of the notch.
struct Indicator: View {
    @ObservedObject var m: BuddyModel

    var body: some View {
        switch m.phase {
        case .thinking:
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { i in
                        let wave = 0.5 + 0.5 * sin(t * 6 - Double(i) * 0.9)
                        Circle().fill(Color.white.opacity(0.3 + 0.7 * wave))
                            .frame(width: 4, height: 4).scaleEffect(0.75 + 0.35 * wave)
                    }
                }
            }
        case .listening:
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                Image(systemName: "mic.fill").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.warm).opacity(0.7 + 0.3 * sin(t * 5))
            }
        case .answer where m.speaking:
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                HStack(alignment: .center, spacing: 2) {
                    ForEach(0..<4, id: \.self) { i in
                        let wave = 0.5 + 0.5 * sin(t * 9 + Double(i) * 1.9)
                        Capsule().fill(Color.white)
                            .frame(width: 2.5, height: 3.5 + 12.5 * min(1, 0.15 + m.level) * wave)
                    }
                }
                .frame(height: 16)
            }
        default:
            if !m.voiceOn {
                Image(systemName: "speaker.slash.fill").font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Ink.faint)
            } else {
                Circle().fill(Color.white.opacity(m.phase == .idle ? 0.22 : 0.5)).frame(width: 4, height: 4)
            }
        }
    }
}

/// The open panel: what he is looking at, the question, his answer, and the line to type on.
struct Dialog: View {
    @ObservedObject var m: BuddyModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if m.seeWindow {
                // Says whether he will look at the screen for the next question, and switches it.
                Button {
                    m.look = m.look == .ifNeeded ? .always : (m.look == .always ? .never : .ifNeeded)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: m.look == .never ? "eye.slash" : (m.look == .always || m.seeing ? "eye.fill" : "eye"))
                            .font(.system(size: 8.5))
                        Text(lookText).font(.ui(10.5, .medium)).lineLimit(1).truncationMode(.tail)
                    }
                    .foregroundStyle(m.look == .always || m.seeing ? Ink.primary : Ink.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(Capsule().fill(Ink.field))
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .help("Click to change: look only if the question needs it, always look, or never look.")
            }
            if !m.question.isEmpty {
                Text(m.question).font(.ui(12, .medium)).foregroundStyle(Ink.secondary).lineLimit(2)
            }
            if !m.shown.isEmpty {
                ViewThatFits(in: .vertical) {
                    answer
                    ScrollView { answer }.defaultScrollAnchor(.bottom)
                }
                .modifier(Capped(height: 250))
            }
            if !m.note.isEmpty {
                Button(action: m.onNote) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10))
                        Text(m.note).font(.ui(11.5, .medium)).multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .foregroundStyle(Ink.warm)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Ink.warm.opacity(0.16)))
                }.buttonStyle(.plain)
            }
            inputRow
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.top, 14).padding(.bottom, 14)
        .onAppear { focused = true }
        .onChange(of: m.focusToken) { focused = true }
    }

    private var answer: some View {
        Text(m.shown).font(.ui(14)).foregroundStyle(Ink.primary).lineSpacing(2.5)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var lookText: String {
        if !contextText.isEmpty, m.seeing || m.phase == .answer { return contextText }  // what he was shown
        switch m.look {
        case .never: return "Not looking"
        case .ifNeeded: return "Looks only if needed"
        case .always: return "Will look at your window"
        }
    }

    /// "LOOKING AT SAFARI - WEATHER IN BARCELONA" becomes "Safari · Weather In Barcelona".
    private var contextText: String {
        var s = m.context
        for prefix in ["LOOKING AT ", "IN "] where s.hasPrefix(prefix) { s.removeFirst(prefix.count); break }
        return s.split(separator: " - ", maxSplits: 1).map { part in
            part == part.uppercased() ? part.capitalized : String(part)
        }.joined(separator: " · ")
    }

    /// "CTRL+OPT+SPACE" becomes "⌃⌥Space".
    private var hotkey: String {
        m.hotkeyLabel.split(separator: "+").map { key -> String in
            switch key {
            case "CTRL": return "⌃"
            case "OPT": return "⌥"
            case "CMD": return "⌘"
            case "SHIFT": return "⇧"
            default: return key.count > 1 ? key.capitalized : String(key)
            }
        }.joined()
    }

    @ViewBuilder private var inputRow: some View {
        HStack(alignment: .center, spacing: 8) {
            if m.phase == .listening {
                Image(systemName: "mic.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(Ink.warm)
                Text(m.input.isEmpty ? "Listening…" : m.input).font(.ui(13.5))
                    .foregroundStyle(m.input.isEmpty ? Ink.faint : Ink.primary).lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("release to send").font(.ui(10.5, .medium)).foregroundStyle(Ink.faint)
            } else {
                TextField("", text: $m.input, prompt: Text("Ask anything").foregroundColor(Ink.faint))
                    .textFieldStyle(.plain).font(.ui(13.5)).foregroundStyle(Ink.primary).tint(.white)
                    .focused($focused)
                    .onSubmit { m.onSubmit(m.input) }
                if !m.input.isEmpty {
                    Button { m.onSubmit(m.input) } label: {
                        Image(systemName: "arrow.up.circle.fill").font(.system(size: 18))
                            .foregroundStyle(Color.white)
                    }.buttonStyle(.plain)
                } else if !hotkey.isEmpty {
                    Text("hold \(hotkey) to talk").font(.ui(10.5, .medium)).foregroundStyle(Ink.faint)
                }
            }
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(minHeight: 34)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Ink.field))
    }
}
