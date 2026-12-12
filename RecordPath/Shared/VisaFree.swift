import Foundation

/// Where a passport gets in without a visa, how long it may stay, and what has to be filled in
/// before going. Bundled for the passports of the places the app is offered in; compiled from
/// each country's published entry rules on the date in `updated`.
enum VisaFree {
    struct Destination: Decodable, Identifiable, Hashable {
        /// Region code.
        let to: String
        /// How long one visit may last; nil where no limit is stated.
        let days: Int?
        /// An electronic travel authorisation to get before flying, such as ESTA.
        let eta: String?
        /// An online arrival card to fill in before arriving, such as MDAC.
        let form: String?

        var id: String { to }
        var name: String { appLocale.localizedString(forRegionCode: to) ?? to }
        var continent: String? { Locale.Region(to).continent?.identifier }
    }

    private struct Bundle: Decodable {
        let updated: String
        let passports: [String: [Destination]]
    }

    private static let data: Bundle? = {
        guard let url = Foundation.Bundle.main.url(forResource: "VisaFree", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Bundle.self, from: data)
    }()

    /// The passports there is a list for.
    static var passports: Set<String> { Set(data.map { Array($0.passports.keys) } ?? []) }

    static func destinations(for passport: String) -> [Destination] {
        data?.passports[passport] ?? []
    }

    /// When the lists were last checked.
    static var updated: Date? {
        data.flatMap { try? Date($0.updated, strategy: .iso8601.year().month().day()) }
    }

    /// The passport the person holds: the nationality they chose, the one in the wallet, or,
    /// with nationality left on automatic, the country they've spent the most time in.
    @MainActor static var passport: String? {
        Nationality.code ?? TravelDocuments.shared.passport?.country ?? PlaceSummaries.shared.stamps.home
    }

    /// "Chinese Passport": China's own name for its passport rather than the region's, which
    /// the system gives as mainland China.
    static func passportName(_ code: String) -> String {
        if code == "CN" { return String(localized: "中国护照", bundle: .appLanguage) }
        return String(localized: "\(appLocale.localizedString(forRegionCode: code) ?? code)护照", bundle: .appLanguage)
    }

    /// Continents in the order the list shows them, by their UN M49 codes.
    static let continentOrder = ["142", "150", "019", "002", "009"]
}
