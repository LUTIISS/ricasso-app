import SwiftUI

/// The logo: a folding knife with its tools open.
///
/// The blade has two parts. The long one is sharp. The short one next to the handle is not, and it is the one with a
/// color of its own: the ricasso, the place for a finger.
public struct Knife {
    public var handle: Path
    public var blade: Path
    public var ricasso: Path
    public var tools: Path

    /// `gap` is the air between the handle and what comes out of it. A small picture needs more of it, fewer tools and
    /// plainer ones.
    public init(in rect: CGRect, gap: CGFloat = 4.5, isSimple: Bool = false) {
        let body = CGRect(x: 0, y: 0, width: 66, height: 24)
        var handle = Path(roundedRect: body, cornerRadius: 12)
        let front = CGPoint(x: 56, y: 9)
        let back = CGPoint(x: 11, y: 9)
        var (blade, ricasso) = Self.blade(from: front, length: 66, width: isSimple ? 18 : 16, ricasso: 21)
        var tools: Path
        if isSimple {
            tools = Self.turned(Path(roundedRect: CGRect(x: back.x, y: back.y - 7, width: 42, height: 14), cornerRadius: 3), by: -80, around: back)
        } else {
            tools = Self.turned(Self.opener(from: back, length: 42, width: 12), by: -80, around: back)
            tools.addPath(Self.turned(Self.smallBlade(from: front, length: 41, width: 12), by: -74, around: front))
        }

        // The handle lies on top of everything that folds into it.
        let cut = Path(roundedRect: body.insetBy(dx: -gap, dy: -gap), cornerRadius: 12 + gap)
        blade = blade.subtracting(cut)
        ricasso = ricasso.subtracting(cut)
        tools = tools.subtracting(cut)

        let tilt = CGAffineTransform(rotationAngle: -38 * .pi / 180)
        var whole = handle
        for path in [blade, ricasso, tools] { whole.addPath(path) }
        let bounds = whole.applying(tilt).boundingRect
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        let place = tilt
            .concatenating(CGAffineTransform(translationX: -bounds.midX, y: -bounds.midY))
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: rect.midX, y: rect.midY))
        handle = handle.applying(place)
        self.handle = handle
        self.blade = blade.applying(place)
        self.ricasso = ricasso.applying(place)
        self.tools = tools.applying(place)
    }

    /// Everything lies to the right of its pivot with the edge down, and is turned afterwards.
    private static func blade(from pivot: CGPoint, length: CGFloat, width: CGFloat, ricasso: CGFloat) -> (blade: Path, ricasso: Path) {
        let (top, bottom, start) = (pivot.y - width / 2, pivot.y + width / 2, pivot.x + ricasso)
        let blade = Path { path in
            path.move(to: CGPoint(x: start, y: top))
            path.addLine(to: CGPoint(x: pivot.x + length * 0.72, y: top))
            path.addQuadCurve(to: CGPoint(x: pivot.x + length, y: pivot.y + 1.5), control: CGPoint(x: pivot.x + length * 0.9, y: top))
            path.addQuadCurve(to: CGPoint(x: pivot.x + length * 0.62, y: bottom), control: CGPoint(x: pivot.x + length * 0.84, y: bottom))
            path.addLine(to: CGPoint(x: start + 3, y: bottom))
            // The notch where the edge begins.
            path.addQuadCurve(to: CGPoint(x: start, y: bottom - 3.5), control: CGPoint(x: start, y: bottom))
            path.closeSubpath()
        }
        return (blade, Path(CGRect(x: pivot.x, y: top, width: ricasso, height: width - 3.5)))
    }

    private static func smallBlade(from pivot: CGPoint, length: CGFloat, width: CGFloat) -> Path {
        let (top, bottom) = (pivot.y - width / 2, pivot.y + width / 2)
        return Path { path in
            path.move(to: CGPoint(x: pivot.x, y: top))
            path.addLine(to: CGPoint(x: pivot.x + length * 0.66, y: top))
            path.addQuadCurve(to: CGPoint(x: pivot.x + length, y: pivot.y + 1), control: CGPoint(x: pivot.x + length * 0.88, y: top))
            path.addQuadCurve(to: CGPoint(x: pivot.x + length * 0.6, y: bottom), control: CGPoint(x: pivot.x + length * 0.82, y: bottom))
            path.addLine(to: CGPoint(x: pivot.x, y: bottom))
            path.closeSubpath()
        }
    }

    /// A screwdriver with a hook for bottle caps.
    private static func opener(from pivot: CGPoint, length: CGFloat, width: CGFloat) -> Path {
        let (top, bottom, lip) = (pivot.y - width / 2, pivot.y + width / 2, pivot.y + width * 0.2)
        return Path { path in
            path.move(to: CGPoint(x: pivot.x, y: top))
            path.addLine(to: CGPoint(x: pivot.x + length, y: top))
            path.addLine(to: CGPoint(x: pivot.x + length, y: lip))
            path.addLine(to: CGPoint(x: pivot.x + length * 0.82, y: lip))
            path.addQuadCurve(to: CGPoint(x: pivot.x + length * 0.6, y: lip), control: CGPoint(x: pivot.x + length * 0.71, y: pivot.y - width * 0.42))
            path.addLine(to: CGPoint(x: pivot.x + length * 0.55, y: bottom))
            path.addLine(to: CGPoint(x: pivot.x, y: bottom))
            path.closeSubpath()
        }
    }

    private static func turned(_ path: Path, by degrees: Double, around pivot: CGPoint) -> Path {
        path.applying(CGAffineTransform(translationX: -pivot.x, y: -pivot.y))
            .applying(CGAffineTransform(rotationAngle: degrees * .pi / 180))
            .applying(CGAffineTransform(translationX: pivot.x, y: pivot.y))
    }
}

/// The logo in two flat colors.
struct KnifeMark: View {
    var ink = Theme.ink

    var body: some View {
        Canvas { context, size in
            let knife = Knife(in: CGRect(origin: .zero, size: size))
            for path in [knife.handle, knife.blade, knife.tools] { context.fill(path, with: .color(ink)) }
            context.fill(knife.ricasso, with: .color(Theme.accent))
        }
        .accessibilityHidden(true)
    }
}
