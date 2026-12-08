import AppKit
import SwiftUI

enum RowBackground: String, CaseIterable {
    case plain = "Plain"
    case alternating = "Alternating"
    case tinted = "Tinted"
}

struct RowAppearance: Equatable {
    var fontSize: Double = 12
    var iconSize: Double = 16
    var minimumHeight: Double = 24
    var background: RowBackground = .alternating
    var tintRGB: Int = 0x7787AD
    var tintStrength: Double = 15
    var emphasizeDetails = false

    // A row must fit the largest control even at the smallest selected height.
    var height: Double { max(minimumHeight, iconSize + 6, ceil(fontSize * 1.35) + 6) }
    var iconResolution: FileIconSize { iconSize > 24 ? .compact : .row }

    var tint: NSColor {
        NSColor(srgbRed: Double(tintRGB >> 16 & 255) / 255,
                green: Double(tintRGB >> 8 & 255) / 255,
                blue: Double(tintRGB & 255) / 255, alpha: 1)
    }

    var tintOverlay: NSColor { tint.withAlphaComponent(tintStrength / 100) }

    func color(at index: Int) -> Color {
        switch background {
        case .plain: .clear
        case .alternating: Color(nsColor: NSColor.alternatingContentBackgroundColors[index % 2])
        case .tinted: index.isMultiple(of: 2) ? .clear : Color(nsColor: tintOverlay)
        }
    }
}

struct BrowserAppearance: DynamicProperty {
    @AppStorage("appearance.gridIconSize") var gridIconSize = 64.0
    @AppStorage("appearance.galleryIconSize") var galleryIconSize = 64.0
    @AppStorage("appearance.rowIconSize") var rowIconSize = 16.0
    @AppStorage("appearance.tileFontSize") var tileFontSize = 12.0
    @AppStorage("appearance.rowFontSize") var rowFontSize = 12.0
    @AppStorage("appearance.rowHeight") var rowHeight = 24.0
    @AppStorage("appearance.gridSpacing") var gridSpacing = 14.0
    @AppStorage("appearance.gridNameLines") var gridNameLines = 2
    @AppStorage("appearance.rowBackground") var rowBackground = RowBackground.alternating
    @AppStorage("appearance.rowTint") var rowTint = 0x7787AD
    @AppStorage("appearance.rowTintStrength") var rowTintStrength = 15.0
    @AppStorage("appearance.emphasizeDetails") var emphasizeDetails = false

    var rows: RowAppearance {
        RowAppearance(fontSize: rowFontSize, iconSize: rowIconSize, minimumHeight: rowHeight,
                      background: rowBackground, tintRGB: rowTint, tintStrength: rowTintStrength,
                      emphasizeDetails: emphasizeDetails)
    }

    var gridCellWidth: Double { max(gridIconSize + 55, tileFontSize * 7) }

    func reset() {
        let defaults = RowAppearance()
        gridIconSize = 64; galleryIconSize = 64
        gridSpacing = 14; gridNameLines = 2; tileFontSize = 12
        rowIconSize = defaults.iconSize; rowFontSize = defaults.fontSize; rowHeight = defaults.minimumHeight
        rowBackground = defaults.background; rowTint = defaults.tintRGB; rowTintStrength = defaults.tintStrength
        emphasizeDetails = defaults.emphasizeDetails
    }
}

struct AppearanceSettings: View {
    private var appearance = BrowserAppearance()

    var body: some View {
        Form {
            Section("List and Columns") {
                measure("Text Size", value: appearance.$rowFontSize, in: 10...22)
                measure("Icon Size", value: appearance.$rowIconSize, in: 12...40)
                measure("Minimum Row Height", value: appearance.$rowHeight, in: 22...64)
                Picker("Row Background", selection: appearance.$rowBackground) {
                    ForEach(RowBackground.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                if appearance.rowBackground == .tinted {
                    ColorPicker("Alternate Row Tint", selection: tint, supportsOpacity: false)
                    measure("Tint Strength", value: appearance.$rowTintStrength, in: 5...30, unit: "%")
                }
                Toggle("Increase contrast for file details", isOn: appearance.$emphasizeDetails)
                rowPreview
            }
            Section("Icon Grid and Gallery") {
                measure("Grid Icon Size", value: appearance.$gridIconSize, in: 24...144)
                measure("Gallery Thumbnail Size", value: appearance.$galleryIconSize, in: 32...128)
                measure("Label Text Size", value: appearance.$tileFontSize, in: 10...22)
                measure("Grid Spacing", value: appearance.$gridSpacing, in: 6...32)
                Picker("Grid Name Lines", selection: appearance.$gridNameLines) {
                    ForEach(1...3, id: \.self) { Text("\($0)").tag($0) }
                }
                tilePreview
            }
            Button("Reset Sizes and Colors") { appearance.reset() }
        }
        .formStyle(.grouped)
    }

    private func measure(_ title: String, value: Binding<Double>, in range: ClosedRange<Double>, unit: String = "pt")
        -> some View
    {
        LabeledContent(title) {
            HStack(spacing: 10) {
                Slider(value: Binding(get: { value.wrappedValue }, set: { value.wrappedValue = $0.rounded() }),
                       in: range) { Text(title) }
                    .labelsHidden()
                    .frame(width: 155)
                Text("\(Int(value.wrappedValue)) \(unit)").monospacedDigit()
                    .foregroundStyle(.secondary)
                    .frame(width: 46, alignment: .trailing)
                    .accessibilityHidden(true)
            }
        }
    }

    private var tint: Binding<Color> {
        Binding(get: { Color(nsColor: appearance.rows.tint) }, set: {
            guard let color = NSColor($0).usingColorSpace(.sRGB) else { return }
            appearance.rowTint = [color.redComponent, color.greenComponent, color.blueComponent]
                .reduce(0) { ($0 << 8) | Int((min(1, max(0, $1)) * 255).rounded()) }
        })
    }

    private var rowPreview: some View {
        VStack(spacing: 0) {
            sampleRow("Projects", icon: "folder", detail: "Folder", index: 0)
            sampleRow("Annual Report.pdf", icon: "doc.richtext", detail: "PDF", index: 1)
        }
        .background(Color(nsColor: .controlBackgroundColor), in: .rect(cornerRadius: 6))
        .clipShape(.rect(cornerRadius: 6))
        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(.quaternary) }
        .accessibilityLabel("List preview")
    }

    private func sampleRow(_ name: String, icon: String, detail: String, index: Int) -> some View {
        let rows = appearance.rows
        return HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: rows.iconSize))
                .frame(width: rows.iconSize, height: rows.iconSize)
                .foregroundStyle(.tint)
            Text(name).lineLimit(1)
            Spacer()
            Text(detail).foregroundStyle(rows.emphasizeDetails ? .primary : .secondary)
        }
        .font(.system(size: rows.fontSize))
        .padding(.horizontal, 10)
        .frame(height: rows.height)
        .background(rows.color(at: index))
    }

    private var tilePreview: some View {
        let realHeight = max(appearance.gridIconSize, appearance.galleryIconSize)
        return HStack(alignment: .top, spacing: appearance.gridSpacing) {
            tileSample("Design Assets", icon: "folder.fill", size: appearance.gridIconSize)
            tileSample("Annual Report.pdf", icon: "doc.richtext.fill", size: appearance.galleryIconSize)
        }
        .frame(minHeight: realHeight + 20)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .accessibilityLabel("Grid and gallery preview")
    }

    private func tileSample(_ name: String, icon: String, size: Double) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon)
                .resizable().scaledToFit().foregroundStyle(.tint)
                .frame(width: size, height: size)
            Text(name).multilineTextAlignment(.center)
                .font(.system(size: appearance.tileFontSize))
                .lineLimit(appearance.gridNameLines)
        }
        .frame(width: max(size + 16, appearance.tileFontSize * 5))
    }
}
