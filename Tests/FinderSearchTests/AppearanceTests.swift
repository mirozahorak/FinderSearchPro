import AppKit
import XCTest
@testable import FinderSearch

final class AppearanceTests: XCTestCase {
    @MainActor func testListAppliesChangedAppearanceWithoutLosingSelection() throws {
        let model = SearchModel()
        let hit = Hit(path: "/tmp/Preview.pdf", kind: "file", size: 12, mtime: 0, score: 0,
                      metadataPending: true)
        model.hits = [hit]
        model.selection = [hit.path]

        let list = FileList(model: model, focusFiles: {}, newTab: { _ in })
        let coordinator = list.makeCoordinator()
        let scroll = list.makeView(coordinator: coordinator)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        coordinator.update()
        XCTAssertEqual(table.rowHeight, 24)
        XCTAssertTrue(table.usesAlternatingRowBackgroundColors)

        coordinator.parent = FileList(
            model: model, focusFiles: {}, newTab: { _ in },
            appearance: RowAppearance(fontSize: 22, iconSize: 40, minimumHeight: 24,
                                      background: .tinted, emphasizeDetails: true))
        coordinator.update()

        XCTAssertEqual(table.rowHeight, 46)
        XCTAssertFalse(table.usesAlternatingRowBackgroundColors)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))
        let cell = try XCTUnwrap(coordinator.tableView(table, viewFor: table.tableColumns[0], row: 0)
                                 as? FileCell)
        XCTAssertEqual(cell.textField?.font?.pointSize, 22)
        XCTAssertTrue(cell.imageView?.constraints.contains {
            $0.firstAttribute == .height && $0.constant == 40
        } == true)
    }
}
