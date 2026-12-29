import Foundation
import SwiftData

/// What the person has that isn't in the database: documents, places to go, tickets, postcards,
/// hidden areas, the profile, and the small choices that would otherwise have to be made again.
/// How the phone in hand is set up (language, notifications, how to record) stays with the phone.
struct BackupExtras: Codable {
    var profile: AccountManager.Profile?
    var avatar: Data?
    var nationality: String?
    var passportTheme: String?
    var documents: [TravelDocument]?
    var zones: [PrivacyZone]?
    var homes: [Home]?
    var wishes: [WishPlace]?
    var tickets: [BlindBox.Ticket]?
    var mustSeeWishes: [String]?
    var mustSeeManual: [String]?
    var mustSeeDates: [String: Date]?
    var postcards: [Postcard]?
    var seenStamps: [String]?
    var markedSights: [[Double]]?
    var deletedPhotoVisits: [[Double]]?
    var loans: [DrawnRouteLoan.Record]?
    var dismissedGaps: String?
    var dismissedTrips: [String]?
    var visitMinutes: Int?
    var lastPhotoImport: Double?

    private static let mustSeeWishesKey = "mustSee.wishes", dismissedTripsKey = "foundTrips.dismissed", photoImportKey = "photoImport.lastRun"

    init() {}

    /// Each part is read on its own: one that can't be read is left out, not the rest with it.
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        func read<T: Decodable>(_ key: CodingKeys) -> T? { (try? values.decodeIfPresent(T.self, forKey: key)) ?? nil }
        profile = read(.profile)
        avatar = read(.avatar)
        nationality = read(.nationality)
        passportTheme = read(.passportTheme)
        documents = read(.documents)
        zones = read(.zones)
        homes = read(.homes)
        wishes = read(.wishes)
        tickets = read(.tickets)
        mustSeeWishes = read(.mustSeeWishes)
        mustSeeManual = read(.mustSeeManual)
        mustSeeDates = read(.mustSeeDates)
        postcards = read(.postcards)
        seenStamps = read(.seenStamps)
        markedSights = read(.markedSights)
        deletedPhotoVisits = read(.deletedPhotoVisits)
        loans = read(.loans)
        dismissedGaps = read(.dismissedGaps)
        dismissedTrips = read(.dismissedTrips)
        visitMinutes = read(.visitMinutes)
        lastPhotoImport = read(.lastPhotoImport)
    }

    @MainActor
    static func current(account: AccountManager) -> BackupExtras {
        let defaults = UserDefaults.standard
        var extras = BackupExtras()
        extras.profile = account.backupProfile
        extras.avatar = account.avatarData
        extras.nationality = Nationality.code
        extras.passportTheme = PassportStyle.shared.hasChosen ? PassportStyle.shared.theme.rawValue : nil
        extras.documents = TravelDocuments.shared.all
        extras.zones = PrivacyZones.shared.zones
        extras.homes = Homes.shared.all
        extras.wishes = WishPlaces.shared.all
        extras.tickets = BlindBoxStore.shared.tickets
        extras.mustSeeWishes = list(mustSeeWishesKey)
        extras.mustSeeManual = MustSeeProgress.shared.manual.sorted()
        extras.mustSeeDates = MustSeeMemories.shared.dates
        extras.postcards = PostcardMail.all
        extras.seenStamps = SeenStamps.all
        extras.markedSights = UserMarkedSights.rows
        extras.deletedPhotoVisits = DeletedPhotoVisits.rows
        extras.loans = DrawnRouteLoan.records()
        extras.dismissedGaps = defaults.string(forKey: DismissedGaps.key)
        extras.dismissedTrips = list(dismissedTripsKey)
        extras.visitMinutes = defaults.object(forKey: VisitRule.key) as? Int
        extras.lastPhotoImport = defaults.object(forKey: photoImportKey) as? Double
        return extras
    }

    /// Adds what is missing. After the trips are back, which the postcards belong to.
    @MainActor
    func restore(account: AccountManager, tripIDs: [UUID: UUID], context: ModelContext) async {
        let defaults = UserDefaults.standard
        if let profile { account.restore(profile, avatar: avatar) }
        if Nationality.code == nil, let nationality {
            Nationality.code = nationality
            PlaceSummaries.shared.refresh()
        }
        if !PassportStyle.shared.hasChosen, let theme = passportTheme.flatMap(PassportTheme.init(rawValue:)) {
            PassportStyle.shared.theme = theme
            PassportStyle.shared.hasChosen = true
        }
        PrivacyZones.shared.restore(zones ?? [])
        Homes.shared.restore(homes ?? [])
        TravelDocuments.shared.restore(documents ?? [])
        WishPlaces.shared.restore(wishes ?? [])
        BlindBoxStore.shared.restore(tickets ?? [])
        Self.add(mustSeeWishes, to: Self.mustSeeWishesKey)
        MustSeeProgress.shared.restore(manual: mustSeeManual ?? [])
        MustSeeMemories.shared.restore(dates: mustSeeDates ?? [:])
        SeenStamps.insert(seenStamps ?? [])
        UserMarkedSights.restore(markedSights ?? [])
        DeletedPhotoVisits.restore(deletedPhotoVisits ?? [])
        DrawnRouteLoan.restore(loans ?? [])
        Self.add(dismissedTrips, to: Self.dismissedTripsKey)
        if let dismissedGaps, !dismissedGaps.isEmpty {
            let here = defaults.string(forKey: DismissedGaps.key) ?? ""
            defaults.set(DismissedGaps.ids(in: here).reduce(dismissedGaps) { DismissedGaps.adding($1, to: $0) }, forKey: DismissedGaps.key)
        }
        if defaults.object(forKey: VisitRule.key) == nil, let visitMinutes { defaults.set(visitMinutes, forKey: VisitRule.key) }
        if let lastPhotoImport, defaults.double(forKey: Self.photoImportKey) < lastPhotoImport { defaults.set(lastPhotoImport, forKey: Self.photoImportKey) }
        await PostcardMail.restore(postcards ?? [], tripIDs: tripIDs) { id in
            (try? context.fetch(FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id })))?.first?.title
        }
    }

    // MARK: Lists kept as one text, with commas between

    private static func list(_ key: String) -> [String] {
        (UserDefaults.standard.string(forKey: key) ?? "").split(separator: ",").map(String.init)
    }

    private static func add(_ kept: [String]?, to key: String) {
        guard let kept, !kept.isEmpty else { return }
        UserDefaults.standard.set(Set(list(key)).union(kept).sorted().joined(separator: ","), forKey: key)
    }
}
