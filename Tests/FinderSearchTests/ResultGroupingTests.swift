import AppKit
import XCTest
@testable import FinderSearch

final class ResultGroupingTests: XCTestCase {
    func testProjectsUseTheMostSpecificConfiguredLocationAndKeepSortOrder() {
        let newest = file("/Work/Client/Workspaces/Red/new.swift")
        let older = file("/Work/Client/Workspaces/Red/old.swift")
        let another = file("/Users/sample/Projects/Red/readme.md")
        let unrelated = file("/Workshop/Files/readme.md")

        let groups = ResultGrouping.sections(for: [newest, another, older, unrelated], by: .project,
                                             projectRoots: ["/Work", "/Work/Client/Workspaces"])
        XCTAssertEqual(groups.sections.count, 3)
        XCTAssertEqual(groups.sections.first { $0.id == "/Work/Client/Workspaces/Red" }?.hits, [newest, older])
        XCTAssertEqual(groups.sections.first { $0.id == "/Users/sample/Projects/Red" }?.hits, [another])
        XCTAssertEqual(groups.sections.last?.hits, [unrelated])
    }

    func testDefaultApplicationGroupsDifferentExtensionsAndLooksUpEachTypeOnce() {
        let files = [file("/tmp/one.txt"), file("/tmp/two.txt"), file("/tmp/data.rtf"),
                     file("/tmp/README")]
        var types: Set<String> = []
        let groups = ResultGrouping.sections(for: files, by: .application, projectRoots: []) { type in
            XCTAssertTrue(types.insert(type.identifier).inserted)
            return URL(fileURLWithPath: "/Applications/Text Editor.app")
        }

        XCTAssertEqual(groups.sections.map(\.title), ["Text Editor", "No Default Application"])
        XCTAssertEqual(groups.sections.first?.hits, Array(files.prefix(3)))
    }

    func testGridNavigationKeepsTheColumnAcrossGroupBoundaries() {
        let files = (0..<5).map { file("/tmp/\($0).md") } + (0..<4).map { file("/tmp/\($0).txt") }
        let groups = ResultGrouping.sections(for: files, by: .fileExtension, projectRoots: [])
        XCTAssertEqual(groups.verticalGridOffset(from: 2, by: 1, columns: 3), 2)
        XCTAssertEqual(groups.verticalGridOffset(from: 4, by: 1, columns: 3), 2)
        XCTAssertEqual(groups.verticalGridOffset(from: 7, by: -1, columns: 3), -3)
    }

    @MainActor func testListGroupHeadersDoNotReplaceFileSelection() async throws {
        let files = [file("/tmp/summary.txt"), file("/tmp/annual.pdf"), file("/tmp/details.txt")]
        let model = SearchModel(engine: GroupingEngine(files: files))
        model.resultGrouping = .fileExtension
        model.query = "report"
        for _ in 0..<90 where model.groupedResults == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(model.sortedHits.map(\.name), ["annual.pdf", "summary.txt", "details.txt"])
        model.selection = [files[0].path]

        let list = FileList(model: model, focusFiles: {}, newTab: { _ in })
        let coordinator = list.makeCoordinator()
        let scroll = list.makeView(coordinator: coordinator)
        let table = try XCTUnwrap(scroll.documentView as? NSTableView)
        coordinator.update()

        XCTAssertEqual(table.numberOfRows, 5)
        XCTAssertTrue(coordinator.tableView(table, isGroupRow: 0))
        XCTAssertTrue(coordinator.tableView(table, isGroupRow: 2))
        XCTAssertFalse(coordinator.tableView(table, shouldSelectRow: 2))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 3))
        XCTAssertEqual(model.selectedItems.map(\.name), ["summary.txt"])

        model.resultGrouping = .none
        coordinator.update()
        XCTAssertEqual(table.numberOfRows, 3)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))
        XCTAssertEqual(model.selectedItems.map(\.name), ["summary.txt"])
    }

    private func file(_ path: String) -> Hit {
        Hit(path: path, kind: "file", size: 12, mtime: 0, score: 0, metadataPending: true)
    }
}

private struct GroupingEngine: SearchService {
    let files: [Hit]

    func request(_ fields: [String: Any]) async throws -> Reply {
        Reply(ok: true, error: nil, hits: files, took_us: nil, entries: nil, full_disk_access: nil)
    }
}
