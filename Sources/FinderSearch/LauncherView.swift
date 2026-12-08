import AppKit
import SwiftUI

struct LauncherView: View {
    static let width: CGFloat = 600
    static let inputHeight: CGFloat = 60
    private static let rowHeight: CGFloat = 46
    private static let footerHeight: CGFloat = 44
    private static let visibleRows = 6
    static let maximumHeight = inputHeight + 2 + CGFloat(visibleRows) * rowHeight + footerHeight

    static func panelFrame(on screen: CGRect, height: CGFloat = inputHeight) -> CGRect {
        let margin: CGFloat = 12
        let panelWidth = min(width, max(1, screen.width - 2 * margin))
        let preferredTop = screen.maxY - screen.height / 3 + inputHeight / 2
        let top = min(screen.maxY - margin, max(preferredTop, screen.minY + maximumHeight + margin))
        return CGRect(x: screen.midX - panelWidth / 2, y: top - height, width: panelWidth, height: height)
    }

    @ObservedObject var model: LauncherModel
    @AppStorage(BrowserPreferences.extensionsKey) private var showExtensions = true
    let field: NSTextField
    let open: (LauncherResult) -> Void
    let showAll: () -> Void
    let resize: (CGFloat) -> Void

    private var resultHeight: CGFloat { CGFloat(min(Self.visibleRows, model.results.count)) * Self.rowHeight }
    private var height: CGFloat {
        Self.inputHeight + (resultHeight > 0 ? 1 + resultHeight : 0)
            + (model.query.isEmpty ? 0 : 1 + Self.footerHeight)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").font(.title2).foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                LauncherInput(field: field)
                    .frame(height: field.intrinsicContentSize.height)
            }
            .padding(.horizontal, 20)
            .frame(height: Self.inputHeight)

            if resultHeight > 0 {
                Divider().frame(height: 1)
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(spacing: 0) {
                            ForEach(model.results) { result in
                                row(result).id(result.id)
                            }
                        }.padding(.horizontal, 8)
                    }
                    .onChange(of: model.selectedID) { _, selected in
                        if let selected { proxy.scrollTo(selected) }
                    }
                }
                .frame(height: resultHeight)
            }

            if !model.query.isEmpty {
                Divider().frame(height: 1)
                HStack {
                    if let status = model.status {
                        Text(status).foregroundStyle(.secondary).lineLimit(1).help(status)
                    }
                    Spacer(minLength: 8)
                    Button(action: showAll) {
                        Label("Show All in FinderSearch", systemImage: "macwindow")
                    }
                    .help("Show all results in FinderSearch (⌘↩)")
                }
                .padding(.horizontal, 12)
                .frame(height: Self.footerHeight)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(.regularMaterial, in: .rect(cornerRadius: 16))
        .clipShape(.rect(cornerRadius: 16))
        .onChange(of: height, initial: true) { _, newHeight in resize(newHeight) }
    }

    private func row(_ result: LauncherResult) -> some View {
        let selected = model.selectedID == result.id
        return Button { open(result) } label: {
            HStack(spacing: 10) {
                FileIcon(hit: result.hit, allowFileAccess: result.isCatalogApplication)
                    .frame(width: 26, height: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(result.title == result.hit.name
                         ? result.hit.displayName(showExtensions: showExtensions) : result.title)
                        .lineLimit(1)
                    Text(result.hit.parent).font(.caption).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: Self.rowHeight - 4)
            .contentShape(Rectangle())
            .background {
                if selected {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(Color(nsColor: .selectedContentBackgroundColor).opacity(0.24))
                }
            }
        }
        .buttonStyle(.plain)
        .frame(height: Self.rowHeight)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct LauncherInput: NSViewRepresentable {
    let field: NSTextField
    func makeNSView(context: Context) -> NSTextField { field }
    func updateNSView(_ nsView: NSTextField, context: Context) {}
}
