import SwiftUI

struct SearchFilterBar: View {
    @ObservedObject var model: SearchModel
    let expanded: Bool
    let savedFolder: SmartFolder?
    let saveNew: () -> Void
    let updateSaved: () -> Void
    let expand: () -> Void
    @State private var ruleListHeight: CGFloat = 0

    private var scopeTitle: String {
        let path = model.resolvedSearchScope
        if path.isEmpty { return "This Mac" }
        return (path as NSString).lastPathComponent
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .bottom, spacing: 10) {
                FilterField("Search Location") {
                    Menu {
                        Button("This Mac") { model.scope = "" }
                        Button("Current Folder") { model.scope = model.location.path }
                        Button("Choose Folder…") {
                            let start = model.resolvedSearchScope.isEmpty
                                ? model.location.path : model.resolvedSearchScope
                            BrowserPreferences.chooseFolder(startingAt: start) { model.scope = $0 }
                        }
                        Divider()
                        Button("Use Default Search Location") { model.useDefaultSearchScope() }
                            .disabled(model.usesDefaultSearchScope)
                    } label: {
                        Label(scopeTitle, systemImage: "folder")
                            .lineLimit(1).truncationMode(.middle)
                            .frame(maxWidth: 200)
                    }
                    .accessibilityLabel("Search location, \(scopeTitle)")
                    .help(model.resolvedSearchScope.isEmpty ? "Search this Mac" : model.resolvedSearchScope)
                }
                .fixedSize()

                FilterField("File Kind") {
                    Picker("File Kind", selection: $model.fileType) {
                        Text("Any Kind").tag("")
                        Text("File").tag("file")
                        Text("Folder").tag("dir")
                        Text("Application").tag("app")
                        Text("Document").tag("doc")
                        Text("Image").tag("image")
                        Text("Movie").tag("video")
                        Text("Audio").tag("audio")
                    }
                    .labelsHidden()
                }
                .frame(width: 134)

                Spacer()
                if model.isSearch {
                    if let savedFolder {
                        Menu("Smart Folder") {
                            Button("Save Changes", action: updateSaved)
                                .disabled(savedFolder.criteria == model.searchCriteria
                                          && (savedFolder.sort ?? .relevance) == model.sort
                                          && (savedFolder.ascending ?? true) == model.ascending)
                            Button("Save as New Smart Folder…", action: saveNew)
                        }.fixedSize()
                    } else {
                        Button("Save as Smart Folder…", action: saveNew)
                    }
                }
            }

            if expanded {
                Divider()
                HStack(spacing: 16) {
                    Toggle("Show Hidden Files", isOn: $model.showHidden)
                    Toggle("Include Package and App Container Contents", isOn: $model.filters.includeContainerContents)
                        .help("Search inside app bundles, other packages, and app-data containers where indexed.")
                }
                ScrollView {
                    SearchRuleGroupEditor(group: $model.filters.group)
                        .padding(.trailing, 4)
                        .padding(.vertical, 2)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                            ruleListHeight = $0
                        }
                }
                .frame(height: min(260, max(32, ruleListHeight)))
                .onSubmit { model.submitSearch() }
                if let error = model.filters.group.validationError {
                    Text(error).foregroundStyle(.red)
                }
                if !model.filters.group.conditions.isEmpty || !model.fileType.isEmpty
                    || model.filters.includeContainerContents
                {
                    Button("Clear Filters") { model.clearSearchFilters() }
                }
            } else if !model.filters.isEmpty || model.filters.includeContainerContents || model.showHidden {
                filterSummary
            }
        }
        .font(.system(size: 12))
        .disabled(model.busy)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    private var filterSummary: some View {
        HStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    let group = model.filters.group
                    if !group.isEmpty {
                        Text("Match \(group.mode.rawValue.lowercased())")
                            .foregroundStyle(.secondary)
                        ForEach(group.conditions.filter(\.isActive)) { condition in
                            filterChip(condition.summary)
                        }
                    }
                    if model.showHidden { filterChip("Hidden Files") }
                    if model.filters.includeContainerContents { filterChip("Package and Container Contents") }
                }
            }
            Button("Edit Filters", action: expand)
        }
    }

    private func filterChip(_ title: String) -> some View {
        Text(title)
            .lineLimit(1)
            .frame(maxWidth: 250, alignment: .leading)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(.quaternary, in: Capsule())
            .help(title)
    }
}

private extension SearchCondition {
    var summary: String {
        switch self {
        case .group(let group):
            let count = group.conditions.filter(\.isActive).count
            return "\(group.mode.rawValue) of \(count)"
        case .rule(let rule):
            let attribute = rule.field == .metadata
                ? (rule.spotlightPreset?.title ?? rule.spotlightKey ?? rule.field.title)
                : rule.field.title
            var value = rule.comparison.usesDatePicker
                ? rule.date.formatted(date: .abbreviated, time: .omitted) : rule.text
            if rule.comparison == .withinDays {
                value += value == "1" ? " day" : " days"
            } else if let unit = rule.spotlightPreset?.unit {
                value += " " + unit
            }
            return "\(attribute) \(rule.comparison.rawValue) \(value)"
        }
    }
}

private struct SearchRuleGroupEditor: View {
    @Binding var group: SearchRuleGroup
    var remove: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Picker("Match", selection: $group.mode) {
                    ForEach(SearchMatchMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .fixedSize()
                Button {
                    group.conditions.append(.rule(SearchRule()))
                } label: { Label("Add Rule", systemImage: "plus") }
                Button {
                    let new = SearchRuleGroup(mode: .any, conditions: [.rule(SearchRule())])
                    group.conditions.append(.group(new))
                } label: { Label("Add Group", systemImage: "rectangle.stack.badge.plus") }
                Spacer()
                if let remove {
                    Button(action: remove) { Image(systemName: "minus.circle") }
                        .help("Remove group").accessibilityLabel("Remove group")
                }
            }
            ForEach($group.conditions) { $condition in
                let id = condition.id
                switch condition {
                case .rule(let current):
                    SearchRuleEditor(rule: Binding(
                        get: { if case .rule(let rule) = condition { return rule }; return current },
                        set: { condition = .rule($0) }),
                        remove: { group.conditions.removeAll { $0.id == id } })
                case .group(let current):
                    SearchRuleGroupEditor(group: Binding(
                        get: { if case .group(let child) = condition { return child }; return current },
                        set: { condition = .group($0) }),
                        remove: { group.conditions.removeAll { $0.id == id } })
                        .padding(.leading, 14)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(Color(nsColor: .separatorColor)).frame(width: 1)
                        }
                }
            }
        }
    }
}

private struct SearchRuleEditor: View {
    @Binding var rule: SearchRule
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .bottom, spacing: 8) {
                attribute.frame(width: 145)
                if rule.field == .metadata {
                    FilterField("Spotlight Preset") { SpotlightPresetPicker(rule: $rule) }
                    Spacer(minLength: 0)
                } else {
                    comparison.frame(width: 145)
                    value
                }
                Button(action: remove) { Image(systemName: "minus.circle") }
                    .help("Remove rule").accessibilityLabel("Remove rule")
            }

            if rule.field == .metadata {
                if let preset = rule.spotlightPreset {
                    Text(preset.description).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    FilterField("Spotlight Key") {
                        TextField("kMDItemAuthors", text: Binding(
                            get: { rule.metadataKey ?? "" }, set: { rule.metadataKey = $0 }))
                            .accessibilityLabel("Spotlight key")
                    }
                }
                HStack(alignment: .bottom, spacing: 8) {
                    comparison.frame(width: 145)
                    value
                }
            }
        }
    }

    private var attribute: some View {
        FilterField("Attribute") {
            Picker("Attribute", selection: Binding(
                get: { rule.field },
                set: { field in
                    var updated = rule
                    updated.field = field
                    if field == .metadata && updated.metadataKey == nil {
                        updated.selectSpotlightPreset(.authors)
                    }
                    updated.comparison = updated.spotlightPreset == nil
                        ? field.preferredOperator : updated.operators[0]
                    updated.value = field == .kind ? SearchResultKind.file.rawValue : ""
                    rule = updated
                })) {
                ForEach(SearchRuleField.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            .labelsHidden()
        }
    }

    private var comparison: some View {
        FilterField("Comparison") {
            Picker("Comparison", selection: $rule.comparison) {
                ForEach(rule.operators, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .labelsHidden()
        }
    }

    private var value: some View {
        FilterField(valueLabel) {
            if rule.field == .kind {
                Picker("Kind", selection: $rule.value) {
                    ForEach(SearchResultKind.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                }.labelsHidden()
            } else if rule.comparison.usesDatePicker {
                DatePicker("Date", selection: $rule.date, displayedComponents: .date).labelsHidden()
            } else {
                TextField(placeholder, text: $rule.value).accessibilityLabel(valueLabel)
            }
        }
    }

    private var valueLabel: String {
        if rule.field == .kind { return "Kind" }
        if rule.comparison.usesDatePicker { return "Date" }
        if rule.comparison == .withinDays { return "Number of Days" }
        if let unit = rule.spotlightPreset?.unit { return "Value (\(unit))" }
        return "Value"
    }

    private var placeholder: String {
        if let preset = rule.spotlightPreset { return preset.example }
        switch rule.field {
        case .fileExtension: return "e.g. docx"
        case .enclosingFolder: return "e.g. Contracts"
        case .path: return "e.g. Clients/2026"
        case .size: return "e.g. 10 MB"
        case .modified, .created, .lastOpened: return "e.g. 7"
        case .tags: return "e.g. Project"
        default: return ""
        }
    }
}

private struct FilterField<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    init(_ title: String, @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            content()
        }
    }
}

private struct SpotlightPresetPicker: View {
    @Binding var rule: SearchRule
    @State private var showChoices = false

    private var title: String { rule.spotlightPreset?.title ?? "Custom Attribute" }

    var body: some View {
        Button { showChoices.toggle() } label: {
            HStack(spacing: 7) {
                Text(title)
                Image(systemName: "chevron.up.chevron.down").font(.caption2)
            }
        }
        .accessibilityLabel("Spotlight preset, \(title)")
        .popover(isPresented: $showChoices, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 11) {
                        ForEach(SpotlightAttributePreset.Category.allCases, id: \.self) { category in
                            VStack(alignment: .leading, spacing: 2) {
                                Text(category.rawValue)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.leading, 7)
                                    .accessibilityAddTraits(.isHeader)
                                ForEach(SpotlightAttributePreset.all.filter { $0.category == category }) { preset in
                                    choice(preset.title, detail: preset.description,
                                           selected: rule.spotlightPreset?.id == preset.id) { choose(preset) }
                                }
                            }
                        }
                    }
                    .padding(9)
                }
                .frame(height: 345)
                Divider()
                choice("Custom Attribute…", detail: "Enter the key for an indexed attribute.",
                       selected: rule.spotlightPreset == nil) { choose(nil) }
                    .padding(9)
            }
            .frame(width: 330)
        }
    }

    private func choice(
        _ title: String, detail: String, selected: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.medium)
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 7)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func choose(_ preset: SpotlightAttributePreset?) {
        var updated = rule
        updated.selectSpotlightPreset(preset)
        rule = updated
        showChoices = false
    }
}
