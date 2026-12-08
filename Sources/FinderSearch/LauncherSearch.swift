import AppKit
import Combine

struct LauncherResult: Identifiable, Sendable {
    let hit: Hit
    let title: String
    var isCatalogApplication = false

    var id: String { hit.path }

    static func merge(applications: [Self], files: [Hit], limit: Int) -> [Self] {
        var seen = Set<String>()
        let matches = applications + files.map { Self(hit: $0, title: $0.name) }
        return Array(matches.filter { result in
            seen.insert(Hit.indexPath(result.id)).inserted
        }.prefix(limit))
    }
}

/// App names are available even while fsearch builds its filename index.
actor LauncherApplications {
    private let roots: [URL]
    private let clock = ContinuousClock()
    private var refreshedAt: ContinuousClock.Instant?
    private var applications: [LauncherResult] = []

    init(roots: [URL] = [
        URL(fileURLWithPath: "/System/Applications"),
        URL(fileURLWithPath: "/Applications"),
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
    ]) {
        self.roots = roots
    }

    func matching(_ query: String, limit: Int) -> [LauncherResult] {
        // Let fsearch handle its own filter and pattern syntax.
        guard !query.isEmpty, !query.contains(where: { ":^$!*?/'\"".contains($0) }) else {
            return []
        }
        if refreshedAt.map({ clock.now - $0 >= .seconds(30) }) ?? true {
            applications = roots.flatMap(Self.applications(in:))
            refreshedAt = clock.now
        }
        let needle = Self.fold(query)
        return applications.compactMap { app -> (app: LauncherResult, rank: Int)? in
            let names = [app.title, app.hit.url.deletingPathExtension().lastPathComponent]
                .map(Self.fold)
            let rank = names.map { name in
                if name == needle { return 3 }
                if name.hasPrefix(needle) { return 2 }
                if name.contains(needle) { return 1 }
                return 0
            }.max() ?? 0
            return rank > 0 ? (app, rank) : nil
        }.sorted { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
            let order = lhs.app.title.localizedStandardCompare(rhs.app.title)
            if order != .orderedSame { return order == .orderedAscending }
            return lhs.app.id < rhs.app.id
        }.prefix(limit).map(\.app)
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }

    private static func applications(in root: URL) -> [LauncherResult] {
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.localizedNameKey, .contentModificationDateKey]
        guard let urls = manager.enumerator(
            at: root, includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles, .skipsPackageDescendants])
        else { return [] }

        var matches: [LauncherResult] = []
        for case let url as URL in urls where url.pathExtension.lowercased() == "app" {
            urls.skipDescendants()
            var isDirectory = ObjCBool(false)
            guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else { continue }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let name = values?.localizedName ?? url.lastPathComponent
            let title = name.lowercased().hasSuffix(".app") ? String(name.dropLast(4)) : name
            let mtime = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            let hit = Hit(path: url.path, kind: "dir", size: 0, mtime: UInt64(max(0, mtime)), score: 0)
            matches.append(LauncherResult(hit: hit, title: title, isCatalogApplication: true))
        }
        return matches
    }
}

/// The handed-off window requests the browser's regular result limit and also
/// includes apps from the launcher catalog during a whole-Mac search.
struct LauncherBrowserSearch: SearchService {
    let engine: any SearchService
    let applications: LauncherApplications

    func request(_ fields: [String: Any]) async throws -> Reply {
        guard fields["op"] == nil, fields["in"] == nil, fields["kind"] == nil,
            fields["offset"] == nil,
            (fields["glob"] as? [String] ?? []).allSatisfy(SearchCriteria.visibilityExclusions.contains),
            fields["type"] == nil, let query = fields["q"] as? String,
            let limit = fields["limit"] as? Int
        else { return try await engine.request(fields) }

        async let appMatches = applications.matching(
            query.trimmingCharacters(in: .whitespacesAndNewlines), limit: limit)
        let reply: Reply
        do {
            reply = try await engine.request(fields)
        } catch {
            try Task.checkCancellation()
            let apps = await appMatches
            guard !apps.isEmpty else { throw error }
            return Reply(ok: true, error: error.localizedDescription, hits: apps.map(\.hit),
                         took_us: nil, entries: nil, full_disk_access: nil)
        }

        let apps = await appMatches
        try Task.checkCancellation()
        guard !apps.isEmpty else { return reply }
        let matches = LauncherResult.merge(
            applications: apps, files: reply.hits ?? [], limit: limit)
        return Reply(ok: true, error: reply.error, hits: matches.map(\.hit), took_us: reply.took_us,
                     entries: nil, full_disk_access: nil)
    }
}

@MainActor final class LauncherModel: ObservableObject {
    @Published private(set) var query = ""
    @Published private(set) var results: [LauncherResult] = []
    @Published private(set) var selectedID: String?
    @Published private(set) var status: String?
    private let engine: any SearchService
    private let applications: LauncherApplications
    private let defaults: UserDefaults
    private var searchTask: Task<Void, Never>?

    init(engine: any SearchService, applications: LauncherApplications, defaults: UserDefaults = .standard) {
        self.engine = engine
        self.applications = applications
        self.defaults = defaults
    }

    var selected: LauncherResult? { results.first { $0.id == selectedID } }

    func search(_ text: String) {
        let query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard self.query != query else { return }
        searchTask?.cancel()
        self.query = query
        results = []
        selectedID = nil
        status = query.isEmpty ? nil : "Searching files…"
        guard !query.isEmpty else { return }

        let engine = self.engine
        let applications = self.applications
        let excludeSystemDirectories = BrowserPreferences.excludeSystemDirectories(defaults)
        searchTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(50))
                let fields = SearchCriteria(query: query)
                    .request(limit: 16, excludeSystemDirectories: excludeSystemDirectories)
                async let firstReply = engine.request(fields)
                let apps = await applications.matching(query, limit: 4)
                try Task.checkCancellation()
                self?.publish(apps)

                var reply = try await firstReply
                while reply.error?.hasPrefix("indexing:") == true {
                    try Task.checkCancellation()
                    self?.status = "Indexing files…"
                    try await Task.sleep(for: .seconds(1))
                    reply = try await engine.request(fields)
                }
                try Task.checkCancellation()
                guard reply.ok else {
                    self?.status = reply.error ?? "File search unavailable"
                    return
                }
                let files = (reply.hits ?? []).filter { !$0.name.hasPrefix(".") }
                let matches = try await BackgroundWork.run {
                    LauncherResult.merge(applications: apps, files: files, limit: 12)
                }
                try Task.checkCancellation()
                self?.publish(matches)
                self?.status = matches.isEmpty ? "No results" : nil
            } catch {
                guard !Task.isCancelled else { return }
                self?.status = error.localizedDescription
            }
        }
    }

    private func publish(_ matches: [LauncherResult]) {
        results = matches
        if !matches.contains(where: { $0.id == selectedID }) { selectedID = matches.first?.id }
    }

    func moveSelection(by offset: Int) {
        guard let selectedID, let index = results.firstIndex(where: { $0.id == selectedID })
        else { return }
        self.selectedID = results[min(max(0, index + offset), results.count - 1)].id
    }

    func reportOpenFailure(_ result: LauncherResult) {
        status = "Could not open “\(result.title)”."
    }
}
