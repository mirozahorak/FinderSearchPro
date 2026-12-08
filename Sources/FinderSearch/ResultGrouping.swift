import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum ResultGrouping: String, CaseIterable, Codable {
    case none = "None"
    case kind = "Kind"
    case application = "Default Application"
    case project = "Project"
    case folder = "Enclosing Folder"
    case fileExtension = "Extension"

    static func sections(
        for ordered: [Hit], by grouping: Self, projectRoots: [String],
        appForType: (UTType) -> URL? = { NSWorkspace.shared.urlForApplication(toOpen: $0) }
    ) -> GroupedResults {
        struct Key: Hashable {
            let id: String
            let title: String
            var detail: String? = nil
            var last = false
        }

        let projectRoots = projectRoots.map { ($0 as NSString).pathComponents }
            .sorted { $0.count > $1.count }
        let conventionalRoots: Set<String> = ["projects", "developer", "development", "dev", "code", "workspace",
                                              "workspaces", "repos", "repositories"]
        let kinds: [SearchResultKind] = [.application, .folder, .link, .archive, .document, .image, .movie, .audio]
        var applications: [String: Key] = [:]
        var types: [String: Key] = [:]
        var groups: [Key: [Hit]] = [:]

        for hit in ordered {
            let ext = hit.url.pathExtension.lowercased()
            let key: Key
            switch grouping {
            case .none:
                return GroupedResults(sections: [], ordered: ordered)
            case .kind:
                // Cache by both kind and extension, since a folder can have the same suffix as a file.
                let type = hit.kind + ":" + ext
                if let resolved = types[type] {
                    key = resolved
                } else {
                    let title = kinds.first { $0.matches(hit) }?.rawValue ?? "Other Files"
                    key = Key(id: title, title: title, last: title == "Other Files")
                    types[type] = key
                }
            case .application:
                if SearchResultKind.application.matches(hit) {
                    key = Key(id: "applications", title: "Applications")
                } else if hit.isFolder {
                    key = Key(id: "finder", title: "Finder")
                } else if let resolved = applications[ext] {
                    key = resolved
                } else {
                    if let type = UTType(filenameExtension: ext), let app = appForType(type) {
                        key = Key(id: app.path, title: app.deletingPathExtension().lastPathComponent)
                    } else {
                        key = Key(id: "unknown", title: "No Default Application", last: true)
                    }
                    applications[ext] = key
                }
            case .project:
                let path = (hit.path as NSString).pathComponents
                let eligibleDepth = hit.isFolder ? path.count : path.count - 1
                let explicit = projectRoots.first { path.starts(with: $0) }
                let conventional = path.firstIndex { conventionalRoots.contains($0.lowercased()) }.map { $0 + 1 }
                if let rootDepth = explicit?.count ?? conventional, rootDepth < eligibleDepth {
                    let projectPath = NSString.path(withComponents: Array(path.prefix(rootDepth + 1)))
                    key = Key(id: projectPath, title: path[rootDepth],
                              detail: (projectPath as NSString).abbreviatingWithTildeInPath)
                } else {
                    key = Key(id: "outside", title: "Other Locations", last: true)
                }
            case .folder:
                key = Key(id: hit.parentPath, title: hit.parent)
            case .fileExtension:
                if hit.isFolder {
                    key = Key(id: "folders", title: "Folders")
                } else if ext.isEmpty {
                    key = Key(id: "no-extension", title: "No Extension", last: true)
                } else {
                    key = Key(id: "extension:" + ext, title: "." + ext)
                }
            }
            groups[key, default: []].append(hit)
        }

        let sections = groups.keys.sorted {
            if $0.last != $1.last { return !$0.last }
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }.map { ResultGroup(id: $0.id, title: $0.title, detail: $0.detail, hits: groups[$0] ?? []) }
        return GroupedResults(sections: sections, ordered: sections.flatMap(\.hits))
    }
}

struct ResultGroup: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String?
    let hits: [Hit]
}

struct GroupedResults: Equatable, Sendable {
    let sections: [ResultGroup]
    let ordered: [Hit]

    func verticalGridOffset(from index: Int, by direction: Int, columns: Int) -> Int {
        var start = 0
        for (number, section) in sections.enumerated() {
            let end = start + section.hits.count
            defer { start = end }
            guard index < end else { continue }
            let local = index - start
            let target = local + direction * columns
            if section.hits.indices.contains(target) { return target - local }
            if direction > 0, local / columns < (section.hits.count - 1) / columns {
                return section.hits.count - 1 - local
            }
            let column = local % columns
            if direction < 0, number > 0 {
                let previousCount = sections[number - 1].hits.count
                let lastRowStart = (previousCount - 1) / columns * columns
                return start - previousCount + min(lastRowStart + column, previousCount - 1) - index
            }
            if direction > 0, number + 1 < sections.count {
                let nextCount = sections[number + 1].hits.count
                return end + min(column, nextCount - 1) - index
            }
            break
        }
        return direction * columns
    }
}

enum ResultGroupingPreferences {
    static let defaultKey = "defaultResultGrouping"
    static let projectsKey = "projectRootFolders"

    static func defaultGroup(_ defaults: UserDefaults = .standard) -> ResultGrouping {
        ResultGrouping(rawValue: defaults.string(forKey: defaultKey) ?? "") ?? .none
    }

    static func projectFolders(in data: Data?) -> [String] {
        guard let data else { return [] }
        return (try? JSONDecoder().decode([String].self, from: data)) ?? []
    }

    static func projectFolders(_ defaults: UserDefaults = .standard) -> [String] {
        projectFolders(in: defaults.data(forKey: projectsKey))
    }
}

struct ResultGroupHeading: View {
    let group: ResultGroup
    var showsPath = true

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(group.title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(group.hits.count, format: .number)
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            if showsPath, let detail = group.detail {
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.callout)
        .help(group.detail ?? group.title)
        .accessibilityAddTraits(.isHeader)
    }
}
