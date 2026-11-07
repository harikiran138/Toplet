import NovaCore
import NovaEmotion
import SwiftUI

/// How the face looks for a mood and a voice phase. Pure, so it is tested without drawing.
public struct FaceExpression: Equatable, Sendable {
    /// 0 closed … 1 wide open.
    public var eyeOpen: Double
    /// Where the eyes look, -1…1 on each axis (positive: right, up).
    public var lookX: Double
    public var lookY: Double
    /// Mouth shape: positive smiles, negative frowns.
    public var mouthCurve: Double
    /// Shows a small orbiting spark while Claude works.
    public var isThinking: Bool

    public static func make(mood: Mood, phase: VoicePhase) -> FaceExpression {
        let strength = 0.4 + mood.intensity * 0.6
        var e = FaceExpression(eyeOpen: 0.8, lookX: 0, lookY: 0, mouthCurve: 0.25, isThinking: false)
        switch mood.emotion {
        case "happy", "excited", "playful", "warm":
            e.mouthCurve = 0.55 * strength + 0.2
            e.eyeOpen = 0.7
        case "concerned", "apologetic", "sad":
            e.mouthCurve = -0.35 * strength
            e.eyeOpen = 0.75
        case "serious", "focused":
            e.mouthCurve = 0.02
            e.eyeOpen = 0.65
        default:
            break
        }
        switch phase {
        case .listening, .interrupting:
            e.eyeOpen = 1
        case .working, .connecting:
            e.lookX = 0.45
            e.lookY = 0.5
            e.isThinking = true
        case .stopped, .unavailable:
            e.eyeOpen = min(e.eyeOpen, 0.35)
        default:
            break
        }
        return e
    }
}

/// Nova's face: a small teal glass head with eyes that blink and look, and a mouth that moves
/// with Claude's voice. Animates only while a conversation is on; otherwise it is a still image.
public struct CompanionFace: View {
    var mood: Mood
    var phase: VoicePhase
    /// Claude's speaking level, 0…1, for the mouth.
    var voiceLevel: Double
    var accent: Color
    var size: CGFloat
    /// System setting: with Reduce Motion on, the face holds still (its expression still changes).
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(mood: Mood, phase: VoicePhase, voiceLevel: Double, accent: Color, size: CGFloat) {
        self.mood = mood
        self.phase = phase
        self.voiceLevel = voiceLevel
        self.accent = accent
        self.size = size
    }

    public var body: some View {
        let isAnimating = phase.isLive && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !isAnimating)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let face = FaceExpression.make(mood: mood, phase: phase)
            Canvas { gc, box in
                draw(in: &gc, size: box, face: face, time: isAnimating ? t : 0)
            }
            .frame(width: size, height: size)
        }
        .accessibilityLabel("Nova, \(mood.emotion), \(phase.rawValue)")
    }

    private func draw(in gc: inout GraphicsContext, size box: CGSize, face: FaceExpression, time t: Double) {
        let s = min(box.width, box.height)
        // Breathing: a slow 2 % swell while live.
        let breathe = 1 + 0.02 * sin(t * 1.6)
        let headRect = CGRect(x: s * 0.06, y: s * 0.08, width: s * 0.88 * breathe, height: s * 0.82 * breathe)
        let head = Path(roundedRect: headRect, cornerRadius: s * 0.3, style: .continuous)
        gc.fill(head, with: .linearGradient(
            Gradient(colors: [accent.opacity(0.55), Color(red: 0.06, green: 0.31, blue: 0.35).opacity(0.9)]),
            startPoint: CGPoint(x: headRect.midX, y: headRect.minY), endPoint: CGPoint(x: headRect.midX, y: headRect.maxY)))
        gc.stroke(head, with: .color(.white.opacity(0.45)), lineWidth: max(1, s * 0.03))
        // Glass highlight across the top.
        let shine = Path(roundedRect: CGRect(x: headRect.minX + s * 0.12, y: headRect.minY + s * 0.06, width: headRect.width * 0.6, height: s * 0.12), cornerRadius: s * 0.06)
        gc.fill(shine, with: .color(.white.opacity(0.18)))

        // Blink: a quick close every few seconds.
        let blinkPhase = t.truncatingRemainder(dividingBy: 4.2)
        let blink = blinkPhase < 0.14 ? abs(blinkPhase - 0.07) / 0.07 : 1
        let open = max(0.08, face.eyeOpen * blink)
        let eyeW = s * 0.12, eyeH = s * 0.16 * open
        let lookX = face.lookX * s * 0.05, lookY = -face.lookY * s * 0.05
        for dx in [-0.17, 0.17] {
            let c = CGPoint(x: headRect.midX + dx * s + lookX, y: headRect.minY + headRect.height * 0.42 + lookY)
            gc.fill(Path(ellipseIn: CGRect(x: c.x - eyeW / 2, y: c.y - eyeH / 2, width: eyeW, height: eyeH)), with: .color(.white))
        }

        // Mouth: a curve that opens with Claude's voice.
        let mouthY = headRect.minY + headRect.height * 0.7
        let width = s * 0.3
        let openAmount = phase == .speaking ? min(1, voiceLevel * 1.4) : 0
        var mouth = Path()
        mouth.move(to: CGPoint(x: headRect.midX - width / 2, y: mouthY))
        mouth.addQuadCurve(to: CGPoint(x: headRect.midX + width / 2, y: mouthY),
                           control: CGPoint(x: headRect.midX, y: mouthY + s * 0.14 * face.mouthCurve + s * 0.16 * openAmount))
        if openAmount > 0.05 {
            mouth.addQuadCurve(to: CGPoint(x: headRect.midX - width / 2, y: mouthY),
                               control: CGPoint(x: headRect.midX, y: mouthY + s * 0.02))
            gc.fill(mouth, with: .color(.white.opacity(0.85)))
        } else {
            gc.stroke(mouth, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: max(1.2, s * 0.05), lineCap: .round))
        }

        // Thinking: a spark circling the head.
        if face.isThinking {
            let a = t * 3
            let r = s * 0.46
            let p = CGPoint(x: box.width / 2 + cos(a) * r, y: box.height / 2 + sin(a) * r)
            gc.fill(Path(ellipseIn: CGRect(x: p.x - s * 0.05, y: p.y - s * 0.05, width: s * 0.1, height: s * 0.1)), with: .color(accent))
        }
    }
}
