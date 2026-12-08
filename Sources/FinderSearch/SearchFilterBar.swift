import SwiftUI

struct SearchFilterBar: View {
    @ObservedObject var model: SearchModel
    let expanded: Bool
    let savedFolder: SmartFolder?
    let saveNew: () -> Void
    let updateSaved: () -> Void
    let expand: () -> Void
    @State private var ruleListHeight: CGFloat = 0
    @State private var addedRule: UUID?
    @FocusState private var focusedValue: UUID?

    private var scopeTitle: String {
        let path = model.resolvedSearchScope
        if path.isEmpty { return "This Mac" }
        return (path as NSString).lastPathComponent
    }

    private let fileKinds = [
        ("Any Kind", ""), ("File", "file"), ("Folder", "dir"), ("Application", "app"),
        ("Document", "doc"), ("Image", "image"), ("Movie", "video"), ("Audio", "audio"),
    ]

    private var canClearFilters: Bool {
        !model.filters.group.conditions.isEmpty || !model.fileType.isEmpty
            || model.filters.includeContainerContents
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            scopeBar

            if expanded {
                Divider()
                ruleEditor
                if let error = model.filters.group.validationError {
                    Label(error, systemImage: "exclamationmark.circle")
                        .foregroundStyle(.red)
                }
            } else if !model.filters.isEmpty || model.filters.includeContainerContents || model.showHidden {
                filterSummary
            }
        }
        .font(.system(size: 12))
        .disabled(model.busy)
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .bottom) { Divider() }
    }

    private var ruleEditor: some View {
        let clear: (() -> Void)? = canClearFilters ? { model.clearSearchFilters() } : nil
        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                SearchRuleGroupEditor(group: $model.filters.group, focusedValue: $focusedValue,
                                      didAddRule: { addedRule = $0 }, clear: clear)
                    .padding(.trailing, 4)
                    .padding(.vertical, 3)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
                        ruleListHeight = height
                    }
            }
            .onChange(of: addedRule) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
                focusedValue = id
            }
        }
        .frame(height: min(250, max(34, ruleListHeight)))
        .onSubmit { model.submitSearch() }
    }

    private var scopeBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 5) {
                Text("Search in").foregroundStyle(.secondary).accessibilityHidden(true)
                FilterMenu("Search Location", value: scopeTitle, icon: "folder") {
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
                }
                .frame(maxWidth: 165)
                .fixedSize(horizontal: true, vertical: false)
                .help(model.resolvedSearchScope.isEmpty ? "Search this Mac" : model.resolvedSearchScope)
            }

            HStack(spacing: 5) {
                Text("Kind").foregroundStyle(.secondary).accessibilityHidden(true)
                let title = fileKinds.first { $0.1 == model.fileType }?.0 ?? "Any Kind"
                FilterMenu("File Kind", value: title) {
                    Picker("File Kind", selection: $model.fileType) {
                        ForEach(fileKinds, id: \.1) { title, value in Text(title).tag(value) }
                    }
                    .pickerStyle(.inline)
                }
                .fixedSize()
            }

            Spacer(minLength: 4)
            searchOptions
            if model.isSearch { smartFolderAction }
        }
    }

    private var searchOptions: some View {
        let count = (model.showHidden ? 1 : 0) + (model.filters.includeContainerContents ? 1 : 0)
        return FilterMenu("Search Options", value: count == 0 ? "Options" : "Options (\(count))") {
            Toggle("Show Hidden Files", isOn: $model.showHidden)
            Toggle("Include Package and App Container Contents", isOn: $model.filters.includeContainerContents)
        }
        .fixedSize()
        .help("Choose whether to search hidden files and the contents of packages and app containers")
    }

    @ViewBuilder private var smartFolderAction: some View {
        if let savedFolder {
            FilterMenu("Smart Folder", value: "Smart Folder", icon: "bookmark") {
                Button("Save Changes", action: updateSaved)
                    .disabled(savedFolder.criteria == model.searchCriteria
                              && (savedFolder.sort ?? .relevance) == model.sort
                              && (savedFolder.ascending ?? true) == model.ascending
                              && (savedFolder.grouping ?? .none) == model.resultGrouping)
                Button("Save as New Smart Folder…", action: saveNew)
            }
            .fixedSize()
        } else {
            Button(action: saveNew) { Label("Save as Smart Folder…", systemImage: "bookmark").labelStyle(.iconOnly) }
                .buttonStyle(.borderless)
                .help("Save as Smart Folder…")
        }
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
                            filterChip(condition.summary) {
                                model.filters.group.conditions.removeAll { $0.id == condition.id }
                            }
                        }
                    }
                    if model.showHidden {
                        filterChip("Hidden Files") { model.showHidden = false }
                    }
                    if model.filters.includeContainerContents {
                        filterChip("Package and Container Contents") { model.filters.includeContainerContents = false }
                    }
                }
            }
            Button("Edit Filters", action: expand).buttonStyle(.borderless)
        }
    }

    private func filterChip(_ title: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 6) {
                Text(title)
                    .lineLimit(1)
                    .frame(maxWidth: 230, alignment: .leading)
                Image(systemName: "xmark")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 22)
            .background(.quaternary, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove \(title)")
        .help("Remove \(title)")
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
    let focusedValue: FocusState<UUID?>.Binding
    let didAddRule: (UUID) -> Void
    var clear: (() -> Void)? = nil
    var remove: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            if !group.conditions.isEmpty { rules }
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) {
                if !group.conditions.isEmpty {
                    matchControl
                    Spacer(minLength: 0)
                }
                actions
            }
            VStack(alignment: .leading, spacing: 8) {
                if !group.conditions.isEmpty { matchControl }
                actions
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var matchControl: some View {
        HStack(spacing: 8) {
            Text("Match").foregroundStyle(.secondary).accessibilityHidden(true)
            Picker("Match", selection: $group.mode) {
                ForEach(SearchMatchMode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .frame(width: 170)
            .help("Choose whether results must match all, any, or none of the rules")
        }
        .fixedSize()
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button {
                let rule = SearchRule()
                group.conditions.append(.rule(rule))
                didAddRule(rule.id)
            } label: { Label("Add Rule", systemImage: "plus") }
                .buttonStyle(RuleActionStyle(emphasized: true))
            Button {
                let rule = SearchRule()
                group.conditions.append(.group(SearchRuleGroup(mode: .any, conditions: [.rule(rule)])))
                didAddRule(rule.id)
            } label: { Label("Add Group", systemImage: "rectangle.stack.badge.plus") }
                .buttonStyle(RuleActionStyle())
            if let clear {
                Divider().frame(height: 17).padding(.leading, 3)
                Button("Clear Filters", action: clear).buttonStyle(RuleActionStyle())
            }
            if let remove {
                Divider().frame(height: 17).padding(.leading, 3)
                FilterRemoveButton("Remove group", action: remove)
            }
        }
        .fixedSize()
    }

    private var rules: some View {
        Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 7) {
            if group.conditions.contains(where: { if case .rule = $0 { return true }; return false }) {
                GridRow {
                    columnTitle("Attribute")
                    columnTitle("Comparison")
                    columnTitle("Value")
                }
            }
            ForEach($group.conditions) { $condition in
                let id = condition.id
                switch condition {
                case .rule(let current):
                    let fields = SearchRuleFields(rule: Binding(
                        get: { if case .rule(let rule) = condition { return rule }; return current },
                        set: { condition = .rule($0) }),
                        focusedValue: focusedValue)
                    GridRow {
                        fields.attribute.frame(width: 146)
                        fields.comparison.frame(width: 124)
                        fields.value.id(id)
                        FilterRemoveButton("Remove rule") { group.conditions.removeAll { $0.id == id } }
                    }
                    if current.field == .metadata && current.spotlightPreset == nil {
                        fields.customKey.gridCellColumns(4)
                    }
                case .group(let current):
                    SearchRuleGroupEditor(group: Binding(
                        get: { if case .group(let child) = condition { return child }; return current },
                        set: { condition = .group($0) }),
                        focusedValue: focusedValue, didAddRule: didAddRule,
                        remove: { group.conditions.removeAll { $0.id == id } })
                        .padding(.leading, 10)
                        .padding(.vertical, 4)
                        .overlay(alignment: .leading) {
                            Rectangle().fill(.quaternary).frame(width: 2)
                        }
                        .gridCellColumns(4)
                }
            }
        }
    }

    private func columnTitle(_ title: String) -> some View {
        Text(title)
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.leading, 7)
            .accessibilityHidden(true)
    }
}

private struct RuleActionStyle: ButtonStyle {
    var emphasized = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .fontWeight(emphasized ? .medium : .regular)
            .foregroundStyle(emphasized ? .primary : .secondary)
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background {
                if emphasized || configuration.isPressed {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(.quaternary.opacity(configuration.isPressed ? 1 : 0.65))
                }
            }
            .opacity(isEnabled ? 1 : 0.5)
            .contentShape(Rectangle())
    }
}

private struct SearchRuleFields {
    @Binding var rule: SearchRule
    let focusedValue: FocusState<UUID?>.Binding

    var attribute: some View {
        RuleAttributePicker(rule: $rule)
    }

    var comparison: some View {
        FilterMenu("Comparison", value: rule.comparison.rawValue, outlined: true) {
            Picker("Comparison", selection: $rule.comparison) {
                ForEach(rule.operators, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.inline)
        }
    }

    var value: some View {
        HStack(spacing: 6) {
            if rule.field == .kind {
                FilterMenu("Kind", value: rule.value, outlined: true) {
                    Picker("Kind", selection: $rule.value) {
                        ForEach(SearchResultKind.allCases, id: \.self) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    .pickerStyle(.inline)
                }
            } else if rule.comparison.usesDatePicker {
                DatePicker("Date", selection: $rule.date, displayedComponents: .date)
                    .labelsHidden()
                    .fixedSize()
            } else {
                TextField(valueLabel, text: $rule.value, prompt: Text(placeholder))
                    .textFieldStyle(.roundedBorder)
                    .focused(focusedValue, equals: rule.id)
                    .frame(maxWidth: .infinity)
                if let unit {
                    Text(unit).foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var customKey: some View {
        HStack(spacing: 7) {
            Text("Spotlight Key").font(.caption).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Spotlight Key", text: Binding(get: { rule.metadataKey ?? "" }, set: { rule.metadataKey = $0 }),
                      prompt: Text("e.g. kMDItemAuthors"))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 250)
        }
        .padding(.leading, 7)
        .padding(.bottom, 3)
    }

    private var unit: String? {
        rule.comparison == .withinDays ? "days" : rule.spotlightPreset?.unit
    }

    private var valueLabel: String {
        guard let unit else { return "Value" }
        return "Value in \(unit)"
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
        default: return "Enter a value"
        }
    }
}

private struct FilterMenu<Content: View>: View {
    let title: String
    let value: String
    let icon: String?
    let outlined: Bool
    @ViewBuilder let content: () -> Content

    init(_ title: String, value: String, icon: String? = nil, outlined: Bool = false,
         @ViewBuilder content: @escaping () -> Content) {
        self.title = title
        self.value = value
        self.icon = icon
        self.outlined = outlined
        self.content = content
    }

    var body: some View {
        Menu(content: content) {
            if let icon {
                Label(value, systemImage: icon)
            } else {
                Text(value)
            }
        }
        .menuStyle(.borderlessButton)
        .accessibilityLabel(title)
        .accessibilityValue(value)
        .modifier(FilterControlSurface(enabled: outlined))
    }
}

private struct FilterControlSurface: ViewModifier {
    var enabled = true

    @ViewBuilder func body(content: Content) -> some View {
        if enabled {
            content
                .padding(.horizontal, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: 23)
                .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 5))
                .overlay { RoundedRectangle(cornerRadius: 5).strokeBorder(.quaternary).allowsHitTesting(false) }
                .contentShape(Rectangle())
        } else {
            content
        }
    }
}

private struct FilterRemoveButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(title)
        .accessibilityLabel(title)
    }
}

private struct RuleAttributePicker: View {
    @Binding var rule: SearchRule
    @State private var showChoices = false
    @State private var attributeQuery = ""
    @FocusState private var searchFocused: Bool

    private var title: String {
        if rule.field != .metadata { return rule.field.title }
        return rule.spotlightPreset?.title ?? "Custom Key"
    }

    private var query: String { attributeQuery.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var fileAttributes: [SearchRuleField] {
        SearchRuleField.allCases.filter { $0 != .metadata && matches($0.title) }
    }

    private var presets: [SpotlightAttributePreset] {
        SpotlightAttributePreset.all.filter { matches($0.title, $0.description, $0.key) }
    }

    var body: some View {
        Button {
            attributeQuery = ""
            showChoices.toggle()
        } label: {
            HStack(spacing: 6) {
                if rule.field == .metadata {
                    Image(systemName: "sparkle").foregroundStyle(.secondary)
                }
                Text(title).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .modifier(FilterControlSurface())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Attribute")
        .accessibilityValue(title)
        .help(rule.spotlightPreset?.description ?? "Choose a file or Spotlight attribute")
        .popover(isPresented: $showChoices, arrowEdge: .bottom) {
            choices
        }
    }

    private var choices: some View {
        let fields = fileAttributes
        let matches = presets

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField("Search attributes", text: $attributeQuery)
                    .textFieldStyle(.plain)
                    .focused($searchFocused)
                    .onSubmit {
                        guard fields.count + matches.count == 1 else { return }
                        if let field = fields.first { selectField(field) }
                        if let preset = matches.first { selectSpotlight(preset) }
                    }
                    .submitScope()
                if !attributeQuery.isEmpty {
                    Button {
                        attributeQuery = ""
                        searchFocused = true
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear attribute search")
                }
            }
            .padding(10)
            Divider()
            ScrollView {
                if fields.isEmpty && matches.isEmpty {
                    Text("No matching attributes")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 24)
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        if !fields.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                heading("File Attributes")
                                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 2) {
                                    ForEach(fields, id: \.self) { field in
                                        AttributeChoice(title: field.title, selected: rule.field == field) {
                                            selectField(field)
                                        }
                                    }
                                }
                            }
                        }
                        ForEach(SpotlightAttributePreset.Category.allCases, id: \.self) { category in
                            let categoryPresets = matches.filter { $0.category == category }
                            if !categoryPresets.isEmpty {
                                VStack(alignment: .leading, spacing: 2) {
                                    heading(category == .common ? "Spotlight" : category.rawValue)
                                    ForEach(categoryPresets) { preset in
                                        AttributeChoice(title: preset.title, detail: preset.description,
                                                        selected: rule.spotlightPreset?.id == preset.id) {
                                            selectSpotlight(preset)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(9)
                }
            }
            .id(query)
            .frame(height: query.isEmpty ? 320 : 225)
            Divider()
            AttributeChoice(title: "Custom Spotlight Attribute…", detail: "Enter the key for an indexed attribute.",
                            selected: rule.field == .metadata && rule.spotlightPreset == nil) {
                selectSpotlight(nil)
            }
            .padding(9)
        }
        .frame(width: 365)
        .defaultFocus($searchFocused, true)
    }

    private func matches(_ text: String...) -> Bool {
        query.isEmpty || text.contains { $0.localizedStandardContains(query) }
    }

    private func heading(_ title: String) -> some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.leading, 7)
            .accessibilityAddTraits(.isHeader)
    }

    private func selectField(_ field: SearchRuleField) {
        if rule.field != field {
            var updated = rule
            updated.field = field
            updated.comparison = field.preferredOperator
            updated.value = field == .kind ? SearchResultKind.file.rawValue : ""
            rule = updated
        }
        showChoices = false
    }

    private func selectSpotlight(_ preset: SpotlightAttributePreset?) {
        var updated = rule
        if updated.field != .metadata {
            updated.field = .metadata
            updated.comparison = .contains
            updated.value = ""
        }
        updated.selectSpotlightPreset(preset)
        rule = updated
        showChoices = false
    }
}

private struct AttributeChoice: View {
    let title: String
    var detail: String?
    let selected: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(detail == nil ? .regular : .medium)
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").accessibilityHidden(true) }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 7)
            .background {
                if hovered || selected { RoundedRectangle(cornerRadius: 5).fill(.quaternary) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
