import SwiftUI

/// How the robot head is posed in one frame. Lengths are in units of a 100 by 100 drawing box.
struct MascotPose {
    enum Eye { case arc, dot, wide }

    var eye: Eye = .arc
    var blink = 0.0          // 0 open, 1 shut
    var squint = 0.0         // 0 normal, 1 the big happy squint
    var lookX = 0.0
    var lookY = 0.0
    var mouth: Double?       // nil hides it, 0...1 is how far it is open
    var cheeks = 0.0
    var tilt = 0.0           // radians, around the chin
    var bob = 0.0            // down is positive
    var squash = 0.0         // positive is wider and shorter
    var sway = 0.0           // how far the antenna ball leans sideways
    var glow: Color?         // the antenna ball lights up in this colour
    var glowAmount = 0.0
}

extension MascotPose {
    /// The pose for a moment in time. `t` is seconds on any steady clock; `sinceChange` and
    /// `sinceLanded` count from the last change of phase and from the moment an answer arrived.
    static func at(phase: BuddyModel.Phase, speaking: Bool, level: Double, hovering: Bool,
                   t: Double, sinceChange: Double, sinceLanded: Double) -> MascotPose {
        var p = MascotPose()
        // At rest in the notch he holds still between small moments (a blink, a glance, a twitch of
        // the antenna), so nothing has to be redrawn in between. See `idleMoving`.
        let resting = phase == .idle && !hovering
        if !resting {
            p.bob = sin(t * 1.7) * 0.7
            p.sway = sin(t * 1.3) * 0.8
        }

        // A blink every few seconds, now and then a double one.
        let beat = t.truncatingRemainder(dividingBy: blinkEvery)
        if beat < 0.16 { p.blink = sin(.pi * beat / 0.16) }
        if Int(t / blinkEvery) % 3 == 0, beat > 0.30, beat < 0.46 { p.blink = sin(.pi * (beat - 0.30) / 0.16) }

        switch phase {
        case .idle:
            if hovering {
                p.squint = 1
                p.cheeks = 1
                p.blink = 0
                p.bob = abs(sin(t * 6)) * 2.5 - 1
                p.tilt = sin(t * 6) * 0.07
                p.sway = sin(t * 12) * 2.5
            } else {
                let c = t.truncatingRemainder(dividingBy: idleCycle)
                p.lookX = -4.5 * window(c, 3.0, 4.2) + 4.5 * window(c, 6.5, 7.7)
                p.lookY = -1.5 * window(c, 6.5, 7.7)
                if c > 15, c < 15.6 { p.sway = sin((c - 15) * .pi * 10) * 3.5 * (15.6 - c) / 0.6 }
            }
        case .ask:
            p.lookY = 2
            p.sway = sin(t * 2.2) * 1.4
        case .listening:
            p.eye = .wide
            p.blink *= 0.4
            p.tilt = 0.05
            p.glow = MascotArt.orange
            p.glowAmount = 0.65 + 0.35 * sin(t * 5)
        case .thinking:
            p.eye = .dot
            p.blink = 0
            p.lookX = sin(t * 2.2) * 5
            p.lookY = -5 + cos(t * 4.4) * 1
            p.tilt = sin(t * 1.1) * 0.07
            p.sway = sin(t * 5) * 2.2
            p.glow = .white
            p.glowAmount = 0.55 + 0.45 * sin(t * 7)
        case .answer where speaking:
            p.mouth = min(1, max(0, level))
            p.bob -= level * 1.2
            p.sway = sin(t * 7) * (0.8 + level * 2)
        case .answer:
            p.squint = 0.6
            p.cheeks = 0.8
        }

        if sinceChange >= 0, sinceChange < 0.16 { p.blink = max(p.blink, sin(.pi * sinceChange / 0.16)) }
        if sinceLanded >= 0, sinceLanded < 0.9 {  // a small happy bounce when the answer arrives
            p.bob += 6 * exp(-5 * sinceLanded) * sin(sinceLanded * 18)
            p.squash = 0.09 * exp(-6 * sinceLanded) * cos(sinceLanded * 18)
            p.sway += 4 * exp(-4 * sinceLanded) * sin(sinceLanded * 24)
        }
        return p
    }

    static let blinkEvery = 4.6
    static let idleCycle = 23.0

    /// Whether anything on his resting face moves at time `t`. It mirrors the timings in `at`.
    static func idleMoving(_ t: Double) -> Bool {
        let beat = t.truncatingRemainder(dividingBy: blinkEvery)
        if beat < 0.2 { return true }
        if Int(t / blinkEvery) % 3 == 0, beat > 0.26, beat < 0.5 { return true }
        let c = t.truncatingRemainder(dividingBy: idleCycle)
        for edge in [3.0, 4.02, 6.5, 7.52] where c > edge - 0.03 && c < edge + 0.22 { return true }
        return c > 15 && c < 15.65
    }

    /// 0 outside `a...b`, 1 inside, with soft edges.
    private static func window(_ x: Double, _ a: Double, _ b: Double) -> Double {
        let edge = 0.18
        let up = min(1, max(0, (x - a) / edge)), down = min(1, max(0, (b - x) / edge))
        let v = min(up, down)
        return v * v * (3 - 2 * v)
    }
}

/// Draws the head: a glossy white helmet, a black visor with two glowing eyes, ears and an antenna.
enum MascotArt {
    static let orange = Color(red: 1.0, green: 0.62, blue: 0.04)

    private static func grey(_ w: Double) -> Color { Color(white: w) }

    static func draw(_ ctx: inout GraphicsContext, in rect: CGRect, pose p: MascotPose) {
        let u = min(rect.width, rect.height) / 100
        ctx.translateBy(x: rect.midX - 50 * u, y: rect.midY - 50 * u)
        ctx.scaleBy(x: u, y: u)

        // Everything leans, bobs and squashes around the chin.
        ctx.translateBy(x: 50, y: 96 + p.bob)
        ctx.rotate(by: .radians(p.tilt))
        ctx.scaleBy(x: 1 + p.squash, y: 1 - p.squash)
        ctx.translateBy(x: -50, y: -96)

        let metal = Gradient(colors: [grey(0.80), grey(0.52)])

        // Antenna: a bendy stem, a ball, and the little dome it stands on.
        let ball = CGPoint(x: 50 + p.sway, y: 8)
        var stem = Path()
        stem.move(to: CGPoint(x: 50, y: 23))
        stem.addQuadCurve(to: ball, control: CGPoint(x: 50, y: 14))
        ctx.stroke(stem, with: .color(grey(0.62)), style: StrokeStyle(lineWidth: 3.2, lineCap: .round))
        ctx.fill(Path(ellipseIn: CGRect(x: 41, y: 18, width: 18, height: 10)),
                 with: .linearGradient(metal, startPoint: CGPoint(x: 50, y: 18), endPoint: CGPoint(x: 50, y: 28)))
        let ballRect = CGRect(x: ball.x - 6, y: ball.y - 6, width: 12, height: 12)
        ctx.fill(Path(ellipseIn: ballRect),
                 with: .radialGradient(Gradient(colors: [grey(0.95), grey(0.55)]),
                                       center: CGPoint(x: ball.x - 2, y: ball.y - 2.5), startRadius: 0, endRadius: 9))
        if let glow = p.glow, p.glowAmount > 0.01 {
            ctx.drawLayer { l in
                l.addFilter(.shadow(color: glow.opacity(0.9), radius: 5))
                l.opacity = p.glowAmount
                l.fill(Path(ellipseIn: ballRect), with: .color(glow))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: ball.x - 3.5, y: ball.y - 4, width: 3.5, height: 3)),
                     with: .color(.white.opacity(0.7 * p.glowAmount)))
        }

        // Ears, tucked behind the helmet.
        for x in [2.0, 85.0] {
            let ear = Path(roundedRect: CGRect(x: x, y: 47, width: 13, height: 26), cornerRadius: 6.5)
            ctx.fill(ear, with: .linearGradient(metal, startPoint: CGPoint(x: 50, y: 47), endPoint: CGPoint(x: 50, y: 73)))
            ctx.fill(Path(roundedRect: CGRect(x: x + (x < 50 ? 2 : 6), y: 52, width: 5, height: 16), cornerRadius: 2.5),
                     with: .color(grey(0.86)))
        }

        // Helmet: off-white with a soft highlight up top and shade towards the chin.
        let headRect = CGRect(x: 10, y: 22, width: 80, height: 74)
        let head = Path(roundedRect: headRect, cornerRadius: 28, style: .continuous)
        ctx.fill(head, with: .linearGradient(Gradient(stops: [.init(color: grey(0.99), location: 0),
                                                              .init(color: grey(0.94), location: 0.55),
                                                              .init(color: grey(0.76), location: 1)]),
                                             startPoint: CGPoint(x: 50, y: 22), endPoint: CGPoint(x: 50, y: 96)))
        ctx.drawLayer { l in
            l.clip(to: head)
            l.addFilter(.blur(radius: 3))
            l.fill(Path(ellipseIn: CGRect(x: 20, y: 24, width: 40, height: 9)), with: .color(.white))
            l.fill(Path(ellipseIn: CGRect(x: 8, y: 90, width: 84, height: 12)), with: .color(grey(0.55).opacity(0.55)))
        }

        // Visor: a recessed black screen with a faint reflection.
        let visorRect = CGRect(x: 18.5, y: 36, width: 63, height: 51)
        let visor = Path(roundedRect: visorRect, cornerRadius: 19, style: .continuous)
        ctx.stroke(visor, with: .linearGradient(Gradient(colors: [grey(0.62), grey(0.90)]),
                                                startPoint: CGPoint(x: 50, y: 36), endPoint: CGPoint(x: 50, y: 87)),
                   lineWidth: 2.4)
        ctx.fill(visor, with: .linearGradient(Gradient(colors: [grey(0.13), grey(0.02)]),
                                              startPoint: CGPoint(x: 50, y: 36), endPoint: CGPoint(x: 50, y: 70)))
        ctx.drawLayer { l in
            l.clip(to: visor)
            var shine = Path()
            shine.move(to: CGPoint(x: 52, y: 34)); shine.addLine(to: CGPoint(x: 68, y: 34))
            shine.addLine(to: CGPoint(x: 40, y: 90)); shine.addLine(to: CGPoint(x: 24, y: 90))
            shine.closeSubpath()
            l.fill(shine, with: .linearGradient(Gradient(colors: [.white.opacity(0.13), .white.opacity(0)]),
                                                startPoint: CGPoint(x: 60, y: 36), endPoint: CGPoint(x: 34, y: 80)))
        }

        // Face: glowing eyes, and a small mouth while he talks.
        let lift = p.mouth == nil ? 0.0 : -2.0
        ctx.drawLayer { l in
            l.clip(to: visor)
            if p.cheeks > 0.01 {
                l.drawLayer { c in
                    c.addFilter(.blur(radius: 2.2))
                    for x in [27.0, 73.0] {
                        c.fill(Path(ellipseIn: CGRect(x: x - 5, y: 69, width: 10, height: 6)),
                               with: .color(Color(red: 1, green: 0.45, blue: 0.62).opacity(0.75 * p.cheeks)))
                    }
                }
            }
            l.addFilter(.shadow(color: .white.opacity(0.85), radius: 3.2))
            for x in [36.0, 64.0] {
                let c = CGPoint(x: x + p.lookX, y: 63 + p.lookY + lift)
                let open = 1 - 0.88 * p.blink
                switch p.eye {
                case .arc:
                    let r = 8.6 + 1.4 * p.squint
                    var arc = Path()
                    arc.addArc(center: .zero, radius: r, startAngle: .degrees(180), endAngle: .degrees(360), clockwise: false)
                    let shape = arc.applying(CGAffineTransform(translationX: c.x, y: c.y + 3.5 - 1.5 * p.squint)
                        .scaledBy(x: 1, y: open * (1 - 0.22 * p.squint)))
                    l.stroke(shape, with: .color(.white), style: StrokeStyle(lineWidth: 5.4 + 0.6 * p.squint, lineCap: .round))
                case .dot:
                    l.fill(Path(ellipseIn: CGRect(x: c.x - 5.2, y: c.y - 6.2 * open, width: 10.4, height: 12.4 * open)),
                           with: .color(.white))
                case .wide:
                    l.fill(Path(ellipseIn: CGRect(x: c.x - 7, y: c.y - 8.6 * open, width: 14, height: 17.2 * open)),
                           with: .color(.white))
                }
            }
            if let m = p.mouth {
                let w = 9.0 - 2.0 * m, h = 2.6 + 7.4 * m
                l.fill(Path(roundedRect: CGRect(x: 50 - w / 2, y: 76.5 - h / 2, width: w, height: h),
                            cornerRadius: min(w, h) / 2), with: .color(.white))
            }
        }
    }
}

/// Frame times for the resting face: about 25 a second during a blink, glance or twitch, and none between.
struct RestingSchedule: TimelineSchedule {
    struct Entries: Sequence, IteratorProtocol {
        var t: Double
        mutating func next() -> Date? {
            var n = t + 0.04
            if !MascotPose.idleMoving(n), !MascotPose.idleMoving(t) {  // still now: skip to the next moment
                while !MascotPose.idleMoving(n) { n += 0.04 }
            }
            t = n
            return Date(timeIntervalSinceReferenceDate: n)
        }
    }

    func entries(from start: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(t: start.timeIntervalSinceReferenceDate - 0.04)
    }
}

/// The robot head in the island. His face follows what he is doing; his mouth follows the voice.
struct MascotView: View {
    @ObservedObject var m: BuddyModel
    var size: CGFloat = 30

    @State private var changedAt = Date.distantPast
    @State private var landedAt = Date.distantPast

    var body: some View {
        // Smooth while something is happening. At rest in the notch, frames are drawn only during
        // his small moments, which keeps the app close to idle.
        let lively = m.expanded || m.hovering || m.phase != .idle
        Group {
            if lively {
                TimelineView(.periodic(from: .now, by: 1.0 / 30)) { face($0.date) }
            } else {
                TimelineView(RestingSchedule()) { face($0.date) }
            }
        }
        .frame(width: size, height: size)
        .onChange(of: m.phase) { old, new in
            changedAt = Date()
            if new == .answer, old != .answer { landedAt = Date() }
        }
    }

    private func face(_ now: Date) -> some View {
        let pose = MascotPose.at(phase: m.phase, speaking: m.speaking, level: m.level, hovering: m.hovering,
                                 t: now.timeIntervalSinceReferenceDate,
                                 sinceChange: now.timeIntervalSince(changedAt),
                                 sinceLanded: now.timeIntervalSince(landedAt))
        return Canvas { ctx, canvas in
            MascotArt.draw(&ctx, in: CGRect(origin: .zero, size: canvas).insetBy(dx: 4, dy: 4), pose: pose)
        }
        .frame(width: size + 8, height: size + 8)  // spare room so a bounce or a glow is not cut off
        .padding(-4)
    }
}
