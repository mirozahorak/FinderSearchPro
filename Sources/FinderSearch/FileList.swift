import SwiftUI
import AppKit

/// Fixed-height AppKit rows avoid SwiftUI Table's automatic-height diffing work
/// when hundreds of search results are replaced by a cached folder listing.
@MainActor struct FileList: NSViewRepresentable {
    @ObservedObject var model: SearchModel
    @ObservedObject private var clipboard = FileClipboard.shared
    @AppStorage(BrowserPreferences.extensionsKey) private var showExtensions = true
    let focusFiles: () -> Void
    let newTab: (URL) -> Void
    var addFavorite: (URL) -> Void = { _ in }
    var refineSearch: ((SearchRefinement) -> Void)? = nil
    var appearance = RowAppearance()

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NSScrollView { makeView(coordinator: context.coordinator) }
    func makeView(coordinator: Coordinator) -> NSScrollView {
        let table = BrowserTable()
        table.delegate = coordinator; table.dataSource = coordinator
        table.rowHeight = appearance.height; table.usesAutomaticRowHeights = false
        table.intercellSpacing = NSSize(width: 0, height: 0)
        table.allowsMultipleSelection = true
        table.usesAlternatingRowBackgroundColors = appearance.background == .alternating
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        for (key, title, width, minimum) in [
            ("name", "Name", 300.0, 180.0), ("modified", "Date Modified", 180.0, 145.0),
            ("size", "Size", 85.0, 70.0), ("kind", "Kind", 130.0, 90.0),
            ("where", "Where", 200.0, 130.0),
        ] {
            let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            column.title = title; column.width = width; column.minWidth = minimum
            if key != "where" {
                column.sortDescriptorPrototype = NSSortDescriptor(key: key, ascending: true)
            }
            table.addTableColumn(column)
        }
        table.target = coordinator; table.doubleAction = #selector(Coordinator.openClicked)
        table.dragExit = { [weak model = model] in model?.springLoader.cancel() }
        table.menuProvider = { [weak coordinator = coordinator] row in coordinator?.menu(for: row) }
        table.registerForDraggedTypes([.fileURL])
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: true)
        table.setDraggingSourceOperationMask([.copy, .move], forLocal: false)
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true;
        scroll.hasHorizontalScroller = true
        scroll.autohidesScrollers = true; scroll.drawsBackground = true; scroll.documentView = table
        coordinator.table = table
        let marquee = table.marquee
        marquee.frame = table.bounds
        marquee.autoresizingMask = [.width, .height]
        marquee.table = table
        marquee.pathForRow = { [weak coordinator] row in coordinator?.hit(at: row)?.path }
        table.addSubview(marquee)
        scroll.contentView.postsBoundsChangedNotifications = true
        coordinator.scrollObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak coordinator] _ in
            MainActor.assumeIsolated { coordinator?.rememberScroll() }
        }
        return scroll
    }
    func updateNSView(_ view: NSScrollView, context: Context) {
        context.coordinator.parent = self
        context.coordinator.update()
    }

    @MainActor final class Coordinator: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        var parent: FileList
        weak var table: BrowserTable?
        private enum GroupedRow {
            case header(ResultGroup)
            case file(Hit)
        }
        private var items: [Hit] = []
        private var sections: [ResultGroup] = []
        private var groupedRows: [GroupedRow]?
        private var rowCount: Int { groupedRows?.count ?? items.count }
        private var rowByPath: [String: Int] = [:]
        private var updating = false
        private weak var renameField: RenameTextField?
        private var actions: [Int: @MainActor () -> Void] = [:]
        var scrollObserver: NSObjectProtocol?
        private var restoredRoute: String?
        private var displayedTab: UUID?
        private var displayedExtensions: Bool?
        private var displayedSearchMode: Bool?
        private var displayedAppearance: RowAppearance?
        init(_ parent: FileList) { self.parent = parent }

        fileprivate func hit(at row: Int) -> Hit? {
            if let groupedRows {
                guard groupedRows.indices.contains(row), case .file(let hit) = groupedRows[row] else { return nil }
                return hit
            }
            return items.indices.contains(row) ? items[row] : nil
        }

        private func group(at row: Int) -> ResultGroup? {
            guard let groupedRows, groupedRows.indices.contains(row),
                  case .header(let section) = groupedRows[row] else { return nil }
            return section
        }

        func update() {
            guard let table else { return }
            table.marquee.configure(
                model: parent.model, identity: parent.model.route + ":" + parent.model.query)
            table.marquee.focusFiles = parent.focusFiles
            // Update existing cells without reloading rows or interrupting editing.
            let visible = table.rows(in: table.visibleRect)
            if visible.location != NSNotFound {
                for row in visible.location..<NSMaxRange(visible) {
                    guard let hit = hit(at: row) else { continue }
                    for column in 0..<table.numberOfColumns {
                        table.view(atColumn: column, row: row, makeIfNecessary: false)?.alphaValue =
                            parent.clipboard.opacity(for: hit.path)
                    }
                }
            }
            let switchingTab = displayedTab != parent.model.id
            if switchingTab {
                renameField?.cancelEditing(); renameField = nil
                displayedTab = parent.model.id; restoredRoute = nil
            }
            if let hit = parent.model.renaming, let row = rowByPath[hit.path] {
                updating = true; defer { updating = false }
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
                // Do not rebuild a live field editor when metadata or sorting
                // finishes; its draft and selection belong to the user.
                table.scrollRowToVisible(row)
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileCell,
                    let field = cell.textField as? RenameTextField
                {
                    let model = parent.model
                    renameField = field
                    field.begin(
                        hit, commit: { model.commitRename($0) }, cancel: { model.cancelRename() })
                }
                return
            }
            if renameField?.editingPath != nil { renameField?.cancelEditing() }
            updating = true; defer { updating = false }
            let next = parent.model.sortedHits
            let nextSections = parent.model.groupedResults?.sections ?? []
            table.tableColumn(withIdentifier: NSUserInterfaceItemIdentifier("where"))?.isHidden =
                !parent.model.isSearch
            if items != next || sections != nextSections || displayedExtensions != parent.showExtensions
                || displayedSearchMode != parent.model.isSearch || displayedAppearance != parent.appearance
            {
                if displayedAppearance != parent.appearance {
                    if table.rowHeight != parent.appearance.height { restoredRoute = nil }
                    table.rowHeight = parent.appearance.height
                    table.usesAlternatingRowBackgroundColors = parent.appearance.background == .alternating
                    displayedAppearance = parent.appearance
                }
                displayedExtensions = parent.showExtensions
                displayedSearchMode = parent.model.isSearch
                items = next
                sections = nextSections
                groupedRows = sections.isEmpty ? nil : sections.flatMap { group in
                    [.header(group)] + group.hits.map(GroupedRow.file)
                }
                rowByPath = Dictionary((0..<rowCount).compactMap { row in
                    hit(at: row).map { ($0.path, row) }
                }, uniquingKeysWith: { first, _ in first })
                table.reloadData()
            }
            let selected = IndexSet(parent.model.selection.compactMap { rowByPath[$0] })
            if table.selectedRowIndexes != selected {
                table.selectRowIndexes(selected, byExtendingSelection: false)
            }
            let key: String?
            switch parent.model.sort {
            case .name: key = "name";
            case .modified: key = "modified";
            case .size: key = "size";
            case .kind: key = "kind";
            case .relevance: key = nil
            }
            let descriptors =
                key.map { [NSSortDescriptor(key: $0, ascending: parent.model.ascending)] } ?? []
            if table.sortDescriptors != descriptors { table.sortDescriptors = descriptors }
            if restoredRoute != parent.model.route,
                let anchor = parent.model.scrollAnchor, let row = rowByPath[anchor],
                let scroll = table.enclosingScrollView
            {
                let y = table.rect(ofRow: row).minY + parent.model.scrollOffset
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
                restoredRoute = parent.model.route
            } else if parent.model.scrollAnchor == nil {
                if switchingTab, let scroll = table.enclosingScrollView {
                    scroll.contentView.scroll(to: .zero)
                    scroll.reflectScrolledClipView(scroll.contentView)
                }
                restoredRoute = parent.model.route
            }
            if let hit = parent.model.renaming, let row = rowByPath[hit.path],
                let cell = table.view(atColumn: 0, row: row, makeIfNecessary: true) as? FileCell,
                let field = cell.textField as? RenameTextField
            {
                table.scrollRowToVisible(row)
                renameField = field
                let model = parent.model
                field.begin(
                    hit, commit: { model.commitRename($0) }, cancel: { model.cancelRename() })
            }
        }
        func rememberScroll() {
            guard !updating, let table, let clip = table.enclosingScrollView?.contentView,
                !parent.model.loading
            else { return }
            var row = table.row(at: NSPoint(x: 1, y: clip.bounds.minY + 1))
            if group(at: row) != nil { row += 1 }
            guard let hit = hit(at: row) else { return }
            parent.model.scrollOffset = max(0, clip.bounds.minY - table.rect(ofRow: row).minY)
            if parent.model.scrollAnchor != hit.path {
                parent.model.scrollAnchor = hit.path
            }
        }
        deinit {
            if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        }
        func numberOfRows(in tableView: NSTableView) -> Int { rowCount }
        func tableView(_ tableView: NSTableView, isGroupRow row: Int) -> Bool { group(at: row) != nil }
        func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { hit(at: row) != nil }

        func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
            guard parent.appearance.background == .tinted, group(at: row) == nil else { return nil }
            let id = NSUserInterfaceItemIdentifier("tintedFileRow")
            let view = tableView.makeView(withIdentifier: id, owner: self) as? TintedFileRow
                ?? TintedFileRow()
            view.identifier = id
            view.tint = row.isMultiple(of: 2) ? nil : parent.appearance.tintOverlay
            return view
        }

        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int)
            -> NSView?
        {
            if let group = group(at: row) {
                let id = NSUserInterfaceItemIdentifier("resultGroupHeader")
                let cell = tableView.makeView(withIdentifier: id, owner: self) as? FileCell
                    ?? FileCell(identifier: id, withIcon: false)
                let detail = group.detail.map { "   \($0)" } ?? ""
                cell.textField?.stringValue = "\(group.title)   ·   \(group.hits.count)\(detail)"
                cell.textField?.font = .systemFont(ofSize: parent.appearance.fontSize, weight: .semibold)
                cell.textField?.textColor = .secondaryLabelColor
                cell.toolTip = group.detail ?? group.title
                cell.setAccessibilityLabel(cell.textField?.stringValue)
                return cell
            }
            guard let hit = hit(at: row), let tableColumn else { return nil }
            let key = tableColumn.identifier.rawValue
            let cell =
                tableView.makeView(withIdentifier: tableColumn.identifier, owner: self) as? FileCell
                ?? FileCell(identifier: tableColumn.identifier, withIcon: key == "name")
            cell.path = hit.path
            cell.alphaValue = parent.clipboard.opacity(for: hit.path)
            switch key {
            case "name":
                cell.textField?.stringValue = hit.displayName(showExtensions: parent.showExtensions)
            case "modified":
                cell.textField?.stringValue =
                    hit.metadataPending == true
                    ? "—" : Self.dateFormatter.string(from: hit.modified)
            case "size":
                cell.textField?.stringValue =
                    hit.kind == "dir" || hit.metadataPending == true
                    ? "—" : Self.sizeFormatter.string(fromByteCount: Int64(clamping: hit.size))
            case "kind": cell.textField?.stringValue = hit.typeName
            default: cell.textField?.stringValue = hit.parent
            }
            let appearance = parent.appearance
            cell.textField?.font = .systemFont(ofSize: appearance.fontSize)
            cell.textField?.textColor = key == "name" || appearance.emphasizeDetails
                ? .labelColor : .secondaryLabelColor
            cell.textField?.alignment = key == "size" ? .right : .left
            if key == "name" {
                cell.setIconSize(appearance.iconSize)
                let resolution = appearance.iconResolution
                let canRead = parent.model.allowsAutomaticFileReads(for: hit)
                cell.tagView?.configure(canRead ? hit.url : nil)
                cell.imageView?.image = FileIcons.shared.placeholder(hit, size: resolution)
                cell.iconTask?.cancel()
                guard canRead else { cell.iconTask = nil; return cell }
                cell.iconTask = Task { @MainActor [weak cell] in
                    guard let icon = await FileIcons.shared.load(hit, size: resolution) else { return }
                    guard !Task.isCancelled, let cell, cell.path == hit.path else { return }
                    cell.imageView?.image = icon
                }
            }
            return cell
        }
        private static let dateFormatter: DateFormatter = {
            let f = DateFormatter(); f.dateStyle = .medium; f.timeStyle = .short; return f
        }()
        private static let sizeFormatter: ByteCountFormatter = {
            let f = ByteCountFormatter(); f.countStyle = .file; return f
        }()
        func tableViewSelectionDidChange(_ notification: Notification) {
            guard !updating, let table else { return }
            parent.model.cancelRename()
            parent.focusFiles(); table.window?.makeFirstResponder(table)
            parent.model.selection = Set(table.selectedRowIndexes.compactMap { hit(at: $0)?.path })
        }
        func tableView(
            _ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]
        ) {
            guard !updating, let descriptor = tableView.sortDescriptors.first else { return }
            switch descriptor.key {
            case "modified": parent.model.sort = .modified;
            case "size": parent.model.sort = .size;
            case "kind": parent.model.sort = .kind;
            default: parent.model.sort = .name
            }
            parent.model.ascending = descriptor.ascending
        }
        @objc func openClicked() {
            guard let table, let hit = hit(at: table.clickedRow) else { return }
            parent.model.open(hit)
        }
        func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int)
            -> NSPasteboardWriting?
        { hit(at: row).map { $0.url as NSURL } }
        func tableView(
            _ tableView: NSTableView, validateDrop info: NSDraggingInfo, proposedRow row: Int,
            proposedDropOperation operation: NSTableView.DropOperation
        ) -> NSDragOperation {
            guard !parent.model.busy else { parent.model.springLoader.cancel(); return [] }
            let folder = hit(at: row).flatMap { $0.isFolder ? $0.url : nil }
            parent.model.hoverFolder(operation == .on ? folder : nil)
            if operation == .on {
                guard folder != nil else { return [] }
            } else {
                guard row >= rowCount, parent.model.canWriteHere else { return [] }
                tableView.setDropRow(-1, dropOperation: .on)
            }
            return NSEvent.modifierFlags.contains(.option)
                || !info.draggingSourceOperationMask.contains(.move) ? .copy : .move
        }
        func tableView(
            _ tableView: NSTableView, acceptDrop info: NSDraggingInfo, row: Int,
            dropOperation operation: NSTableView.DropOperation
        ) -> Bool {
            parent.model.springLoader.cancel()
            let destination: URL
            if operation == .on, let hit = hit(at: row), hit.isFolder {
                destination = hit.url
            } else if parent.model.canWriteHere && (row == -1 || row >= rowCount) {
                destination = parent.model.location
            } else {
                return false
            }
            let urls =
                info.draggingPasteboard.readObjects(
                    forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
                ?? []
            guard !urls.isEmpty, !parent.model.busy else { return false }
            parent.model.transfer(
                urls, to: destination,
                move: !NSEvent.modifierFlags.contains(.option)
                    && info.draggingSourceOperationMask.contains(.move))
            return true
        }
        func menu(for row: Int) -> NSMenu {
            let menu = NSMenu(); actions.removeAll()
            guard let table else { return menu }
            let model = parent.model
            @discardableResult func add(
                _ title: String, enabled: Bool = true, to submenu: NSMenu? = nil,
                _ action: @escaping @MainActor () -> Void
            ) -> NSMenuItem {
                let item = NSMenuItem(
                    title: title, action: #selector(runMenuAction(_:)), keyEquivalent: "")
                item.target = self; item.tag = actions.count; item.isEnabled = enabled
                actions[item.tag] = action; (submenu ?? menu).addItem(item)
                return item
            }
            menu.autoenablesItems = false
            if group(at: row) != nil { return menu }
            guard let hit = hit(at: row) else {
                let writable = model.canWriteHere && !model.busy
                add("New Folder", enabled: writable) { model.newFolder() }
                add("New Text File", enabled: writable) { model.newTextFile() }
                add("Paste Items", enabled: writable) { model.paste() }
                add("Move Items Here", enabled: writable) { model.paste(move: true) }
                menu.addItem(.separator())
                add("Open in New Tab", enabled: model.canWriteHere) { [weak self] in
                    self?.parent.newTab(model.location)
                }
                add("Add Folder to Sidebar", enabled: model.canWriteHere) { [weak self] in
                    self?.parent.addFavorite(model.location)
                }
                menu.addItem(.separator())
                let views = NSMenu(); views.autoenablesItems = false
                for mode in FileViewMode.allCases {
                    let item = add(mode.title, to: views) { model.viewMode = mode }
                    item.state = model.viewMode == mode ? .on : .off
                }
                let viewItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
                viewItem.submenu = views; menu.addItem(viewItem)
                let hidden = add("Show Hidden Files") { model.showHidden.toggle() }
                hidden.state = model.showHidden ? .on : .off
                add("Refresh", enabled: !model.busy) { model.schedule() }
                return menu
            }
            if !table.selectedRowIndexes.contains(row) {
                table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            add("Open") { model.open(hit) }
            if !hit.isFolder {
                let applications = NSMenu(); applications.autoenablesItems = false
                for application in OpenWithApps.applications(for: hit) {
                    add(OpenWithApps.title(application, for: hit), to: applications) {
                        model.openWith(application, hit: hit)
                    }
                }
                applications.addItem(.separator())
                add("Other…", to: applications) { model.chooseApplication(for: hit) }
                let item = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
                item.submenu = applications; menu.addItem(item)
            }
            add("Open in New Tab", enabled: hit.isFolder) { [weak self] in
                self?.parent.newTab(hit.url)
            }
            add("Quick Look") { model.preview = hit }
            add("Open Enclosing Folder") { model.navigate(hit.url.deletingLastPathComponent()) }
            if model.isSearch, let refine = parent.refineSearch {
                let refinements = NSMenu()
                refinements.autoenablesItems = false
                for refinement in SearchRefinement.options(for: hit) {
                    add(refinement.title, enabled: !model.busy, to: refinements) { refine(refinement) }
                }
                let item = NSMenuItem(title: "Refine Search", action: nil, keyEquivalent: "")
                item.submenu = refinements
                menu.addItem(item)
            }
            menu.addItem(.separator())
            add("Get Info") { model.info() }
            add("Rename…", enabled: !model.busy) { model.renameItems() }
            add("Compress", enabled: !model.busy && model.canWriteHere) { model.compress() }
            add("Extract ZIP", enabled: !model.busy && hit.url.pathExtension.lowercased() == "zip")
            { model.extract() }
            add("Duplicate", enabled: !model.busy) { model.duplicate() }
            add("Cut", enabled: !model.busy) { model.cut() }
            add("Copy") { model.copy() }
            add("Copy Path") { model.copyPath() }
            let tags = NSMenu(); tags.autoenablesItems = false
            for name in ["Red", "Orange", "Yellow", "Green", "Blue", "Purple", "Gray"] {
                let item = NSMenuItem(
                    title: name, action: #selector(runMenuAction(_:)), keyEquivalent: "")
                item.target = self; item.tag = actions.count; item.isEnabled = !model.busy;
                item.state =
                    model.selectedItems.allSatisfy {
                        FileTagCache.shared.cached($0.url)?.contains(where: { $0.name == name })
                            == true
                    } ? .on : .off;
                actions[item.tag] = { model.tag(name) }; tags.addItem(item)
            }
            let tagItem = NSMenuItem(title: "Tags", action: nil, keyEquivalent: "");
            tagItem.submenu = tags; menu.addItem(tagItem)
            menu.addItem(.separator()); add("Move to Trash", enabled: !model.busy) { model.trash() }
            return menu
        }
        @objc private func runMenuAction(_ sender: NSMenuItem) { actions[sender.tag]?() }
    }
}

@MainActor final class BrowserTable: NSTableView {
    let marquee = MarqueeSelectionView()
    var menuProvider: ((Int) -> NSMenu?)?
    var dragExit: (() -> Void)?
    override func draggingExited(_ sender: NSDraggingInfo?) {
        dragExit?(); super.draggingExited(sender)
    }
    override func draggingEnded(_ sender: NSDraggingInfo) {
        dragExit?(); super.draggingEnded(sender)
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        return menuProvider?(row(at: point))
    }
}
private final class TintedFileRow: NSTableRowView {
    var tint: NSColor? { didSet { needsDisplay = true } }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        if let tint, !isSelected {
            tint.setFill()
            NSBezierPath(rect: dirtyRect).fill()
        }
    }
}

@MainActor final class FileCell: NSTableCellView {
    var path = ""
    var iconTask: Task<Void, Never>?
    private(set) var tagView: FileTagView?
    private var iconDimensions: [NSLayoutConstraint] = []
    init(identifier: NSUserInterfaceItemIdentifier, withIcon: Bool) {
        super.init(frame: .zero); self.identifier = identifier
        let text = RenameTextField(labelWithString: ""); text.font = .systemFont(ofSize: 12);
        text.lineBreakMode = .byTruncatingTail;
        text.translatesAutoresizingMaskIntoConstraints = false
        textField = text; addSubview(text)
        var leading: NSLayoutXAxisAnchor = leadingAnchor
        if withIcon {
            let icon = NSImageView(); icon.translatesAutoresizingMaskIntoConstraints = false;
            icon.imageScaling = .scaleProportionallyUpOrDown
            imageView = icon; addSubview(icon)
            iconDimensions = [icon.widthAnchor.constraint(equalToConstant: 16),
                              icon.heightAnchor.constraint(equalToConstant: 16)]
            NSLayoutConstraint.activate(iconDimensions + [
                icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            ])
            leading = icon.trailingAnchor
        }
        var trailing = trailingAnchor
        if withIcon {
            let tags = FileTagView(); tags.translatesAutoresizingMaskIntoConstraints = false
            addSubview(tags); tagView = tags
            NSLayoutConstraint.activate([
                tags.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
                tags.centerYAnchor.constraint(equalTo: centerYAnchor),
                tags.heightAnchor.constraint(equalToConstant: 10),
            ])
            trailing = tags.leadingAnchor
        }
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leading, constant: 6),
            text.trailingAnchor.constraint(equalTo: trailing, constant: -8),
            text.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }
    func setIconSize(_ size: Double) {
        for constraint in iconDimensions where constraint.constant != size { constraint.constant = size }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    deinit { iconTask?.cancel() }
}
