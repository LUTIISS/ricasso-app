import RicassoUI
import SwiftUI

/// The app icon: the knife on a tile of night-blue glass. The same drawing as the logo, with light on it.
struct IconArt: View {
    static let side: CGFloat = 1024
    /// Small icons in Finder and in the menus: fewer tools, thicker gaps.
    var isSmall = false

    var body: some View {
        Canvas { context, _ in
            // The grid of macOS icons: an 824-point tile inside a 1024-point canvas.
            let tile = CGRect(x: 100, y: 100, width: 824, height: 824)
            let shape = Path(roundedRect: tile, cornerSize: CGSize(width: 186, height: 186), style: .continuous)
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(0.32), radius: 15, y: 13))
                layer.fill(shape, with: .color(Self.night))
            }
            context.clip(to: shape)
            context.fill(shape, with: .linearGradient(
                Gradient(colors: [Color(red: 0.20, green: 0.28, blue: 0.45), Color(red: 0.085, green: 0.125, blue: 0.225), Color(red: 0.05, green: 0.075, blue: 0.145)]),
                startPoint: CGPoint(x: 250, y: 100), endPoint: CGPoint(x: 760, y: 924)
            ))
            // Polished: one soft light from above, cut by a straight edge.
            var sheen = Path()
            sheen.move(to: CGPoint(x: 100, y: 100))
            sheen.addLine(to: CGPoint(x: 924, y: 100))
            sheen.addLine(to: CGPoint(x: 924, y: 250))
            sheen.addLine(to: CGPoint(x: 100, y: 610))
            sheen.closeSubpath()
            context.fill(sheen, with: .linearGradient(Gradient(colors: [.white.opacity(0.10), .white.opacity(0.015)]), startPoint: CGPoint(x: 400, y: 100), endPoint: CGPoint(x: 540, y: 480)))
            context.stroke(shape, with: .linearGradient(Gradient(colors: [.white.opacity(0.42), .white.opacity(0.05), .white.opacity(0.16)]), startPoint: CGPoint(x: 260, y: 100), endPoint: CGPoint(x: 760, y: 924)), lineWidth: 7)

            let knife = Knife(in: tile.insetBy(dx: isSmall ? 78 : 94, dy: isSmall ? 78 : 94), gap: isSmall ? 5.5 : 3.2, isSimple: isSmall)
            let bounds = tile.insetBy(dx: 128, dy: 128)
            context.drawLayer { layer in
                layer.addFilter(.shadow(color: .black.opacity(0.45), radius: 20, x: 0, y: 20))
                let steel = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [Color(red: 0.97, green: 0.98, blue: 1), Color(red: 0.72, green: 0.78, blue: 0.88)]),
                    startPoint: CGPoint(x: bounds.minX + 120, y: bounds.minY), endPoint: CGPoint(x: bounds.maxX, y: bounds.maxY - 160)
                )
                layer.fill(knife.tools, with: steel)
                layer.fill(knife.blade, with: steel)
                layer.fill(knife.ricasso, with: .linearGradient(
                    Gradient(colors: [Color(red: 0.64, green: 0.78, blue: 1), Color(red: 0.40, green: 0.58, blue: 0.92)]),
                    startPoint: CGPoint(x: knife.ricasso.boundingRect.minX, y: knife.ricasso.boundingRect.minY),
                    endPoint: CGPoint(x: knife.ricasso.boundingRect.maxX, y: knife.ricasso.boundingRect.maxY)
                ))
                layer.fill(knife.handle, with: .linearGradient(
                    Gradient(colors: [Color(red: 0.42, green: 0.56, blue: 0.83), Color(red: 0.20, green: 0.30, blue: 0.52)]),
                    startPoint: CGPoint(x: knife.handle.boundingRect.minX + 60, y: knife.handle.boundingRect.minY),
                    endPoint: CGPoint(x: knife.handle.boundingRect.maxX - 40, y: knife.handle.boundingRect.maxY)
                ))
            }
            context.stroke(knife.handle, with: .linearGradient(
                Gradient(colors: [.white.opacity(0.65), .white.opacity(0.05)]),
                startPoint: CGPoint(x: knife.handle.boundingRect.midX - 60, y: knife.handle.boundingRect.minY),
                endPoint: CGPoint(x: knife.handle.boundingRect.midX + 60, y: knife.handle.boundingRect.maxY)
            ), lineWidth: 5)
        }
        .frame(width: Self.side, height: Self.side)
    }

    private static let night = Color(red: 0.07, green: 0.106, blue: 0.19)
}
