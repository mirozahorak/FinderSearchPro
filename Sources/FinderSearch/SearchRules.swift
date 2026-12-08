import Foundation
import UniformTypeIdentifiers

enum SearchRuleField: String, Codable, CaseIterable {
    case name = "Name"
    case fileExtension = "Extension"
    case enclosingFolder = "Enclosing Folder"
    case path = "Path"
    case kind = "Kind"
    case size = "Size"
    case modified = "Date Modified"
    case created = "Date Created"
    case lastOpened = "Date Last Opened"
    case tags = "Finder Tags"
    case metadata = "Spotlight Attribute"

    var operators: [SearchRuleOperator] {
        switch self {
        case .kind: [.is, .isNot]
        case .size: [.greaterThan, .lessThan, .is, .isNot]
        case .modified, .created, .lastOpened: [.withinDays, .on, .before, .after]
        case .tags: [.is, .isNot, .contains, .doesNotContain]
        case .metadata:
            [.contains, .doesNotContain, .is, .isNot, .beginsWith, .endsWith,
             .greaterThan, .lessThan, .withinDays, .on, .before, .after]
        case .fileExtension: [.is, .isNot, .contains, .endsWith, .matchesRegex]
        case .name, .enclosingFolder, .path:
            [.contains, .doesNotContain, .is, .isNot, .beginsWith, .endsWith, .matchesRegex]
        }
    }

    var preferredOperator: SearchRuleOperator { self == .enclosingFolder ? .is : operators[0] }
    var title: String { self == .path ? "Parent Path" : rawValue }

    var usesSpotlight: Bool { self == .created || self == .lastOpened || self == .tags || self == .metadata }
}

enum SearchRuleOperator: String, Codable {
    case contains = "contains"
    case doesNotContain = "does not contain"
    case `is` = "is"
    case isNot = "is not"
    case beginsWith = "begins with"
    case endsWith = "ends with"
    case matchesRegex = "matches regex"
    case greaterThan = "is greater than"
    case lessThan = "is less than"
    case withinDays = "is within the last"
    case on = "is on"
    case before = "is before"
    case after = "is after"

    var usesDatePicker: Bool { self == .on || self == .before || self == .after }
}

enum SearchResultKind: String, Codable, CaseIterable {
    case file = "File", folder = "Folder", application = "Application", document = "Document"
    case image = "Image", movie = "Movie", audio = "Audio", archive = "Archive", link = "Link"

    func matches(_ hit: Hit) -> Bool {
        switch self {
        case .folder: return hit.isFolder
        case .application: return hit.url.pathExtension.lowercased() == "app" && hit.kind != "file"
        case .link: return hit.kind == "link"
        case .file: return hit.kind == "file"
        default: break
        }
        let ext = hit.url.pathExtension.lowercased()
        if self == .document, ["doc", "docx", "odt", "pages", "numbers", "key", "ppt", "pptx", "xls", "xlsx"].contains(ext) {
            return !hit.isFolder
        }
        guard hit.kind != "dir", let type = UTType(filenameExtension: ext) else { return false }
        switch self {
        case .document:
            return [.text, .pdf, .spreadsheet, .presentation, .rtf, .epub].contains { type.conforms(to: $0) }
        case .image: return type.conforms(to: .image)
        case .movie: return type.conforms(to: .movie)
        case .audio: return type.conforms(to: .audio)
        case .archive: return type.conforms(to: .archive)
        default: return false
        }
    }
}

struct SearchRule: Codable, Equatable, Identifiable {
    var id = UUID()
    var field: SearchRuleField = .name
    var comparison: SearchRuleOperator = .contains
    var value = ""
    var date = Date()
    var metadataKey: String?
    var usesMetadataPreset: Bool?

    var text: String { value.trimmingCharacters(in: .whitespacesAndNewlines) }
    var isActive: Bool { comparison.usesDatePicker || !text.isEmpty }
    var spotlightPreset: SpotlightAttributePreset? {
        guard field == .metadata, usesMetadataPreset == true else { return nil }
        return SpotlightAttributePreset.all.first { $0.key == metadataKey }
    }
    var operators: [SearchRuleOperator] { spotlightPreset?.valueType.operators ?? field.operators }
    var usesNumericMetadataValue: Bool {
        field == .metadata && (spotlightPreset?.valueType == .number
            || comparison == .greaterThan || comparison == .lessThan)
    }

    mutating func selectSpotlightPreset(_ preset: SpotlightAttributePreset?) {
        let changedType = spotlightPreset?.valueType != preset?.valueType
        if changedType { value = "" }
        usesMetadataPreset = preset == nil ? nil : true
        if let preset {
            metadataKey = preset.key
        }
        if changedType || !operators.contains(comparison) {
            comparison = operators[0]
        }
    }

    var validationError: String? {
        guard isActive else { return nil }
        if field == .metadata && spotlightKey == nil { return "Enter an attribute key, such as kMDItemAuthors." }
        if usesNumericMetadataValue && Double(text)?.isFinite != true { return "Enter a number for this comparison." }
        if field == .size && Self.byteCount(text) == nil { return "Enter a size such as 10 MB." }
        if comparison == .withinDays && Self.dayCount(text) == nil { return "Enter a positive number of days." }
        if comparison == .matchesRegex && (try? NSRegularExpression(pattern: text)) == nil {
            return "Enter a valid regular expression."
        }
        return nil
    }

    func predicate(now: Date, calendar: Calendar, metadata: [UUID: Set<String>] = [:]) -> ((Hit) -> Bool)? {
        guard isActive else { return nil }
        let comparison = comparison
        if field.usesSpotlight {
            let paths = metadata[id] ?? []
            let negate = comparison == .isNot || comparison == .doesNotContain
            return { paths.contains(Hit.indexPath($0.path)) != negate }
        }
        switch field {
        case .kind:
            guard let kind = SearchResultKind(rawValue: text) else { return { _ in false } }
            return { kind.matches($0) != (comparison == .isNot) }
        case .size:
            guard let bytes = Self.byteCount(text) else { return { _ in false } }
            return { hit in
                guard hit.kind != "dir" else { return false }
                switch comparison {
                case .greaterThan: return Double(hit.size) > bytes
                case .lessThan: return Double(hit.size) < bytes
                case .isNot: return Double(hit.size) != bytes
                default: return Double(hit.size) == bytes
                }
            }
        case .modified:
            if comparison == .withinDays {
                guard let days = Self.dayCount(text),
                    let cutoff = calendar.date(byAdding: .day, value: -days, to: now)
                else { return { _ in false } }
                return { $0.modified >= cutoff && $0.modified <= now }
            }
            guard let day = calendar.dateInterval(of: .day, for: date) else { return { _ in false } }
            return { hit in
                switch comparison {
                case .before: return hit.modified < day.start
                case .after: return hit.modified >= day.end
                default: return hit.modified >= day.start && hit.modified < day.end
                }
            }
        default: break
        }

        let rawValue = field == .fileExtension && comparison != .matchesRegex
            ? String(text.drop(while: { $0 == "." })) : text
        let needle = rawValue.lowercased()
        let negate = comparison == .isNot || comparison == .doesNotContain
        let pattern = comparison == .matchesRegex
            ? try? NSRegularExpression(pattern: rawValue, options: [.caseInsensitive]) : nil
        func matches(_ candidate: String) -> Bool {
            if comparison == .matchesRegex {
                return pattern?.firstMatch(in: candidate, range: NSRange(candidate.startIndex..., in: candidate)) != nil
            }
            let haystack = candidate.lowercased()
            switch comparison {
            case .is, .isNot: return haystack == needle
            case .beginsWith: return haystack.hasPrefix(needle)
            case .endsWith: return haystack.hasSuffix(needle)
            default: return haystack.contains(needle)
            }
        }
        return { hit in
            switch field {
            case .name: return matches(hit.name) != negate
            case .fileExtension: return matches(hit.url.pathExtension) != negate
            case .path: return matches(hit.parentPath) != negate
            case .enclosingFolder:
                let folders = hit.parentPath.split(separator: "/")
                return folders.contains { matches(String($0)) } != negate
            default: return false
            }
        }
    }

    private static func byteCount(_ text: String) -> Double? {
        let input = text.replacingOccurrences(of: " ", with: "").lowercased()
        let units: [String: Double] = [
            "": 1, "b": 1, "kb": 1_000, "mb": 1_000_000, "gb": 1_000_000_000,
            "tb": 1_000_000_000_000, "kib": 1_024, "mib": 1_048_576, "gib": 1_073_741_824,
        ]
        let split = input.firstIndex(where: { $0.isLetter }) ?? input.endIndex
        guard let value = Double(input[..<split]), value.isFinite, value >= 0,
            let unit = units[String(input[split...])], (value * unit).isFinite else { return nil }
        return (value * unit).rounded()
    }

    static func dayCount(_ text: String) -> Int? {
        guard let days = Int(text), (1...365_250).contains(days) else { return nil }
        return days
    }

    var spotlightKey: String? {
        switch field {
        case .created: return "kMDItemFSCreationDate"
        case .lastOpened: return "kMDItemLastUsedDate"
        case .tags: return "kMDItemUserTags"
        case .metadata:
            guard let key = metadataKey?.trimmingCharacters(in: .whitespacesAndNewlines),
                let first = key.unicodeScalars.first, CharacterSet.letters.contains(first),
                key.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "_") })
            else { return nil }
            return key
        default: return nil
        }
    }
}

enum SearchMatchMode: String, Codable, CaseIterable {
    case all = "All", any = "Any", none = "None"
}

indirect enum SearchCondition: Codable, Equatable, Identifiable {
    case rule(SearchRule)
    case group(SearchRuleGroup)

    var id: UUID {
        switch self {
        case .rule(let rule): rule.id
        case .group(let group): group.id
        }
    }

    var isActive: Bool {
        switch self {
        case .rule(let rule): rule.isActive
        case .group(let group): !group.isEmpty
        }
    }

    var validationError: String? {
        switch self {
        case .rule(let rule): rule.validationError
        case .group(let group): group.validationError
        }
    }

    var metadataRules: [SearchRule] {
        switch self {
        case .rule(let rule): return rule.isActive && rule.field.usesSpotlight ? [rule] : []
        case .group(let group): return group.metadataRules
        }
    }

    func predicate(now: Date, calendar: Calendar, metadata: [UUID: Set<String>]) -> ((Hit) -> Bool)? {
        switch self {
        case .rule(let rule): rule.predicate(now: now, calendar: calendar, metadata: metadata)
        case .group(let group): group.predicate(now: now, calendar: calendar, metadata: metadata)
        }
    }
}

struct SearchRuleGroup: Codable, Equatable, Identifiable {
    var id = UUID()
    var mode: SearchMatchMode = .all
    var conditions: [SearchCondition] = []

    var isEmpty: Bool { !conditions.contains(where: \.isActive) }
    var validationError: String? { conditions.lazy.compactMap(\.validationError).first }
    var metadataRules: [SearchRule] { conditions.flatMap(\.metadataRules) }

    func predicate(now: Date, calendar: Calendar, metadata: [UUID: Set<String>] = [:]) -> ((Hit) -> Bool)? {
        let predicates = conditions.compactMap { $0.predicate(now: now, calendar: calendar, metadata: metadata) }
        guard !predicates.isEmpty else { return nil }
        switch mode {
        case .all: return { hit in predicates.allSatisfy { $0(hit) } }
        case .any: return { hit in predicates.contains { $0(hit) } }
        case .none: return { hit in !predicates.contains { $0(hit) } }
        }
    }

    /// Keep mandatory positive literal criteria in the engine's fast path.
    /// OR and NOT groups still use the same matcher, without unsafe prefilters.
    var requiredRules: [SearchRule] {
        guard mode == .all else { return [] }
        return conditions.flatMap { condition in
            switch condition {
            case .rule(let rule): return rule.isActive ? [rule] : []
            case .group(let group): return group.requiredRules
            }
        }
    }
}
