import Foundation

enum SystemSearchDirectories {
    private static let systemRoots = [
        "/Library", "/System/Library", "/System/Volumes", "/bin", "/sbin", "/dev",
        "/usr/bin", "/usr/include", "/usr/lib", "/usr/libexec", "/usr/sbin", "/usr/share",
    ]
    private static let aliasedRoots = ["etc", "tmp", "var"].map { ["/" + $0, "/private/" + $0] }

    // Keep cloud providers and custom folders in Library searchable. Only
    // standard app and system data folders are excluded here.
    private static let libraryFolders = [
        "Application Scripts", "Application Support", "Assistant", "Autosave Information",
        "Biome", "Caches", "Calendars", "Cookies", "Daemon Containers", "Developer",
        "HTTPStorages", "Keychains", "LaunchAgents", "Logs", "Mail", "Messages",
        "Metadata", "Preferences", "Safari", "Saved Application State", "WebKit",
    ]

    static func exclusions(in scope: String) -> [String] {
        let scope = (scope as NSString).expandingTildeInPath
        let localLibrary = (NSHomeDirectory() as NSString).appendingPathComponent("Library")
        var excluded = systemRoots.filter { !isWithin(scope, root: $0) }
        excluded += aliasedRoots.filter { !$0.contains(where: { isWithin(scope, root: $0) }) }.flatMap { $0 }

        var globs: [String] = []
        if !excluded.isEmpty {
            // A trailing slash excludes the directory entry and its entire subtree.
            globs.append("!/{\(excluded.map { $0.dropFirst() }.joined(separator: ","))}/")
        }

        // A selected Library or subfolder takes precedence over this default.
        // The extra literal path supports accounts with a relocated home folder.
        if !isWithin(scope, root: localLibrary), !isUnderStandardUserLibrary(scope) {
            let folders = "{\(libraryFolders.joined(separator: ","))}"
            globs.append("!/Users/*/Library/\(folders)/")
            if !isUnderStandardUserLibrary(localLibrary) {
                globs.append("!\(SearchFilters.literal(localLibrary))/\(folders)/")
            }
        }
        return globs
    }

    private static func isWithin(_ path: String, root: String) -> Bool {
        path.caseInsensitiveCompare(root) == .orderedSame || path.lowercased().hasPrefix(root.lowercased() + "/")
    }

    private static func isUnderStandardUserLibrary(_ path: String) -> Bool {
        let components = path.split(separator: "/", maxSplits: 3)
        return components.count >= 3 && components[0].lowercased() == "users" && components[2].lowercased() == "library"
    }
}
