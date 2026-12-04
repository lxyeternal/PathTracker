import Foundation

/// The app's own names and write-ups (sights for a lifetime, provinces, well-known cities,
/// virtual journeys) are kept in Simplified Chinese and English. Traditional Chinese is the
/// Chinese converted; Japanese comes from a table carried in the app, keyed by the Chinese,
/// and falls back to English for anything the table doesn't have.
enum ContentText {
    static func pick(_ chinese: String, _ english: String) -> String {
        switch appLocalization {
        case "zh-Hans": chinese
        case "zh-Hant": chinese.traditional
        case "ja": japanese[chinese] ?? english
        default: english
        }
    }

    /// The Japanese for one of the app's Chinese names, when the table has it.
    static func japanese(for chinese: String) -> String? { japanese[chinese] }

    private static let japanese: [String: String] = {
        guard let url = Bundle.main.url(forResource: "ContentJa", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let table = try? JSONDecoder().decode([String: String].self, from: data) else { return [:] }
        return table
    }()
}
