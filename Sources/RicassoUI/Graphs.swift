import SwiftUI

/// A graph made of dots, the way terminal monitors draw with braille. One column is one look at the Mac, the newest is on
/// the right.
struct DotGraph: View {
    /// From 0 to 1.
    let values: [Double]
    var color = Theme.accent
    /// `nil` takes all the height there is.
    var rows: Int?

    static let pitch: CGFloat = 4
    private static let dot: CGFloat = 2.2

    var body: some View {
        Canvas { context, size in
            let columns = Int(size.width / Self.pitch)
            let rows = rows ?? Int(size.height / Self.pitch)
            let shown = Array(values.suffix(columns))
            var lit = Path()
            var dim = Path()
            for column in 0..<columns {
                let index = column - (columns - shown.count)
                let value = index >= 0 ? shown[index] : 0
                // Something is always going on: one dot is "almost nothing", no dots at all is "no data yet".
                let height = index < 0 ? 0 : max(Int((value * Double(rows)).rounded()), 1)
                for row in 0..<rows {
                    let rect = CGRect(
                        x: size.width - CGFloat(columns - column) * Self.pitch + (Self.pitch - Self.dot) / 2,
                        y: size.height - CGFloat(row + 1) * Self.pitch + (Self.pitch - Self.dot) / 2, width: Self.dot, height: Self.dot
                    )
                    if row < height { lit.addEllipse(in: rect) } else { dim.addEllipse(in: rect) }
                }
            }
            context.fill(dim, with: .color(Theme.ink.opacity(0.055)))
            context.fill(lit, with: .linearGradient(Gradient(colors: [color, color.opacity(0.5)]), startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
        }
        .frame(height: rows.map { CGFloat($0) * Self.pitch })
        .accessibilityHidden(true)
    }
}

/// A bar made of cells: `▮▮▮▮▮▮▯▯`.
struct CellBar: View {
    let value: Double
    /// `nil` takes as many as fit into the width.
    var cells: Int?
    var color = Theme.accent
    var cellSize = CGSize(width: 5, height: 9)

    private static let gap: CGFloat = 2

    var body: some View {
        Canvas { context, size in
            let pitch = cellSize.width + Self.gap
            let count = cells ?? max(Int((size.width + Self.gap) / pitch), 1)
            for cell in 0..<count {
                let shape = Path(roundedRect: CGRect(x: CGFloat(cell) * pitch, y: 0, width: cellSize.width, height: cellSize.height), cornerRadius: 1)
                context.fill(shape, with: .color(Double(cell) + 0.5 < value * Double(count) ? color : Theme.ink.opacity(0.1)))
            }
        }
        .frame(width: cells.map { CGFloat($0) * (cellSize.width + Self.gap) - Self.gap }, height: cellSize.height)
        .accessibilityHidden(true)
    }
}
