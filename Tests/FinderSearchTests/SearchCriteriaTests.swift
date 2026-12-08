import XCTest
@testable import FinderSearch

final class SearchCriteriaTests: XCTestCase {
    func testCombinedCriteriaPreserveScopeAndEscapeLiteralValues() {
        let filters = SearchFilters(fileExtension: ".docx", folderName: "Contracts [EU]",
                                    pathContains: "/Clients/2026")
        let criteria = SearchCriteria(query: "renewal", scope: "/Volumes/Projects",
                                      kind: "doc", filters: filters)
        let request = criteria.request(limit: 500)

        XCTAssertEqual(request["q"] as? String, "renewal")
        XCTAssertEqual(request["in"] as? String, "/Volumes/Projects")
        XCTAssertEqual(request["type"] as? String, "doc")
        XCTAssertEqual(request["glob"] as? [String],
                       ["/**/Contracts \\[EU\\]/**/*.docx", "/{**/Clients/2026,Clients/2026}*/**/*"]
                           + SearchCriteria.containerExclusions + SearchCriteria.hiddenExclusions
                           + SystemSearchDirectories.exclusions(in: criteria.scope))
        XCTAssertEqual(request["limit"] as? Int, 500)
    }

    @MainActor func testFilterOnlySearchAndSmartFolderRestore() async {
        let sent = expectation(description: "Smart folder requested its saved filters")
        let filters = SearchFilters(fileExtension: "docx", folderName: "Contracts", pathContains: "2026")
        let criteria = SearchCriteria(scope: "/Projects", filters: filters, showHidden: true)
        let folder = SmartFolder(id: UUID(), name: "2026 contracts", criteria: criteria,
                                 sort: .modified, ascending: false, grouping: .project)
        let engine = FilterRecordingEngine(sent: sent)
        let model = SearchModel(engine: engine)

        model.openSmartFolder(folder)
        XCTAssertTrue(model.isSearch)
        XCTAssertFalse(model.canWriteHere)
        XCTAssertEqual(model.smartFolderID, folder.id)
        XCTAssertEqual(model.searchCriteria, criteria)
        XCTAssertEqual(model.sort, .modified)
        XCTAssertFalse(model.ascending)
        XCTAssertEqual(model.resultGrouping, .project)
        await fulfillment(of: [sent], timeout: 2)
        let captured = await engine.filters
        let expected = criteria.request(limit: 1_000,
                                        excludeSystemDirectories: BrowserPreferences.excludeSystemDirectories())
        XCTAssertEqual(captured, expected["glob"] as? [String])

        model.filters = SearchFilters()
        XCTAssertFalse(model.isSearch)
        XCTAssertNil(model.smartFolderID)
    }

    @MainActor func testSmartFoldersPersistAndUpdateByID() throws {
        let suite = "FinderSearch.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SmartFolders(defaults: defaults)
        var saved = SmartFolder(id: UUID(), name: "Draft", criteria: SearchCriteria(query: "doc"))
        store.save(saved)
        saved.name = "Contracts"
        saved.criteria.filters = SearchFilters(folderName: "Contracts")
        saved.criteria.filters.includeContainerContents = true
        saved.sort = .size
        saved.ascending = false
        saved.grouping = .application
        store.save(saved)

        let restored = SmartFolders(defaults: defaults)
        XCTAssertEqual(restored.folders, [saved])
        restored.remove(saved.id)
        XCTAssertTrue(SmartFolders(defaults: defaults).folders.isEmpty)
    }

    @MainActor func testOldSessionDecodesWithoutFilterFields() throws {
        let data = Data("""
            {"path":"/tmp","route":"/tmp","query":"doc","scope":"","view":"list",
            "sort":"Relevance","ascending":true,"hidden":false,"selection":[],"scrollOffset":0}
            """.utf8)
        let saved = try JSONDecoder().decode(TabSession.self, from: data)
        let restored = saved.restore()
        XCTAssertEqual(restored.query, "doc")
        XCTAssertEqual(restored.resolvedSearchScope, "")
        XCTAssertEqual(restored.viewMode, .list)
        XCTAssertTrue(restored.filters.isEmpty)
    }

    func testDisplayExtensionsDoesNotChangeNamesOrPaths() {
        let file = Hit(path: "/tmp/example.docx", kind: "file", size: 0, mtime: 0, score: 0)
        let folder = Hit(path: "/tmp/contracts.2026", kind: "dir", size: 0, mtime: 0, score: 0)
        let dotfile = Hit(path: "/tmp/.gitignore", kind: "file", size: 0, mtime: 0, score: 0)
        XCTAssertEqual(file.displayName(showExtensions: false), "example")
        XCTAssertEqual(file.displayName(showExtensions: true), "example.docx")
        XCTAssertEqual(file.path, "/tmp/example.docx")
        XCTAssertEqual(folder.displayName(showExtensions: false), folder.name)
        XCTAssertEqual(dotfile.displayName(showExtensions: false), dotfile.name)
    }

    func testOpeningFolderAndDefaultSearchScopeAreIndependent() throws {
        let suite = "FinderSearch.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let chosenScope = "/Volumes/Projects"
        defaults.set(folder.path, forKey: BrowserPreferences.folderKey)
        defaults.set(chosenScope, forKey: BrowserPreferences.searchFolderKey)
        defaults.set(BrowserPreferences.Scope.chosenFolder.rawValue, forKey: BrowserPreferences.searchScopeKey)
        XCTAssertEqual(BrowserPreferences.startFolder(defaults).path, folder.path)
        XCTAssertEqual(BrowserPreferences.scope(for: folder, defaults: defaults), chosenScope)
        defaults.set(BrowserPreferences.Scope.currentFolder.rawValue, forKey: BrowserPreferences.searchScopeKey)
        XCTAssertEqual(BrowserPreferences.scope(for: folder, defaults: defaults), folder.path)
    }

    func testPackageContentsAndHiddenItemsHaveIndependentSearchOptions() throws {
        var criteria = SearchCriteria(query: "Info")
        XCTAssertEqual(criteria.request(limit: 16, excludeSystemDirectories: false)["glob"] as? [String],
                       SearchCriteria.containerExclusions + SearchCriteria.hiddenExclusions)

        criteria.filters.includeContainerContents = true
        XCTAssertEqual(criteria.request(limit: 16, excludeSystemDirectories: false)["glob"] as? [String],
                       SearchCriteria.hiddenExclusions)

        criteria.showHidden = true
        XCTAssertNil(criteria.request(limit: 16, excludeSystemDirectories: false)["glob"])
        XCTAssertEqual(criteria.request(limit: 16)["glob"] as? [String], SystemSearchDirectories.exclusions(in: ""))

        criteria.filters.includeContainerContents = false
        XCTAssertEqual(criteria.request(limit: 16, excludeSystemDirectories: false)["glob"] as? [String],
                       SearchCriteria.containerExclusions)
    }

    func testSystemExclusionsAreOnByDefaultAndUseAnExplicitFolderScope() throws {
        let suite = "FinderSearch.tests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertTrue(BrowserPreferences.excludeSystemDirectories(defaults))
        defaults.set(false, forKey: BrowserPreferences.excludeSystemDirectoriesKey)
        XCTAssertFalse(BrowserPreferences.excludeSystemDirectories(defaults))

        let global = SystemSearchDirectories.exclusions(in: "")
        XCTAssertTrue(global.contains { $0.hasPrefix("!/Users/*/Library/") })
        XCTAssertTrue(global.contains { $0.contains("{Library,System/Library,") })
        XCTAssertFalse(SystemSearchDirectories.exclusions(in: "/Library/Logs").contains {
            $0.contains("{Library,System/Library,")
        })
        XCTAssertTrue(SystemSearchDirectories.exclusions(in: "/LibraryBackup").contains {
            $0.contains("{Library,System/Library,")
        })
        XCTAssertFalse(SystemSearchDirectories.exclusions(in: "/Users/example/Library/Caches").contains {
            $0.hasPrefix("!/Users/*/Library/")
        })
        XCTAssertEqual(SystemSearchDirectories.exclusions(in: "/var/folders"),
                       SystemSearchDirectories.exclusions(in: "/private/var/folders"))
        XCTAssertFalse(SystemSearchDirectories.exclusions(in: "/var/folders").contains {
            $0.contains("/private/var") || $0.contains(",private/var")
        })
    }

    func testNestedAllAnyAndNoneGroupsMatchIndexedResults() throws {
        let extensions = SearchRuleGroup(mode: .any, conditions: [
            .rule(SearchRule(field: .fileExtension, comparison: .is, value: "docx")),
            .rule(SearchRule(field: .fileExtension, comparison: .is, value: "pdf")),
        ])
        let exclusions = SearchRuleGroup(mode: .none, conditions: [
            .rule(SearchRule(field: .enclosingFolder, comparison: .is, value: "Archive")),
            .rule(SearchRule(field: .size, comparison: .lessThan, value: "10 KB")),
        ])
        let group = SearchRuleGroup(conditions: [
            .rule(SearchRule(field: .name, comparison: .beginsWith, value: "invoice")),
            .group(extensions), .group(exclusions),
        ])
        let match = try XCTUnwrap(group.predicate(now: Date(), calendar: .current))
        func file(_ path: String, size: UInt64 = 20_000) -> Hit {
            Hit(path: path, kind: "file", size: size, mtime: 0, score: 0)
        }
        XCTAssertTrue(match(file("/Clients/invoice.DOCX")))
        XCTAssertTrue(match(file("/Clients/invoice.pdf")))
        XCTAssertFalse(match(file("/Clients/Archive/invoice.pdf")))
        XCTAssertFalse(match(file("/Clients/invoice.pdf", size: 9_999)))
        XCTAssertFalse(match(file("/Clients/invoice.csv")))
        XCTAssertFalse(match(file("/Clients/paid-invoice.pdf")))
    }

    func testLegacySmartFolderDecodesItsFiltersAndDefaultsToRelevance() throws {
        let data = Data("""
            {"id":"D498D04C-2749-45E3-A338-FA010CEBEE05","name":"Documents",
            "criteria":{"query":"","scope":"","kind":"","showHidden":false,
            "filters":{"fileExtension":"docx","folderName":"Contracts","pathContains":"2026"}}}
            """.utf8)
        let folder = try JSONDecoder().decode(SmartFolder.self, from: data)
        XCTAssertNil(folder.sort)
        XCTAssertNil(folder.ascending)
        XCTAssertNil(folder.grouping)
        XCTAssertEqual(folder.criteria.filters.group.conditions.count, 3)
        XCTAssertEqual(folder.criteria.filters.globs, ["/**/Contracts/**/*.docx", "/**2026*/**/*"])
    }

    func testPathRulesMatchTheFullParentPathAndNeverTheResultName() throws {
        let file = Hit(path: "/Clients/2026/report.pdf", kind: "file", size: 0, mtime: 0, score: 0)
        let folder = Hit(path: "/Clients/2026/Archive", kind: "dir", size: 0, mtime: 0, score: 0)
        let rootFile = Hit(path: "/report.pdf", kind: "file", size: 0, mtime: 0, score: 0)
        func pathRule(_ comparison: SearchRuleOperator, _ value: String) throws -> (Hit) -> Bool {
            try XCTUnwrap(SearchRule(field: .path, comparison: comparison, value: value)
                .predicate(now: Date(), calendar: .current))
        }

        XCTAssertFalse(try pathRule(.contains, "report")(file))
        XCTAssertTrue(try pathRule(.doesNotContain, "report")(file))
        XCTAssertTrue(try pathRule(.endsWith, "/2026")(file))
        XCTAssertTrue(try pathRule(.is, "/Clients/2026")(file))
        XCTAssertFalse(try pathRule(.contains, "Archive")(folder))
        XCTAssertTrue(try pathRule(.is, "/")(rootFile))
        XCTAssertTrue(SearchFilters(pathContains: "/").globs.isEmpty)
    }

    func testResultRefinementsPreserveExistingGroupsAndDistinguishSiblingFolders() throws {
        func file(_ path: String) -> Hit {
            Hit(path: path, kind: "file", size: 0, mtime: 0, score: 0)
        }
        let options = SearchRefinement.options(for: file("/Work/Archive/old.pdf"))
        var filters = SearchFilters()
        filters.group = SearchRuleGroup(mode: .any, conditions: [
            .rule(SearchRule(field: .name, comparison: .beginsWith, value: "draft")),
            .rule(SearchRule(field: .name, comparison: .beginsWith, value: "final")),
        ])

        try XCTUnwrap(options.first).apply(to: &filters)
        try XCTUnwrap(options.last).apply(to: &filters)
        let matches = try XCTUnwrap(filters.group.predicate(now: Date(), calendar: .current))
        XCTAssertTrue(matches(file("/Work/draft.pdf")))
        XCTAssertTrue(matches(file("/Work/Archive Notes/final.pdf")))
        XCTAssertFalse(matches(file("/Work/Archive/final.pdf")))
        XCTAssertFalse(matches(file("/Work/Archive/2026/draft.pdf")))
        XCTAssertFalse(matches(file("/Work/draft.docx")))
        XCTAssertFalse(matches(file("/Work/random.pdf")))
    }

    func testRuleSearchContinuesPastPagesWithNoMatches() async throws {
        let engine = PagedFilterEngine()
        var filters = SearchFilters()
        filters.group.conditions = [.rule(SearchRule(field: .name, comparison: .endsWith, value: ".docx"))]
        let reply = try await SearchCriteria(filters: filters).search(using: engine, limit: 1)
        let offsets = await engine.offsets
        XCTAssertEqual(offsets, [0, 1_000])
        XCTAssertEqual(reply.hits?.map(\.name), ["contract.docx"])
    }

    func testSpotlightRulesBuildPredicatesAndMatchIndexedPaths() throws {
        let rule = SearchRule(field: .metadata, comparison: .greaterThan, value: "500",
                              metadataKey: "kMDItemPixelWidth")
        let predicate = try XCTUnwrap(rule.metadataPredicate(now: Date(), calendar: .current))
        XCTAssertTrue(predicate.evaluate(with: ["kMDItemPixelWidth": 501]))
        XCTAssertFalse(predicate.evaluate(with: ["kMDItemPixelWidth": 500]))

        let path = "/var/tmp/photo.png"
        let group = SearchRuleGroup(conditions: [.rule(rule)])
        let match = try XCTUnwrap(group.predicate(
            now: Date(), calendar: .current, metadata: [rule.id: [path]]))
        XCTAssertTrue(match(Hit(path: "/private" + path, kind: "file", size: 0, mtime: 0, score: 0)))
        XCTAssertFalse(match(Hit(path: "/var/tmp/other.png", kind: "file", size: 0, mtime: 0, score: 0)))
    }

    func testSpotlightPresetsChooseTypedOperatorsAndPersistTheirSelection() throws {
        let width = try XCTUnwrap(SpotlightAttributePreset.all.first { $0.key == "kMDItemPixelWidth" })
        var rule = SearchRule(field: .metadata, value: "draft")
        rule.selectSpotlightPreset(width)
        XCTAssertEqual(rule.comparison, .greaterThan)
        XCTAssertFalse(rule.operators.contains(.contains))
        XCTAssertTrue(rule.value.isEmpty)

        rule.comparison = .is
        rule.value = "1920"
        let data = try JSONEncoder().encode(rule)
        let restored = try JSONDecoder().decode(SearchRule.self, from: data)
        XCTAssertEqual(restored.spotlightPreset?.title, "Pixel Width")
        let predicate = try XCTUnwrap(restored.metadataPredicate(now: Date(), calendar: .current))
        XCTAssertTrue(predicate.evaluate(with: ["kMDItemPixelWidth": 1920]))
        XCTAssertFalse(predicate.evaluate(with: ["kMDItemPixelWidth": 1921]))
    }

    func testCustomSpotlightKeysRemainEditableAndCanUseImporterAttributes() throws {
        var rule = SearchRule(field: .metadata)
        rule.selectSpotlightPreset(.authors)
        rule.selectSpotlightPreset(nil)
        XCTAssertNil(rule.spotlightPreset)
        XCTAssertEqual(rule.spotlightKey, "kMDItemAuthors")
        XCTAssertTrue(rule.operators.contains(.withinDays))

        rule.metadataKey = "com_example_document_ProjectName"
        rule.value = "Contracts"
        XCTAssertNil(rule.validationError)
        let predicate = try XCTUnwrap(rule.metadataPredicate(now: Date(), calendar: .current))
        XCTAssertTrue(predicate.evaluate(with: ["com_example_document_ProjectName": "2026 Contracts"]))
        rule.metadataKey = "com_example_document.Bad Key"
        XCTAssertNotNil(rule.validationError)
    }

    @MainActor func testIndexedResultsAndHomeTilesDoNotReadDocumentsForDisplay() {
        let home = NSHomeDirectory()
        let documents = Hit(path: home + "/Documents", kind: "dir", size: 0, mtime: 0, score: 0)
        let model = SearchModel()
        XCTAssertFalse(model.allowsAutomaticFileReads(for: documents))
        let file = Hit(path: home + "/ordinary.txt", kind: "file", size: 0, mtime: 0, score: 0)
        XCTAssertTrue(model.allowsAutomaticFileReads(for: file))
        model.filters = SearchFilters(fileExtension: "txt")
        XCTAssertFalse(model.allowsAutomaticFileReads(for: file))
        model.clearSearchFilters()
    }
}

private actor PagedFilterEngine: SearchService {
    var offsets: [Int] = []

    func request(_ fields: [String: Any]) async throws -> Reply {
        let offset = fields["offset"] as? Int ?? 0
        offsets.append(offset)
        let path = offset == 0 ? "/project/readme.txt" : "/project/contract.docx"
        let hit = Hit(path: path, kind: "file", size: 0, mtime: 0, score: 0)
        return Reply(ok: true, error: nil, hits: [hit], took_us: 1, entries: nil,
                     full_disk_access: nil, next: offset == 0 ? 1_000 : nil)
    }
}

private actor FilterRecordingEngine: SearchService {
    let sent: XCTestExpectation
    var filters: [String]?

    init(sent: XCTestExpectation) { self.sent = sent }

    func request(_ fields: [String: Any]) async throws -> Reply {
        filters = fields["glob"] as? [String]
        sent.fulfill()
        return Reply(ok: true, error: nil, hits: [], took_us: nil, entries: nil, full_disk_access: nil)
    }
}
