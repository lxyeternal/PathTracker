import Foundation
import CloudKit
import SwiftData
import CoreLocation
import os

/// 平行足迹 between friends. Each person keeps their footprint days in a zone of their own
/// iCloud, apart from the synced history, and shares that zone with the friends they invite.
/// Friends read each other's days and compare them on their own phones; nothing goes to a
/// server of ours. Only friends who share both ways see each other.
@MainActor
@Observable
final class ParallelSharing {
    static let shared = ParallelSharing()

    /// Someone the person shares footprints with, or who shares with them.
    struct Friend: Identifiable, Hashable {
        enum State { case mutual, theyShared, waitingForThem, invited }
        /// Their iCloud user record name, the same on both sides.
        let id: String
        var name: String
        var state: State
        /// Their zone in the shared database, once they share with this person.
        var zoneID: CKRecordZone.ID?
    }

    private(set) var friends: [Friend] = []
    private(set) var isLoading = false
    private(set) var lastError: String?
    /// Who just shared with this person, to offer sharing back.
    var justAccepted: Friend?
    /// An invitation link is being looked up, which takes a moment.
    private(set) var isOpeningInvite = false
    /// What came of opening an invitation, when there's no sharing back to offer: said once.
    var acceptNotice: AcceptNotice?

    struct AcceptNotice: Identifiable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// The person agreed to share their footprints (asked once, before the first invite).
    var hasConsented: Bool {
        get { UserDefaults.standard.bool(forKey: "parallel.consented") }
        set { UserDefaults.standard.set(newValue, forKey: "parallel.consented") }
    }

    /// Footprints are being shared with somebody, so new days should be uploaded.
    private var isSharing: Bool {
        get { UserDefaults.standard.bool(forKey: "parallel.sharing") }
        set { UserDefaults.standard.set(newValue, forKey: "parallel.sharing") }
    }

    let container = CKContainer.default()
    private var privateDB: CKDatabase { container.privateCloudDatabase }
    private var sharedDB: CKDatabase { container.sharedCloudDatabase }
    private let zoneID = CKRecordZone.ID(zoneName: "ParallelFootprints", ownerName: CKCurrentUserDefaultName)
    private static let recordType = "FootprintDay"
    private let log = Logger(subsystem: "PathTracker", category: "Parallel")
    @ObservationIgnored private var modelContainer: ModelContainer?
    @ObservationIgnored private var lastUpload = Date.distantPast
    @ObservationIgnored private var lastSummary = ""
    @ObservationIgnored private var lastInvite: (link: URL, at: Date)?
    /// The share as last seen with a link anyone can open, so inviting doesn't ask iCloud again.
    @ObservationIgnored private var readyShare: CKShare?
    /// iCloud refused to open up an older share; asking again each time only makes inviting slow.
    @ObservationIgnored private var upgradeRefused = false
    /// iCloud won't make a link anyone can open for this account at all: accounts in mainland
    /// China are refused "due to region". Friends are then invited by name, through Apple's
    /// own sharing screen. Remembered, so the next invitation doesn't try the link first.
    private(set) var linkRefused = UserDefaults.standard.bool(forKey: "parallel.linkRefused") {
        didSet { UserDefaults.standard.set(linkRefused, forKey: "parallel.linkRefused") }
    }

    private init() {}

    func attach(_ container: ModelContainer) { modelContainer = container }

    // MARK: Sharing mine

    /// The share of this person's footprint zone, made the first time; the days are uploaded
    /// before anyone is invited.
    func prepareShare() async throws -> CKShare {
        if let readyShare {
            startSharing()
            return readyShare
        }
        do {
            let share: CKShare
            if let existing = try await existingShare() {
                if existing.publicPermission == .none, !upgradeRefused, !linkRefused {
                    // Shares from before invitations went through a link anyone can forward.
                    existing.publicPermission = .readOnly
                    do {
                        let saved = try await privateDB.modifyRecords(saving: [existing], deleting: [])
                        share = try saved.saveResults[existing.recordID]?.get() as? CKShare ?? existing
                    } catch {
                        // iCloud can refuse to change an older share (one made through Apple's
                        // sharing screen carries single-use links). The share as it is still
                        // works for people invited by name; `replaceShare` makes a new one.
                        Diagnostics.record("parallel share kept private: \(error)")
                        upgradeRefused = true
                        share = try await existingShare() ?? existing
                    }
                } else {
                    share = existing
                }
            } else {
                share = try await makeShare()
            }
            if share.publicPermission != .none, share.url != nil { readyShare = share }
            Diagnostics.record("parallel share ready link=\(share.url != nil)")
            startSharing()
            return share
        } catch {
            log.error("Couldn't prepare the share: \(error.localizedDescription)")
            Diagnostics.record("parallel share failed \(error)")
            lastError = Self.describe(error)
            throw error
        }
    }

    /// Swaps a share that only lets in people invited by name for one with a link that can be
    /// sent anywhere. Friends on the old share have to open the new link to see this person again.
    func replaceShare() async throws -> CKShare {
        do {
            if let existing = try await existingShare() {
                let deleted = try await privateDB.modifyRecords(saving: [], deleting: [existing.recordID])
                _ = try deleted.deleteResults[existing.recordID]?.get()
            }
            let share = try await makeShare()
            readyShare = share
            upgradeRefused = false
            Diagnostics.record("parallel share replaced link=\(share.url != nil)")
            startSharing()
            return share
        } catch {
            Diagnostics.record("parallel share replace failed \(error)")
            lastError = Self.describe(error)
            throw error
        }
    }

    /// A new share of the footprint zone, with a link that can be forwarded in any chat app.
    /// Whoever opens it can accept, but nobody appears in the app until both have shared.
    private func makeShare() async throws -> CKShare {
        guard try await container.accountStatus() == .available else { throw CKError(.notAuthenticated) }
        // Each zone and record reports its own result; a failure there doesn't throw by itself.
        let zones = try await privateDB.modifyRecordZones(saving: [CKRecordZone(zoneID: zoneID)], deleting: [])
        _ = try zones.saveResults[zoneID]?.get()
        if !linkRefused {
            do {
                return try await saveShare(open: true)
            } catch {
                // Not being signed in, no network or no space would fail the same way again.
                guard Self.mayBeRefusedLink(error) else { throw error }
                Diagnostics.record("parallel share: link refused, inviting by name instead: \(error)")
            }
        }
        // Without a link: only the people invited by name can open it.
        let share = try await saveShare(open: false)
        linkRefused = true
        return share
    }

    private func saveShare(open: Bool) async throws -> CKShare {
        let made = CKShare(recordZoneID: zoneID)
        made[CKShare.SystemFieldKey.title] = String(localized: "漫迹 · 平行足迹", bundle: .appLanguage)
        made.publicPermission = open ? .readOnly : .none
        let saved = try await privateDB.modifyRecords(saving: [made], deleting: [])
        // The share as the server keeps it, with the link the invitation needs.
        guard let result = saved.saveResults[made.recordID], let stored = try result.get() as? CKShare else {
            throw CKError(.internalError)
        }
        return stored
    }

    /// Whether a share that failed to save might go through without its open link. The server
    /// says "Cannot perform action due to region" in words only, with no code of its own.
    nonisolated static func mayBeRefusedLink(_ error: Error) -> Bool {
        guard let error = error as? CKError else { return false }
        let certain: [CKError.Code] = [.notAuthenticated, .networkUnavailable, .networkFailure, .serviceUnavailable,
                                       .requestRateLimited, .zoneBusy, .quotaExceeded, .accountTemporarilyUnavailable]
        return !certain.contains(error.code)
    }

    /// The history goes up in the background: the invitation shouldn't wait for years of days
    /// to upload.
    private func startSharing() {
        isSharing = true
        Task {
            do { try await self.upload(force: true) } catch { self.lastError = Self.describe(error) }
        }
    }

    /// This person's share, or nil when there isn't one yet. Any other failure is thrown: a
    /// second share can't be made over one that's only out of reach.
    private func existingShare() async throws -> CKShare? {
        do {
            return try await privateDB.record(for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)) as? CKShare
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            return nil
        }
    }

    /// Uploads the days that changed since last time. Cheap to call: at most every few hours
    /// unless forced.
    func upload(force: Bool = false) async throws {
        guard isSharing, let modelContainer, force || Date().timeIntervalSince(lastUpload) > 6 * 3600 else { return }
        lastUpload = Date()
        let hidden = PrivacyZones.shared.zones.map(\.location)
        let days = await Task.detached(priority: .utility) { Self.myDays(in: modelContainer, hiddenZones: hidden) }.value

        var uploaded = Self.uploadedFingerprints
        let changed = days.values.filter { uploaded[$0.day] != $0.fingerprint }
        let gone = Set(uploaded.keys).subtracting(days.keys)
        let records = changed.map { day -> CKRecord in
            let record = CKRecord(recordType: Self.recordType, recordID: CKRecord.ID(recordName: "day-\(day.day)", zoneID: zoneID))
            record["day"] = day.day
            record["areas"] = day.areasData
            record["slots"] = day.slotsData
            return record
        }
        let deletions = gone.map { CKRecord.ID(recordName: "day-\($0)", zoneID: zoneID) }
        // CloudKit takes a few hundred at a time.
        var savedIDs = Set<CKRecord.ID>(), deletedIDs = Set<CKRecord.ID>()
        var firstError: Error?
        for start in stride(from: 0, to: max(records.count, deletions.count), by: 300) {
            let saving = Array(records.dropFirst(start).prefix(300))
            let deleting = Array(deletions.dropFirst(start).prefix(300))
            let results = try await privateDB.modifyRecords(saving: saving, deleting: deleting, savePolicy: .allKeys)
            for (id, result) in results.saveResults {
                switch result {
                case .success: savedIDs.insert(id)
                case .failure(let error): firstError = firstError ?? error
                }
            }
            for (id, result) in results.deleteResults {
                switch result {
                case .success: deletedIDs.insert(id)
                case .failure(let error): firstError = firstError ?? error
                }
            }
        }
        // Only what made it is remembered, so the rest goes again next time.
        for day in changed where savedIDs.contains(CKRecord.ID(recordName: "day-\(day.day)", zoneID: zoneID)) {
            uploaded[day.day] = day.fingerprint
        }
        for day in gone where deletedIDs.contains(CKRecord.ID(recordName: "day-\(day)", zoneID: zoneID)) {
            uploaded[day] = nil
        }
        Self.uploadedFingerprints = uploaded
        log.info("Uploaded \(savedIDs.count) days, removed \(deletedIDs.count)")
        if let firstError { throw firstError }
    }

    /// This person's footprint days, from the store.
    nonisolated static func myDays(in container: ModelContainer, hiddenZones: [CLLocation], homes: [Home] = Homes.stored) -> [String: FootprintDay] {
        let context = ModelContext(container)
        let stays = (try? context.fetch(FetchDescriptor<Stay>())) ?? []
        let chunks = (try? context.fetch(FetchDescriptor<TrackChunk>())) ?? []
        var hidden = hiddenZones
        hidden += stays.filter { ["home", "work", "school"].contains($0.categoryRaw ?? "") }.map(\.location)
        if let home = HomeBase.find(in: stays) { hidden.append(home.location) }
        hidden += homes.filter { !$0.isArea }.map(\.location)
        // Of a home known only by its town, wherever a night was spent there may be the house.
        let towns = homes.filter(\.isArea)
        hidden += stays.filter { stay in
            towns.contains { $0.location.distance(from: stay.location) <= HomeBases.awayDistance } && HomeList.nights(stay) > 0
        }.map(\.location)

        var sightings = stays.map { stay in
            FootprintDigest.Sighting(latitude: stay.latitude, longitude: stay.longitude, start: stay.arrival,
                                     end: stay.departure ?? Date(),
                                     timeZone: stay.timeZoneID.flatMap(TimeZone.init(identifier:)) ?? .current)
        }
        for chunk in chunks where chunk.mode != .flying {
            // A point every ten minutes is plenty for hour-long cells.
            var lastKept = Date.distantPast
            for point in chunk.points where point.timestamp.timeIntervalSince(lastKept) >= 600 {
                lastKept = point.timestamp
                sightings.append(FootprintDigest.Sighting(latitude: point.latitude, longitude: point.longitude,
                                                          start: point.timestamp, end: point.timestamp, timeZone: .current))
            }
        }
        return FootprintDigest.days(from: sightings, excluding: hidden)
    }

    private static var fingerprintsFile: URL {
        URL.applicationSupportDirectory.appending(path: "parallel-uploaded.json")
    }

    private static var uploadedFingerprints: [String: String] {
        get { (try? Data(contentsOf: fingerprintsFile)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:] }
        set {
            try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
            try? JSONEncoder().encode(newValue).write(to: fingerprintsFile, options: .atomic)
        }
    }

    /// The invite page on Waytrace's own site. When nil, invitations go out as plain iCloud links.
    static let invitePage = URL(string: "https://waytrace.cn/join.html")

    /// The invitation as a page of our own site, which WeChat and others show as a Waytrace
    /// card, and which passes on to the iCloud link. Nil when the share has no link yet.
    func inviteURL(for share: CKShare, from name: String?) -> URL? {
        guard let page = Self.invitePage, let link = share.url else { return nil }
        return Self.inviteURL(page: page, shareLink: link, from: name)
    }

    /// The page's address for one iCloud share link. Accounts in mainland China have their
    /// shares on icloud.com.cn, so the page is told which iCloud to send people to. A link
    /// from anywhere else isn't wrapped: it goes out as it is.
    nonisolated static func inviteURL(page: URL, shareLink: URL, from name: String?) -> URL? {
        let token = shareLink.lastPathComponent
        guard shareLink.pathComponents.contains("share"), !token.isEmpty, token != "/", token != "share",
              let host = shareLink.host()?.lowercased() else { return nil }
        var items = [URLQueryItem(name: "s", value: token)]
        if host == "icloud.com.cn" || host.hasSuffix(".icloud.com.cn") {
            items.append(URLQueryItem(name: "h", value: "cn"))
        } else if !(host == "icloud.com" || host.hasSuffix(".icloud.com")) {
            return nil
        }
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            items.append(URLQueryItem(name: "n", value: String(name.prefix(30))))
        }
        var components = URLComponents(url: page, resolvingAgainstBaseURL: false)
        components?.queryItems = items
        return components?.url
    }

    // MARK: Friends

    /// Works out who shares with whom: the people on this person's share, and the people
    /// whose footprint zones were shared with them.
    /// `keepingError` leaves the last failure on screen, for a refresh that follows one.
    func refresh(keepingError: Bool = false) async {
        isLoading = true
        defer { isLoading = false }
        if !keepingError { lastError = nil }
        var byID: [String: Friend] = [:]
        var invited = 0, zones = 0

        let mine = try? await privateDB.record(for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)) as? CKShare
        // Kept for the invite button, which then opens without waiting on iCloud.
        readyShare = mine.flatMap { $0.publicPermission != .none && $0.url != nil ? $0 : nil }
        if let share = mine {
            for participant in share.participants where participant.role != .owner {
                invited += 1
                guard let id = participant.userIdentity.userRecordID?.recordName else { continue }
                if let name = Self.givenName(of: participant.userIdentity) { Self.knownNames[id] = name }
                byID[id] = Friend(id: id, name: Self.name(for: id),
                                  state: participant.acceptanceStatus == .accepted ? .waitingForThem : .invited)
            }
        }
        do {
            for zone in try await sharedDB.allRecordZones() where zone.zoneID.zoneName == zoneID.zoneName {
                let ownerID = zone.zoneID.ownerName
                zones += 1
                let owner = (try? await sharedDB.record(for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone.zoneID)) as? CKShare)?.owner
                if let owner, let name = Self.givenName(of: owner.userIdentity) { Self.knownNames[ownerID] = name }
                var friend = byID[ownerID] ?? Friend(id: ownerID, name: Self.name(for: ownerID), state: .theyShared)
                friend.name = Self.name(for: ownerID)
                switch byID[ownerID]?.state {
                case .waitingForThem: friend.state = .mutual
                case .invited: friend.state = .invited
                default: friend.state = .theyShared
                }
                friend.zoneID = zone.zoneID
                byID[ownerID] = friend
            }
        } catch {
            lastError = Self.describe(error)
        }
        friends = byID.values.sorted { ($0.state == .mutual ? 0 : 1, $0.name) < ($1.state == .mutual ? 0 : 1, $1.name) }
        // Written when it changes: enough to tell, from a log, where two people got stuck.
        let summary = "parallel friends onMyShare=\(invited) sharedWithMe=\(zones) listed=\(friends.count) mutual=\(friends.count { $0.state == .mutual })"
        if summary != lastSummary { lastSummary = summary; Diagnostics.record(summary) }
        try? await upload()
    }

    /// A friend's footprint days, fetched from what they share. The last copy is kept on the
    /// phone, so the page opens at once and works offline.
    func days(of friend: Friend) async -> [FootprintDay] {
        let cached = Self.cachedDays(friend.id)
        guard let zoneID = friend.zoneID else { return cached }
        var days: [FootprintDay] = []
        var token: CKServerChangeToken?
        do {
            repeat {
                let changes = try await sharedDB.recordZoneChanges(inZoneWith: zoneID, since: token)
                for (_, result) in changes.modificationResultsByID {
                    guard let record = try? result.get().record, record.recordType == Self.recordType,
                          let day = record["day"] as? String else { continue }
                    days.append(FootprintDay(day: day, areasData: record["areas"] as? Data ?? Data(),
                                             slotsData: record["slots"] as? Data ?? Data()))
                }
                token = changes.changeToken
                if !changes.moreComing { break }
            } while true
        } catch {
            lastError = Self.describe(error)
            return cached
        }
        Self.cache(days, for: friend.id)
        return days
    }

    /// The iCloud share behind an invitation link: our invite page's address (opened as a
    /// universal link) or `waytrace://join`. Nil for any other link.
    nonisolated static func shareLink(fromInvite url: URL) -> URL? {
        let isPage = url.scheme == "https" && ["waytrace.cn", "www.waytrace.cn"].contains(url.host()?.lowercased() ?? "")
            && url.path() == "/join.html"
        let isScheme = url.scheme?.lowercased() == "waytrace" && url.host()?.lowercased() == "join"
        guard isPage || isScheme,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              let token = items.first(where: { $0.name == "s" })?.value,
              token.wholeMatch(of: /[A-Za-z0-9_-]{8,80}/) != nil else { return nil }
        let host = items.first(where: { $0.name == "h" })?.value == "cn" ? "www.icloud.com.cn" : "www.icloud.com"
        return URL(string: "https://\(host)/share/\(token)")
    }

    /// Opens an invitation that arrived as a link, without leaving the app: looks the share
    /// up and accepts it. Returns false when the link isn't an invitation.
    @discardableResult
    func open(invite url: URL) async -> Bool {
        guard let link = Self.shareLink(fromInvite: url) else { return false }
        // The same tap can arrive more than one way; it's opened once.
        guard !isOpeningInvite, lastInvite?.link != link || Date().timeIntervalSince(lastInvite?.at ?? .distantPast) > 5 else { return true }
        lastInvite = (link, Date())
        Diagnostics.record("parallel invite link opened")
        isOpeningInvite = true
        defer { isOpeningInvite = false }
        do {
            guard try await container.accountStatus() == .available else { throw CKError(.notAuthenticated) }
            let metadata = try await container.shareMetadata(for: link)
            await accept(metadata)
        } catch {
            Diagnostics.record("parallel invite link failed \(error)")
            acceptNotice = AcceptNotice(title: String(localized: "没能打开邀请", bundle: .appLanguage), message: Self.describe(error))
        }
        return true
    }

    /// Accepting an invitation someone sent. Whatever comes of it is said: the offer to share
    /// back, that they can already see each other, or why it didn't work.
    func accept(_ metadata: CKShare.Metadata) async {
        let ownerID = metadata.ownerIdentity.userRecordID?.recordName
        if let ownerID, let name = Self.givenName(of: metadata.ownerIdentity) { Self.knownNames[ownerID] = name }
        if metadata.participantRole == .owner {
            Diagnostics.record("parallel accept: own invitation")
            acceptNotice = AcceptNotice(title: String(localized: "这是你自己的邀请", bundle: .appLanguage),
                                        message: String(localized: "把这个链接发给朋友，由 Ta 来打开。", bundle: .appLanguage))
            return
        }
        do {
            if metadata.participantStatus != .accepted { _ = try await container.accept(metadata) }
            Diagnostics.record("parallel accept ok")
            await refresh()
            guard let friend = friends.first(where: { $0.id == ownerID }) else {
                acceptNotice = AcceptNotice(title: String(localized: "已接受邀请", bundle: .appLanguage),
                                            message: String(localized: "朋友的足迹还在路上，稍后在“平行足迹”里下拉刷新。", bundle: .appLanguage))
                return
            }
            if friend.state == .mutual {
                acceptNotice = AcceptNotice(title: String(localized: "你们已经互相共享了", bundle: .appLanguage),
                                            message: String(localized: "在“你的故事”里打开“平行足迹”，看看你和\(friend.name)的足迹在哪里交汇。", bundle: .appLanguage))
            } else {
                justAccepted = friend
            }
        } catch {
            Diagnostics.record("parallel accept failed \(error)")
            lastError = Self.describe(error)
            acceptNotice = AcceptNotice(title: String(localized: "没能接受邀请", bundle: .appLanguage), message: Self.describe(error))
        }
    }

    /// Stops sharing with one friend, both ways: they're taken off this person's share, and
    /// this person leaves theirs.
    func stop(_ friend: Friend) async {
        do {
            if let share = try? await privateDB.record(for: CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zoneID)) as? CKShare,
               let participant = share.participants.first(where: { $0.userIdentity.userRecordID?.recordName == friend.id }) {
                share.removeParticipant(participant)
                readyShare = nil
                let saved = try await privateDB.modifyRecords(saving: [share], deleting: [])
                _ = try saved.saveResults[share.recordID]?.get()
            }
            if let zone = friend.zoneID { _ = try await sharedDB.modifyRecordZones(saving: [], deleting: [zone]) }
            Self.cache([], for: friend.id)
        } catch {
            lastError = Self.describe(error)
        }
        await refresh()
    }

    /// Stops sharing with everyone and deletes the footprint days from iCloud.
    func stopAll() async {
        do {
            _ = try await privateDB.modifyRecordZones(saving: [], deleting: [zoneID])
            for friend in friends {
                if let zone = friend.zoneID { _ = try? await sharedDB.modifyRecordZones(saving: [], deleting: [zone]) }
                Self.cache([], for: friend.id)
            }
        } catch {
            lastError = Self.describe(error)
        }
        isSharing = false
        readyShare = nil
        upgradeRefused = false
        Self.uploadedFingerprints = [:]
        await refresh()
    }

    // MARK: Helpers

    /// The name iCloud gives for someone, when it gives one.
    private static func givenName(of identity: CKUserIdentity) -> String? {
        let name = identity.nameComponents.map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
            ?? identity.lookupInfo?.emailAddress ?? identity.lookupInfo?.phoneNumber
        return name.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    }

    /// The best name known for someone. iCloud doesn't always say, so names are remembered
    /// from whenever it did.
    private static func name(for id: String) -> String {
        knownNames[id] ?? String(localized: "一位朋友", bundle: .appLanguage)
    }

    private static var knownNames: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "parallel.names") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "parallel.names") }
    }

    private static func describe(_ error: Error) -> String {
        if let error = error as? CKError, error.code == .notAuthenticated {
            return String(localized: "需要登录 iCloud 才能使用平行足迹。", bundle: .appLanguage)
        }
        if let error = error as? CKError, [.networkUnavailable, .networkFailure, .serviceUnavailable, .requestRateLimited, .zoneBusy].contains(error.code) {
            return String(localized: "网络不可用，稍后再试。", bundle: .appLanguage)
        }
        if let error = error as? CKError, error.code == .quotaExceeded {
            return String(localized: "iCloud 储存空间已满，腾出一些空间后再试。", bundle: .appLanguage)
        }
        if let error = error as? CKError, [.unknownItem, .zoneNotFound, .participantMayNeedVerification].contains(error.code) {
            return String(localized: "这个邀请已经失效，请让朋友重新发一次。", bundle: .appLanguage)
        }
        if "\(error)".localizedCaseInsensitiveContains("due to region") {
            return String(localized: "你的 iCloud 账户所在的地区不支持这项操作。", bundle: .appLanguage)
        }
        return error.localizedDescription
    }

    private static func cacheFile(_ id: String) -> URL {
        URL.cachesDirectory.appending(path: "parallel-\(id.replacingOccurrences(of: "/", with: "_")).bin")
    }

    private static func cachedDays(_ id: String) -> [FootprintDay] {
        guard let rows = (try? Data(contentsOf: cacheFile(id))).flatMap({ try? PropertyListDecoder().decode([[Data]].self, from: $0) }) else { return [] }
        return rows.compactMap { row in
            guard row.count == 3, let day = String(data: row[0], encoding: .utf8) else { return nil }
            return FootprintDay(day: day, areasData: row[1], slotsData: row[2])
        }
    }

    private static func cache(_ days: [FootprintDay], for id: String) {
        let rows = days.map { [Data($0.day.utf8), $0.areasData, $0.slotsData] }
        try? PropertyListEncoder().encode(rows).write(to: cacheFile(id), options: .atomic)
    }
}
