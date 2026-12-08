import AppKit
import SwiftUI

enum BrowserPreferences {
    static let viewKey = "viewMode"
    static let extensionsKey = "showFilenameExtensions"
    static let folderKey = "newWindowFolder"
    static let newTabsKey = "newTabsUseDefaultFolder"
    static let searchScopeKey = "defaultSearchScope"
    static let searchFolderKey = "defaultSearchFolder"
    static let restoreKey = "restoreBrowserSession"
    static let dockIconKey = "showDockIcon"
    static let excludeSystemDirectoriesKey = "excludeSystemDirectories"

    enum Scope: String {
        case mac, currentFolder, chosenFolder
    }

    static func view(_ defaults: UserDefaults = .standard) -> FileViewMode {
        FileViewMode(rawValue: defaults.string(forKey: viewKey) ?? "") ?? .icons
    }

    static func startFolder(_ defaults: UserDefaults = .standard) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        guard let path = defaults.string(forKey: folderKey), path.hasPrefix("/") else { return home }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        return FavoriteFolders.existingDirectories([url]).first ?? home
    }

    static func scope(for location: URL, defaults: UserDefaults = .standard) -> String {
        switch Scope(rawValue: defaults.string(forKey: searchScopeKey) ?? "") ?? .mac {
        case .mac: return ""
        case .currentFolder: return location.path
        case .chosenFolder: return defaults.string(forKey: searchFolderKey) ?? NSHomeDirectory()
        }
    }

    static func excludeSystemDirectories(_ defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: excludeSystemDirectoriesKey) as? Bool ?? true
    }

    static func chooseFolder(startingAt path: String, completion: (String) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.directoryURL = URL(fileURLWithPath: path, isDirectory: true)
        if panel.runModal() == .OK, let url = panel.url {
            completion(url.standardizedFileURL.path)
        }
    }
}

struct BrowserSettings: View {
    @AppStorage(BrowserPreferences.viewKey) private var view = FileViewMode.icons
    @AppStorage(BrowserPreferences.extensionsKey) private var showExtensions = true
    @AppStorage(BrowserPreferences.folderKey) private var folder = NSHomeDirectory()
    @AppStorage(BrowserPreferences.newTabsKey) private var newTabsUseDefault = false
    @AppStorage(BrowserPreferences.searchScopeKey) private var scope = BrowserPreferences.Scope.mac
    @AppStorage(BrowserPreferences.searchFolderKey) private var searchFolder = NSHomeDirectory()
    @AppStorage(BrowserPreferences.restoreKey) private var restore = true
    @AppStorage(BrowserPreferences.excludeSystemDirectoriesKey) private var excludeSystemDirectories = true
    @AppStorage(ResultGroupingPreferences.defaultKey) private var defaultGrouping = ResultGrouping.none
    @AppStorage(ResultGroupingPreferences.projectsKey) private var projects = Data()

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            AppearanceSettings().tabItem { Label("Appearance", systemImage: "paintbrush") }
            search.tabItem { Label("Search", systemImage: "magnifyingglass") }
        }
        .frame(width: 550, height: 610)
    }

    private var general: some View {
        Form {
            Section("Browser") {
                Picker("Default view", selection: $view) {
                    ForEach(FileViewMode.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Show filename extensions", isOn: $showExtensions)
            }
            Section("Locations") {
                folderRow("New windows", path: folder) {
                    BrowserPreferences.chooseFolder(startingAt: folder) { folder = $0 }
                }
                Toggle("Use the same folder for new tabs", isOn: $newTabsUseDefault)
                Toggle("Restore browsing session on launch", isOn: $restore)
            }
        }
        .formStyle(.grouped)
    }

    private var search: some View {
        let projectFolders = ResultGroupingPreferences.projectFolders(in: projects)
        return Form {
            Section("Search Location") {
                Picker("Search by default in", selection: $scope) {
                    Text("This Mac").tag(BrowserPreferences.Scope.mac)
                    Text("Current Folder").tag(BrowserPreferences.Scope.currentFolder)
                    Text("Chosen Folder").tag(BrowserPreferences.Scope.chosenFolder)
                }
                if scope == .chosenFolder {
                    folderRow("Search folder", path: searchFolder) {
                        BrowserPreferences.chooseFolder(startingAt: searchFolder) { searchFolder = $0 }
                    }
                }
            }
            Section {
                Toggle("Exclude System Directories", isOn: $excludeSystemDirectories)
            } header: {
                Text("Search Results")
            } footer: {
                Text("Skip system libraries, app support, caches, and temporary files. Choose a folder as your search location to search it directly.")
            }
            Section("Result Grouping") {
                Picker("Default Result Grouping", selection: $defaultGrouping) {
                    ForEach(ResultGrouping.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
            }
            Section {
                ForEach(projectFolders, id: \.self) { path in
                    LabeledContent {
                        Button {
                            storeProjectFolders(projectFolders.filter { $0 != path })
                        } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless)
                            .accessibilityLabel("Remove \((path as NSString).lastPathComponent)")
                    } label: {
                        Text((path as NSString).abbreviatingWithTildeInPath)
                            .lineLimit(1).truncationMode(.middle).help(path)
                    }
                }
                Button("Add Project Location…") {
                    BrowserPreferences.chooseFolder(startingAt: projectFolders.last ?? NSHomeDirectory()) { path in
                        if !projectFolders.contains(path) { storeProjectFolders(projectFolders + [path]) }
                    }
                }
            } header: {
                Text("Project Locations")
            } footer: {
                Text("Each subfolder of a project location is a project. Common locations such as Projects and Developer are recognized automatically.")
            }
        }
        .formStyle(.grouped)
    }

    private func storeProjectFolders(_ folders: [String]) {
        if let data = try? JSONEncoder().encode(folders) { projects = data }
    }

    private func folderRow(_ title: String, path: String, choose: @escaping () -> Void) -> some View {
        LabeledContent(title) {
            HStack(spacing: 8) {
                Text((path as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1).truncationMode(.middle).help(path)
                Button("Choose…", action: choose)
            }
        }
    }
}
