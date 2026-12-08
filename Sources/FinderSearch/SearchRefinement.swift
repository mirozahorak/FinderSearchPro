import Foundation

struct SearchRefinement: Identifiable {
    let title: String
    let condition: SearchCondition

    var id: String { title }

    static func options(for hit: Hit) -> [SearchRefinement] {
        var refinements: [SearchRefinement] = []
        let ext = hit.url.pathExtension.lowercased()
        if !hit.isFolder && !ext.isEmpty {
            refinements.append(SearchRefinement(
                title: "Only .\(ext) Files",
                condition: .rule(SearchRule(field: .fileExtension, comparison: .is, value: ext))))
        }

        let path = hit.parentPath
        let exactFolder = SearchCondition.rule(SearchRule(field: .path, comparison: .is, value: path))
        refinements.append(SearchRefinement(title: "Only This Enclosing Folder", condition: exactFolder))
        if path != "/" {
            let subfolders = SearchCondition.rule(SearchRule(field: .path, comparison: .beginsWith, value: path + "/"))
            refinements.append(SearchRefinement(
                title: "Exclude This Folder and Subfolders",
                condition: .group(SearchRuleGroup(mode: .none, conditions: [exactFolder, subfolders]))))
        }
        return refinements
    }

    func apply(to filters: inout SearchFilters) {
        if filters.group.mode != .all {
            filters.group = SearchRuleGroup(conditions: [.group(filters.group)])
        }
        filters.group.conditions.append(condition)
    }
}
