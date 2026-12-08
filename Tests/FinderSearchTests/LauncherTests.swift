import AppKit
import Carbon
import Combine
import XCTest
@testable import FinderSearch

final class LauncherTests: XCTestCase {
    func testPanelPlacementReservesRoomBelowTheSameSearchField() {
        let screen = CGRect(x: -520, y: 80, width: 520, height: 480)
        let initial = LauncherView.panelFrame(on: screen)
        let expanded = LauncherView.panelFrame(on: screen, height: LauncherView.maximumHeight)

        XCTAssertEqual(initial.midX, screen.midX)
        XCTAssertEqual(initial.maxY, expanded.maxY)
        XCTAssertTrue(screen.insetBy(dx: 12, dy: 12).contains(expanded))
    }

    @MainActor func testPanelFocusesSearchAndHandsOffTheTypedQuery() throws {
        let application = NSApplication.shared
        let launcher = LauncherController()
        var handedOffQuery: String?
        launcher.openInBrowser = { handedOffQuery = $0 }

        launcher.toggle()
        let panel = try XCTUnwrap(application.windows.first {
            $0.title == "FinderSearch Launcher" && $0.isVisible
        })
        defer { if panel.isVisible { launcher.toggle() } }
        let editor = try XCTUnwrap(panel.firstResponder as? NSTextView)
        let field = try XCTUnwrap(editor.delegate as? NSTextField)
        field.stringValue = "preview"
        launcher.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))

        let showAll = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: panel.windowNumber, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: UInt16(kVK_Return)))
        panel.sendEvent(showAll)

        XCTAssertEqual(handedOffQuery, "preview")
        XCTAssertFalse(panel.isVisible)
    }

    func testAppCatalogRanksExactNamesAndSkipsBundleContents() async throws {
        let root = try makeAppFolder([
            "My Preview.app", "Utilities/Préview.app", "Preview Tools.app",
            "Preview Tools.app/Contents/Nested Preview.app",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LauncherApplications(roots: [root])

        let matches = await catalog.matching("preview", limit: 10)
        XCTAssertEqual(matches.map(\.hit.name), ["Préview.app", "Preview Tools.app", "My Preview.app"])
        let filtered = await catalog.matching("preview ext:pdf", limit: 10)
        XCTAssertTrue(filtered.isEmpty)
    }

    func testBrowserHandoffKeepsAppsAndRequestsFullFilenameResults() async throws {
        let root = try makeAppFolder(["Preview.app"])
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LauncherApplications(roots: [root])
        let appPath = root.appendingPathComponent("Preview.app").path
        let files = (1...35).map { makeHit("/files/preview-\($0).pdf") }
        let engine = LauncherFixtureEngine(hits: [makeHit(appPath)] + files)
        let handoff = LauncherBrowserSearch(engine: engine, applications: catalog)

        let reply = try await handoff.request(SearchCriteria(query: "preview").request(limit: 500))
        let requestedLimit = await engine.requestedLimit
        XCTAssertEqual(requestedLimit, 500)
        let paths = reply.hits?.map(\.path)
        XCTAssertEqual(paths?.first.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path },
                       URL(fileURLWithPath: appPath).resolvingSymlinksInPath().path)
        XCTAssertEqual(paths.map { Array($0.dropFirst()) }, files.map(\.path))
    }

    func testBrowserHandoffKeepsAppsWhenFilenameIndexIsBuilding() async throws {
        let root = try makeAppFolder(["Preview.app"])
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = LauncherApplications(roots: [root])
        let engine = LauncherFixtureEngine(hits: [], error: "indexing: building")
        let handoff = LauncherBrowserSearch(engine: engine, applications: catalog)

        let reply = try await handoff.request(SearchCriteria(query: "preview").request(limit: 500))
        XCTAssertTrue(reply.ok)
        XCTAssertEqual(reply.hits?.map(\.name), ["Preview.app"])
        XCTAssertEqual(reply.error, "indexing: building")
    }

    @MainActor func testLauncherReadsTheSystemDirectoryPreference() async throws {
        let suite = "FinderSearch.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(false, forKey: BrowserPreferences.excludeSystemDirectoriesKey)
        let engine = LauncherFixtureEngine(hits: [makeHit("/files/preview.pdf")])
        let model = LauncherModel(engine: engine, applications: LauncherApplications(roots: []), defaults: defaults)
        let ready = expectation(description: "Launcher published the filename result")
        let observer = model.$results.filter { !$0.isEmpty }.prefix(1).sink { _ in ready.fulfill() }
        defer { observer.cancel() }

        model.search("preview")
        await fulfillment(of: [ready], timeout: 2)
        let globs = await engine.requestedGlobs
        XCTAssertEqual(globs, SearchCriteria.containerExclusions + SearchCriteria.hiddenExclusions)
    }

    @MainActor func testLateFilenameReplyCannotRestoreAnOldSelection() async {
        let first = expectation(description: "Old query started")
        let current = expectation(description: "Current result published")
        let engine = LauncherFixtureEngine(hits: [makeHit("/files/new.pdf")], first: first)
        let model = LauncherModel(engine: engine, applications: LauncherApplications(roots: []))
        let observer = model.$results.sink { results in
            if results.first?.hit.name == "new.pdf" { current.fulfill() }
        }
        defer { observer.cancel() }

        model.search("old")
        await fulfillment(of: [first], timeout: 2)
        model.search("new")
        XCTAssertNil(model.selected)
        await fulfillment(of: [current], timeout: 2)
        await engine.finishFirst(with: makeHit("/files/old.pdf"))
        await Task.yield()
        XCTAssertEqual(model.selected?.hit.name, "new.pdf")

        model.search("")
        XCTAssertNil(model.selected)
        XCTAssertTrue(model.results.isEmpty)
    }

    private func makeAppFolder(_ names: [String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        for name in names {
            try FileManager.default.createDirectory(
                at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        return root
    }

    private func makeHit(_ path: String) -> Hit {
        Hit(path: path, kind: "file", size: 0, mtime: 0, score: 0)
    }
}

private actor LauncherFixtureEngine: SearchService {
    let hits: [Hit]
    let error: String?
    let first: XCTestExpectation?
    var requestedLimit: Int?
    var requestedGlobs: [String]?
    private var firstReply: CheckedContinuation<Reply, Never>?

    init(hits: [Hit], error: String? = nil, first: XCTestExpectation? = nil) {
        self.hits = hits
        self.error = error
        self.first = first
    }

    func request(_ fields: [String: Any]) async throws -> Reply {
        requestedLimit = fields["limit"] as? Int
        requestedGlobs = fields["glob"] as? [String]
        if let first, fields["q"] as? String == "old" {
            return await withCheckedContinuation { continuation in
                firstReply = continuation
                first.fulfill()
            }
        }
        return Reply(ok: error == nil, error: error, hits: hits, took_us: nil,
                     entries: nil, full_disk_access: nil)
    }

    func finishFirst(with hit: Hit) {
        firstReply?.resume(returning: Reply(ok: true, error: nil, hits: [hit], took_us: nil,
                                           entries: nil, full_disk_access: nil))
        firstReply = nil
    }
}
