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

    var body: some View {
        TabView {
            general.tabItem { Label("General", systemImage: "gearshape") }
            AppearanceSettings().tabItem { Label("Appearance", systemImage: "paintbrush") }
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
        }
        .formStyle(.grouped)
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
