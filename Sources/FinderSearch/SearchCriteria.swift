import Foundation

struct SearchFilters: Codable, Equatable {
    var group: SearchRuleGroup
    var includeContainerContents = false

    init(fileExtension: String = "", folderName: String = "", pathContains: String = "") {
        let legacy = [
            SearchRule(field: .fileExtension, comparison: .is, value: fileExtension),
            SearchRule(field: .enclosingFolder, comparison: .is, value: folderName),
            SearchRule(field: .path, comparison: .contains, value: pathContains),
        ]
        group = SearchRuleGroup(conditions: legacy.filter(\.isActive).map(SearchCondition.rule))
    }

    private enum CodingKeys: String, CodingKey {
        case group, includeContainerContents, fileExtension, folderName, pathContains
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        if let group = try values.decodeIfPresent(SearchRuleGroup.self, forKey: .group) {
            self.init()
            self.group = group
        } else {
            try self.init(
                fileExtension: values.decodeIfPresent(String.self, forKey: .fileExtension) ?? "",
                folderName: values.decodeIfPresent(String.self, forKey: .folderName) ?? "",
                pathContains: values.decodeIfPresent(String.self, forKey: .pathContains) ?? "")
        }
        includeContainerContents = try values.decodeIfPresent(Bool.self, forKey: .includeContainerContents) ?? false
    }

    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(group, forKey: .group)
        try values.encode(includeContainerContents, forKey: .includeContainerContents)
    }

    var isEmpty: Bool { group.isEmpty }

    /// fsearch ANDs positive globs before returning its final result limit.
    /// Escape user-entered literals before adding our own glob syntax.
    var globs: [String] {
        let required = group.requiredRules
        func first(_ field: SearchRuleField, _ comparison: SearchRuleOperator) -> String {
            required.first {
                $0.field == field && $0.comparison == comparison
                    && $0.text.unicodeScalars.allSatisfy(\.isASCII)
            }?.text ?? ""
        }
        let ext = String(first(.fileExtension, .is).drop(while: { $0 == "." }))
        let folder = first(.enclosingFolder, .is)
        let path = first(.path, .contains)
        var result: [String] = []
        if !folder.isEmpty || !ext.isEmpty {
            let prefix = folder.isEmpty ? "" : "/**/\(Self.literal(folder))/**/"
            let suffix = ext.isEmpty ? "" : ".\(Self.literal(ext))"
            result.append(prefix + "*" + suffix)
        }
        // The slash after the matched text keeps the last component out of Path rules.
        if !path.isEmpty && path != "/" {
            let literal = Self.literal(path)
            let prefix = path.hasPrefix("/") ? "{**\(literal),\(Self.literal(String(path.dropFirst())))}" : "**\(literal)"
            result.append("/\(prefix)*/**/*")
        }
        return result
    }

    static func literal(_ text: String) -> String {
        String(text.flatMap { "*?[]{}\\".contains($0) || $0 == "," ? ["\\", $0] : [$0] })
    }
}

struct SearchCriteria: Codable, Equatable {
    static let containerExclusions = [
        "!/**/*.{app,appex,bundle,framework,plugin,xpc,systemextension,kext,photoslibrary,photolibrary,xcodeproj,xcworkspace}/**/*",
        "!/**/Library/{Containers,Group Containers}/**/*",
    ]
    static let hiddenExclusions = ["!/**/.*", "!/**/.*/**/*"]
    static let visibilityExclusions = Set(containerExclusions + hiddenExclusions
        + SystemSearchDirectories.exclusions(in: ""))

    var query = ""
    var scope = ""
    var kind = ""
    var filters = SearchFilters()
    var showHidden = false

    func request(limit: Int, excludeSystemDirectories: Bool = true) -> [String: Any] {
        var fields: [String: Any] = ["q": query, "limit": limit]
        if !scope.isEmpty { fields["in"] = scope }
        switch kind {
        case "": break
        case "dir", "file": fields["kind"] = kind
        default: fields["type"] = kind
        }
        var globs = filters.globs
        if !filters.includeContainerContents { globs += Self.containerExclusions }
        if !showHidden { globs += Self.hiddenExclusions }
        if excludeSystemDirectories { globs += SystemSearchDirectories.exclusions(in: scope) }
        if !globs.isEmpty { fields["glob"] = globs }
        return fields
    }

    /// Fetch indexed candidates in relevance order and evaluate the full rule
    /// tree before applying the UI result limit. fsearch caps its paged search
    /// at 20,000 candidates, so disclose when it cannot exhaust a broad query.
    func search(using engine: any SearchService, limit: Int, excludeSystemDirectories: Bool = true) async throws -> Reply {
        let fields = request(limit: filters.isEmpty ? limit : 1_000, excludeSystemDirectories: excludeSystemDirectories)
        guard !filters.isEmpty else { return try await engine.request(fields) }
        if let error = filters.group.validationError { throw Engine.Failure.message(error) }
        let candidateLimit = 20_000
        let group = filters.group
        let now = Date()
        let calendar = Calendar.current
        let metadata = try await IndexedMetadataSearch.paths(
            for: group.metadataRules, scope: scope, now: now, calendar: calendar)
        var request = fields
        var offset = 0
        var hits: [Hit] = []
        var elapsed: UInt64 = 0
        repeat {
            try Task.checkCancellation()
            request["offset"] = offset
            let reply = try await engine.request(request)
            guard reply.ok else { return reply }
            elapsed += reply.took_us ?? 0
            let candidates = reply.hits ?? []
            let matches = try await BackgroundWork.run {
                guard let predicate = group.predicate(now: now, calendar: calendar, metadata: metadata)
                else { return candidates }
                return candidates.filter { candidate in
                    (showHidden || !candidate.name.hasPrefix(".")) && predicate(candidate)
                }
            }
            hits.append(contentsOf: matches.prefix(limit - hits.count))
            let atCap = offset + candidates.count >= candidateLimit
            guard hits.count < limit, let next = reply.next, next > offset, next < candidateLimit else {
                return Reply(
                    ok: true, error: atCap && hits.count < limit
                        ? "This search reached the index’s candidate limit. Narrow the location or add a filename."
                        : reply.error,
                    hits: hits, took_us: elapsed, entries: nil, full_disk_access: nil)
            }
            offset = next
        } while true
    }
}
