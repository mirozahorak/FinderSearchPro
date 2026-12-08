import SwiftUI

/// Draw placeholders in one pass without creating file cells, loading icons,
/// or adding animation work while the filesystem is busy.
struct FolderLoadingSkeleton: View {
    let mode: FileViewMode
    var iconSize: Double = 64
    var gridCellWidth: Double = 119
    var gridSpacing: Double = 14
    var rowHeight: Double = 24
    var rowIconSize: Double = 16

    var body: some View {
        VStack(spacing: 0) {
            if mode == .list {
                HStack(spacing: 0) {
                    Text("Name").frame(width: 300, alignment: .leading)
                    Text("Date Modified").frame(width: 180, alignment: .leading)
                    Text("Size").frame(width: 85, alignment: .leading)
                    Text("Kind").frame(maxWidth: .infinity, alignment: .leading)
                }
                .font(.system(size: 11)).padding(.leading, 18).frame(height: 27)
                .clipped()
                Divider()
            }
            Canvas { context, size in draw(context: context, size: size) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading files")
    }

    private func draw(context: GraphicsContext, size: CGSize) {
        let color = Color(nsColor: .tertiaryLabelColor).opacity(0.35)
        func block(_ x: Double, _ y: Double, _ w: Double, _ h: Double, radius: Double = 3) {
            guard w > 0 else { return }
            context.fill(
                Path(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius),
                with: .color(color))
        }
        switch mode {
        case .list, .columns:
            let inset = mode == .list ? 18.0 : 12.0
            for row in 0..<min(60, Int(size.height / rowHeight) + 1) {
                let center = (Double(row) + 0.5) * rowHeight
                block(inset, center - rowIconSize / 2, rowIconSize, rowIconSize)
                let width = mode == .list ? 210.0 : max(40, size.width - 62)
                block(inset + rowIconSize + 8, center - 4, width * [0.8, 0.6, 0.95, 0.7][row % 4], 8)
                if mode == .list {
                    block(318, center - 4, 112, 8)
                    block(526, center - 4, 48, 8)
                    block(588, center - 4, min(94, size.width - 600), 8)
                }
            }
        case .icons:
            let count = max(1, Int((size.width - 36 + gridSpacing) / (gridCellWidth + gridSpacing)))
            let cell = max(gridCellWidth, (size.width - 36) / Double(count))
            let height = iconSize + 58 + gridSpacing
            for row in 0..<min(12, Int(size.height / height) + 1) {
                for column in 0..<count {
                    let x = 18.0 + Double(column) * cell + (cell - iconSize) / 2
                    let y = 24.0 + Double(row) * height
                    block(x, y, iconSize, iconSize, radius: 5)
                    block(x - 7, y + iconSize + 14, iconSize + 14, 8)
                    block(x + 8, y + iconSize + 28, max(24, iconSize - 16), 8)
                }
            }
        case .gallery:
            let width = min(300, size.width * 0.5)
            let height = min(240, max(60, size.height - iconSize - 106))
            block(
                (size.width - width) / 2, max(20, (size.height - iconSize - 51 - height) / 2), width, height,
                radius: 5)
            for column in 0..<min(20, Int(size.width / (iconSize + 46)) + 1) {
                let x = 23.0 + Double(column) * (iconSize + 46)
                block(x, max(0, size.height - iconSize - 36), iconSize, iconSize, radius: 5)
                block(x - 8, max(0, size.height - 25), iconSize + 16, 8)
            }
        }
    }
}
