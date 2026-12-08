import Foundation

struct SpotlightAttributePreset: Identifiable {
    enum Category: String, CaseIterable {
        case common = "Common"
        case documents = "Documents"
        case media = "Images and Media"
    }

    enum ValueType {
        case text, number, date

        var operators: [SearchRuleOperator] {
            switch self {
            case .text: [.contains, .doesNotContain, .is, .isNot, .beginsWith, .endsWith]
            case .number: [.greaterThan, .lessThan, .is, .isNot]
            case .date: [.withinDays, .on, .before, .after]
            }
        }
    }

    let key: String
    let title: String
    let description: String
    let category: Category
    let valueType: ValueType
    let example: String
    var unit: String? = nil

    var id: String { key }

    static let authors = Self(
        key: "kMDItemAuthors", title: "Authors", description: "People credited with creating the item.",
        category: .common, valueType: .text, example: "Jane Smith")

    static let all: [Self] = [
        authors,
        Self(key: "kMDItemTitle", title: "Title", description: "The title stored in the item’s metadata.",
             category: .common, valueType: .text, example: "Annual report"),
        Self(key: "kMDItemKeywords", title: "Keywords", description: "Keywords recorded for the file.",
             category: .common, valueType: .text, example: "Planning"),
        Self(key: "kMDItemFinderComment", title: "Finder Comment", description: "The comment shown in Finder’s Get Info window.",
             category: .common, valueType: .text, example: "Review"),
        Self(key: "kMDItemWhereFroms", title: "Source", description: "A recorded source, such as a download URL or email sender.",
             category: .common, valueType: .text, example: "example.com"),
        Self(key: "kMDItemTextContent", title: "Indexed Text", description: "Text that Spotlight extracted from the file.",
             category: .documents, valueType: .text, example: "Renewal clause"),
        Self(key: "kMDItemNumberOfPages", title: "Page Count", description: "The number of pages in a document.",
             category: .documents, valueType: .number, example: "10", unit: "pages"),
        Self(key: "kMDItemContentCreationDate", title: "Content Created", description: "The creation date recorded in the item’s metadata.",
             category: .documents, valueType: .date, example: "7"),
        Self(key: "kMDItemPixelWidth", title: "Pixel Width", description: "The width of an image or video frame.",
             category: .media, valueType: .number, example: "1920", unit: "pixels"),
        Self(key: "kMDItemPixelHeight", title: "Pixel Height", description: "The height of an image or video frame.",
             category: .media, valueType: .number, example: "1080", unit: "pixels"),
        Self(key: "kMDItemAcquisitionModel", title: "Camera Model", description: "The device model recorded when the image was captured.",
             category: .media, valueType: .text, example: "iPhone"),
        Self(key: "kMDItemDurationSeconds", title: "Duration", description: "The length of an audio or video item in seconds.",
             category: .media, valueType: .number, example: "60", unit: "seconds"),
        Self(key: "kMDItemAlbum", title: "Album", description: "The album or collection named in the file’s metadata.",
             category: .media, valueType: .text, example: "Live recordings"),
    ]
}
