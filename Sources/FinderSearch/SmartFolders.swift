import SwiftUI

struct SmartFolder: Codable, Equatable, Identifiable {
    let id: UUID
    var name: String
    var criteria: SearchCriteria
    var sort: FileSort?
    var ascending: Bool?
    var grouping: ResultGrouping?

    var route: String { "smart:" + id.uuidString }
}

@MainActor final class SmartFolders: ObservableObject {
    static let shared = SmartFolders(defaults: .standard)
    private static let key = "smartFolders.v1"
    private let defaults: UserDefaults
    @Published private(set) var folders: [SmartFolder]

    init(defaults: UserDefaults) {
        self.defaults = defaults
        folders = defaults.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode([SmartFolder].self, from: $0)
        } ?? []
    }

    func save(_ folder: SmartFolder) {
        if let index = folders.firstIndex(where: { $0.id == folder.id }) {
            folders[index] = folder
        } else {
            folders.append(folder)
        }
        persist()
    }

    func remove(_ id: UUID) {
        folders.removeAll { $0.id == id }
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(folders) { defaults.set(data, forKey: Self.key) }
    }
}

struct SmartFolderNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State var name: String
    let title: String
    let save: (String) -> Void

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline)
            TextField("Name", text: $name)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    save(cleanName)
                    dismiss()
                }
                .disabled(cleanName.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 360)
    }
}
