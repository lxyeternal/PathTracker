import Foundation
import CoreLocation
import CoreMotion
import MapKit
import SwiftData
import os

/// Names each stay: country and city from reverse geocoding, and the nearest point of
/// interest from MapKit, flagging well-known landmarks. Runs one request at a time to
/// stay within Apple's geocoding limits and retries later when offline.
@MainActor
final class PlaceTagger {
    private let context: ModelContext
    private var isRunning = false
    private var needsAnotherPass = false
    /// Told about each place once it has been named.
    var onTagged: ((Stay) -> Void)?
    /// Told once a batch of photo visits has been named, since one call per photo would be thousands.
    var onPhotosTagged: (() -> Void)?
    private let log = Logger(subsystem: "PathTracker", category: "PlaceTagger")
    private let pedometer = CMPedometer()
    /// The best GPS accuracy seen while each recorded stay was found, by stay id. Only kept
    /// in memory: a stay named after a relaunch goes by its steps alone.
    private var fixAccuracy: [UUID: CLLocationAccuracy] = [:]

    func noteAccuracy(_ accuracy: CLLocationAccuracy, for stay: Stay) {
        guard accuracy > 0 else { return }
        fixAccuracy[stay.id] = min(fixAccuracy[stay.id] ?? .infinity, accuracy)
    }

    enum SightVisit {
        /// Steps from ten minutes before arriving until leaving: a few to walk in, more to
        /// walk around a park or a lake.
        static let steps = 50
        static let largeSightSteps = 300
        /// A sight 50 m away can't be told from one across the road with a worse fix.
        static let accuracy: CLLocationAccuracy = 30
        static let lead: TimeInterval = 10 * 60
    }

    /// Whether a recorded stay was a visit to a sight: walked to and around on foot, with a
    /// good fix. Sitting in a subway train or a bus at a stop counts no steps; underground the
    /// fix is poor. Unknown steps (no Motion permission, older than a week) don't hold it back.
    nonisolated static func visitedOnFoot(steps: Int?, accuracy: CLLocationAccuracy?, large: Bool) -> Bool {
        if let accuracy, accuracy > SightVisit.accuracy { return false }
        guard let steps else { return true }
        return steps >= (large ? SightVisit.largeSightSteps : SightVisit.steps)
    }

    private func reachedOnFoot(_ stay: Stay, sight: MKMapItem) async -> Bool {
        // Imported tracks and visits put in by hand have no steps to go by.
        guard stay.sourceRaw == nil else { return true }
        let large = PlaceCategory.isLargeSight(category: sight.pointOfInterestCategory, name: sight.name)
        let steps = await MotionClassifier.steps(from: stay.arrival.addingTimeInterval(-SightVisit.lead),
                                                 to: stay.departure ?? Date(), with: pedometer)
        let accuracy = fixAccuracy[stay.id]
        let visited = Self.visitedOnFoot(steps: steps, accuracy: accuracy, large: large)
        Diagnostics.record("sight \(visited ? "kept" : "skipped") large=\(large) steps=\(steps.map(String.init) ?? "?") accuracy=\(accuracy.map { String(Int($0)) } ?? "?")")
        return visited
    }

    init(context: ModelContext) {
        self.context = context
        retagMisnamedCities()
        retryFailedIfDue()
    }

    /// A place that couldn't be named (no network abroad, Apple's limit reached during a big
    /// photo import) used to stay unnamed until the user found the button in Settings, so a
    /// trip to Thailand could leave no country and no stamp. They're tried again twice a day.
    private func retryFailedIfDue() {
        let key = "tagger.lastFailedRetry"
        let last = UserDefaults.standard.double(forKey: key)
        guard Date().timeIntervalSince1970 - last > 12 * 3600 else { return }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: key)
        let failed = TagState.failed.rawValue
        let stays = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == failed }))) ?? []
        guard !stays.isEmpty else { return }
        for stay in stays { stay.tagState = .pending }
        try? context.save()
        Diagnostics.record("tagger retry failed=\(stays.count)")
    }

    /// Earlier versions stored a whole Chinese address ("中国上海市上海") or a Hong Kong district
    /// as the city. Those places are named again, once.
    private func retagMisnamedCities() {
        let key = "tagger.retaggedCities.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let stays = (try? context.fetch(FetchDescriptor<Stay>())) ?? []
        for stay in stays where (stay.city?.hasPrefix("中国") ?? false) || stay.countryCode == "HK" || stay.countryCode == "MO" {
            stay.tagState = .pending
        }
        try? context.save()
        UserDefaults.standard.set(true, forKey: key)
    }

    func enqueue() {
        guard !isRunning else { needsAnotherPass = true; return }
        isRunning = true
        Task {
            repeat {
                needsAnotherPass = false
                await processPending()
            } while needsAnotherPass
            isRunning = false
        }
    }

    private func processPending() async {
        // Places just recorded come first. A photo import can take hours to name, and today's
        // places used to wait behind it reading "正在识别地点…" all the while.
        switch await tagRecorded() {
        case .stopped: return
        case .more: needsAnotherPass = true; return
        case .none: break
        }
        guard await processPendingPhotos() else { return }
        await fillTimeZones()
        await localizeNames()
        readableCities()
    }

    /// Cities named before names in a script the app can't show ("อ.ถลาง") gave way to the
    /// well-known city nearby: renamed once, with no lookups.
    private func readableCities() {
        let key = "tagger.readableCities.v2.\(appLocalization)"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        let tagged = TagState.tagged.rawValue
        let all = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == tagged && $0.city != nil }))) ?? []
        var renamed: [String: String] = [:]
        var changed = 0
        for stay in all {
            guard let old = stay.city else { continue }
            let name = CityName.readable(old, at: stay.location, in: stay.countryCode)
            guard name != old else { continue }
            stay.city = name
            changed += 1
            // A country's name stood for many places: a trip isn't renamed after one of them.
            if let name, !CityName.isCountry(old, code: stay.countryCode) { renamed[old] = name }
        }
        // A trip named after one of them takes the new name too.
        if !renamed.isEmpty {
            for trip in (try? context.fetch(FetchDescriptor<Trip>())) ?? [] {
                for (old, name) in renamed where trip.title == String(localized: "\(old)之旅", bundle: .appLanguage) {
                    trip.title = String(localized: "\(name)之旅", bundle: .appLanguage)
                }
            }
        }
        if changed > 0 { try? context.save() }
        UserDefaults.standard.set(true, forKey: key)
        Diagnostics.record("readable cities renamed=\(changed)")
    }

    private enum Recorded { case none, more, stopped }

    private var hasRecordedPending: Bool {
        let pending = TagState.pending.rawValue
        return ((try? context.fetchCount(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == pending && $0.sourceRaw == nil }))) ?? 0) > 0
    }

    /// Names recorded places waiting for it, newest first, a batch at a time. `.stopped` when
    /// there's no network or Apple's limit holds: nothing else will get through either.
    private func tagRecorded() async -> Recorded {
        let pending = TagState.pending.rawValue
        var descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == pending && $0.sourceRaw == nil },
                                               sortBy: [SortDescriptor(\.arrival, order: .reverse)])
        descriptor.fetchLimit = 120
        guard let stays = try? context.fetch(descriptor), !stays.isEmpty else { return .none }

        for stay in stays {
            if Self.isGone(stay) { continue }
            let outcome = await tagPatiently(stay)
            try? context.save()
            if outcome != .done { return .stopped }
            if !Self.isGone(stay) { onTagged?(stay) }
            // Up to three map requests per place; stay well under Apple's rate limit.
            try? await Task.sleep(for: .milliseconds(2000))
        }
        return .more
    }

    /// Places named before time zones were kept get theirs: one lookup per one-degree area,
    /// shared by every place in it, and only a few areas each time the queue is empty.
    private func fillTimeZones() async {
        let tagged = TagState.tagged.rawValue
        let missing = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == tagged && $0.timeZoneID == nil }))) ?? []
        guard !missing.isEmpty else { return }
        func area(_ stay: Stay) -> String { "\(Int(stay.latitude.rounded(.down))),\(Int(stay.longitude.rounded(.down)))" }
        // The zones known already, read from every place in the background.
        let container = context.container
        var zones = await Task.detached(priority: .utility) {
            var known = FetchDescriptor<Stay>(predicate: #Predicate { $0.timeZoneID != nil })
            known.propertiesToFetch = [\.latitude, \.longitude, \.timeZoneID]
            var zones: [String: String] = [:]
            for stay in (try? ModelContext(container).fetch(known)) ?? [] {
                if let zone = stay.timeZoneID { zones["\(Int(stay.latitude.rounded(.down))),\(Int(stay.longitude.rounded(.down)))"] = zone }
            }
            return zones
        }.value

        var lookups = 0
        for stay in missing {
            if Self.isGone(stay) { continue }
            let key = area(stay)
            if zones[key] == nil, lookups < 12, let request = MKReverseGeocodingRequest(location: stay.location) {
                lookups += 1
                do {
                    if let zone = try await request.mapItems.first?.timeZone?.identifier { zones[key] = zone }
                } catch let error as NSError where Self.isThrottled(error) {
                    break
                } catch {}
                try? await Task.sleep(for: .milliseconds(1500))
                if Self.isGone(stay) { continue }
            }
            if let zone = zones[key] { stay.timeZoneID = zone }
        }
        try? context.save()
        Diagnostics.record("timeZones filled lookups=\(lookups) missing=\(missing.count)")
    }

    /// Names are stored in the language they were looked up in, so a phone that changed language,
    /// or places named before lookups asked for the app's language, read "Beijing" in a Chinese
    /// app. Those are looked up again, once per language. Only the names change: nothing here
    /// announces a place as new. Photo visits copy a named neighbour, as they do when first named.
    private func localizeNames() async {
        let key = "tagger.namesLanguage"
        // "zh" and "en" are what earlier versions stored for Simplified Chinese and English.
        let language = ["zh-Hans": "zh"][appLocalization] ?? appLocalization
        guard UserDefaults.standard.string(forKey: key) != language else { return }
        func fits(_ name: String?) -> Bool { name.map(CityNames.fitsAppLanguage) ?? true }

        let tagged = TagState.tagged.rawValue
        let all = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == tagged },
                                                            sortBy: [SortDescriptor(\.arrival, order: .reverse)]))) ?? []
        for stay in all {
            if let city = stay.city, let street = stay.street, street.hasPrefix(city + city) { stay.street = String(street.dropFirst(city.count)) }
            // Simplified names in a Traditional app, or the other way round, are rewritten
            // here: the same name in the other script needs no lookup.
            if let name = stay.city.flatMap({ CityNames.inAppScript($0, countryCode: stay.countryCode) }) { stay.city = name }
            if let name = stay.country.flatMap({ CityNames.inAppScript($0, countryCode: stay.countryCode) }) { stay.country = name }
            if let name = stay.region.flatMap({ CityNames.inAppScript($0, countryCode: stay.countryCode) }) { stay.region = name }
            if let name = stay.street.flatMap({ CityNames.inAppScript($0, countryCode: stay.countryCode) }) { stay.street = name }
        }
        var named = PhotoGrid()
        var lookups = 0
        defer { try? context.save() }
        for stay in all where !fits(stay.city) || !fits(stay.country) {
            if Self.isGone(stay) { continue }
            // A place recorded meanwhile is named first; this picks up again after it.
            if hasRecordedPending { needsAnotherPass = true; return }
            if stay.cameInBulk, let neighbour = named.nearest(to: stay, within: 3_000) {
                stay.country = neighbour.country
                stay.city = neighbour.city
                stay.region = neighbour.region
                continue
            }
            guard let request = MKReverseGeocodingRequest(location: stay.location) else { continue }
            request.preferredLocale = appLocale
            do {
                let item = try await request.mapItems.first
                if Self.isGone(stay) { continue }
                if let item, let address = item.addressRepresentations {
                    Self.applyNames(of: item, address: address, to: stay)
                    named.add(stay)
                }
            } catch let error as NSError where Self.isThrottled(error) || error.domain == NSURLErrorDomain
                        || (error.domain == MKErrorDomain && error.code == Int(MKError.serverFailure.rawValue)) {
                // Picked up again from where the names still don't fit, next time.
                Diagnostics.record("names language \(language) paused after \(lookups)")
                return
            } catch {}
            lookups += 1
            if lookups % 10 == 0 { try? context.save() }
            try? await Task.sleep(for: .milliseconds(2000))
        }
        UserDefaults.standard.set(language, forKey: key)
        Diagnostics.record("names language \(language) lookups=\(lookups)")
    }

    private static func applyNames(of item: MKMapItem, address: MKAddressRepresentations, to stay: Stay) {
        stay.country = address.regionName
        stay.city = CityName.of(item, at: stay.location)
        stay.region = address.cityWithContext
        stay.street = CityName.street(item.address?.shortAddress, name: item.name, city: address.cityName)
    }

    /// Photo visits can number in the thousands. Named places go into a grid of ~3 km cells
    /// held in memory; a visit with a named neighbour copies its city and country, and only
    /// one visit per empty area is sent to the geocoder. Saves are batched so the screens
    /// showing places don't redraw thousands of times.
    /// False when it had to stop for want of network or Apple's leave.
    private func processPendingPhotos() async -> Bool {
        let pending = TagState.pending.rawValue, tagged = TagState.tagged.rawValue
        let waiting = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == pending && $0.sourceRaw != nil },
                                                                 sortBy: [SortDescriptor(\.arrival, order: .reverse)]))) ?? []
        let consolidatedKey = "photoImport.consolidated.v1"
        guard !waiting.isEmpty else {
            // Libraries imported before same-day visits were merged get merged once.
            if !UserDefaults.standard.bool(forKey: consolidatedKey) {
                _ = await PhotoFootprints.consolidate(in: context)
                UserDefaults.standard.set(true, forKey: consolidatedKey)
            }
            return true
        }
        let named = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == tagged && $0.countryCode != nil }))) ?? []
        var grid = PhotoGrid()
        named.forEach { grid.add($0) }

        var unnamed: [Stay] = []
        for (index, stay) in waiting.enumerated() {
            if Self.isGone(stay) { continue }
            // Copies don't go back into the grid, so a name can't creep from one visit to the next.
            if let neighbour = grid.nearest(to: stay, within: 3_000) {
                stay.copyPlace(from: neighbour)
            } else {
                unnamed.append(stay)
            }
            if index % 400 == 399 {
                try? context.save()
                await Task.yield()
            }
        }
        try? context.save()
        onPhotosTagged?()

        var geocoded = 0
        var finished = true
        for stay in unnamed {
            // Somewhere recorded while this runs doesn't wait for the rest of the library.
            if hasRecordedPending, await tagRecorded() == .stopped { finished = false; break }
            if Self.isGone(stay) { continue }
            if let neighbour = grid.nearest(to: stay, within: 3_000) {
                // Named by a visit geocoded a moment ago.
                stay.copyPlace(from: neighbour)
                continue
            }
            let outcome = await tagPatiently(stay, lookForNeighbour: false)
            if outcome != .done { finished = false; break }
            if !Self.isGone(stay), stay.countryCode != nil { grid.add(stay) }
            geocoded += 1
            // Every save redraws whatever shows places; a dozen at a time is plenty.
            if geocoded % 12 == 0 { try? context.save() }
            try? await Task.sleep(for: .milliseconds(1300))
        }
        try? context.save()
        _ = await PhotoFootprints.consolidate(in: context)
        UserDefaults.standard.set(true, forKey: consolidatedKey)
        onPhotosTagged?()
        Diagnostics.record("photoTag named=\(waiting.count - unnamed.count) geocoded=\(unnamed.count)")
        return finished
    }

    private enum Outcome { case done, offline, throttled }

    /// Apple allows about fifty lookups a minute. Past that it refuses for a while, which
    /// isn't a reason to give up on a place: wait a minute and ask again.
    private func tagPatiently(_ stay: Stay, lookForNeighbour: Bool = true) async -> Outcome {
        var outcome = await tag(stay, lookForNeighbour: lookForNeighbour)
        var attempts = 0
        while outcome == .throttled, attempts < 5 {
            attempts += 1
            try? await Task.sleep(for: .seconds(60))
            if Self.isGone(stay) { return .done }
            outcome = await tag(stay, lookForNeighbour: lookForNeighbour)
        }
        return outcome
    }

    /// A place can be deleted while a lookup for it is under way; it mustn't be touched after.
    private static func isGone(_ stay: Stay) -> Bool { stay.modelContext == nil || stay.isDeleted }

    private static func isThrottled(_ error: NSError) -> Bool {
        if error.domain == MKErrorDomain, error.code == Int(MKError.loadingThrottled.rawValue) { return true }
        if error.domain == "GEOErrorDomain", error.code == -3 { return true }
        if let underlying = error.userInfo[NSUnderlyingErrorKey] as? NSError { return isThrottled(underlying) }
        return false
    }

    /// Places that came only from photos carry just their city's name, so several frequent
    /// spots in one city would all read "新加坡". The few shown as frequent places get a real
    /// name: the point of interest there, else the street. Each is looked up once.
    func nameFrequentPlaces(_ stays: [Stay]) {
        let unnamed = stays.filter { $0.customName == nil && $0.placeName == nil && $0.street == nil }
        guard !unnamed.isEmpty, !isNamingFrequent else { return }
        isNamingFrequent = true
        Task {
            defer { isNamingFrequent = false }
            for stay in unnamed {
                if Self.isGone(stay) { continue }
                let item = await nearestPointOfInterest(around: stay.location, radius: 150, filter: .includingAll,
                                                        excluding: PlaceCategory.utilityCategories)
                if Self.isGone(stay) { continue }
                if let item {
                    stay.placeName = item.name
                    if stay.categoryRaw == nil { stay.categoryRaw = item.pointOfInterestCategory?.rawValue }
                } else if await tagPatiently(stay, lookForNeighbour: false) != .done {
                    return
                }
                try? context.save()
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }

    private var isNamingFrequent = false

    private func tag(_ stay: Stay, lookForNeighbour: Bool = true) async -> Outcome {
        let location = stay.location
        // Photo visits can number in the thousands: take the city from a named place close by
        // when there is one, and don't look for points of interest.
        if stay.cameInBulk, lookForNeighbour {
            if let neighbour = nearestTagged(to: stay, within: 3_000) {
                stay.country = neighbour.country
                stay.countryCode = neighbour.countryCode
                stay.city = neighbour.city
                stay.region = neighbour.region
                stay.timeZoneID = neighbour.timeZoneID
                stay.tagState = .tagged
                return .done
            }
        }
        do {
            guard let request = MKReverseGeocodingRequest(location: location) else { return .done }
            request.preferredLocale = appLocale
            let item = try await request.mapItems.first
            if Self.isGone(stay) { return .done }
            if let item, let address = item.addressRepresentations {
                stay.countryCode = address.region?.identifier
                Self.applyNames(of: item, address: address, to: stay)
            }
            if let zone = item?.timeZone?.identifier { stay.timeZoneID = zone }
        } catch let error as NSError where Self.isThrottled(error) {
            Diagnostics.record("geocode throttled")
            return .throttled
        } catch let error as NSError where error.domain == NSURLErrorDomain
                    || (error.domain == MKErrorDomain && error.code == Int(MKError.serverFailure.rawValue)) {
            Diagnostics.record("geocode offline")
            return .offline
        } catch {
            log.error("Geocoding failed: \(error.localizedDescription)")
            Diagnostics.record("geocode failed \(error.localizedDescription)")
        }
        guard !Self.isGone(stay) else { return .done }
        Self.fillCountryOffline(stay)

        if stay.cameInBulk {
            stay.tagState = stay.country == nil ? .failed : .tagged
            return .done
        }

        // Home, school and overnight stays are never sightseeing, even next to a famous sight.
        let personal = PlaceCategory.chosenRawValues.contains(stay.categoryRaw ?? "")
        let overnight = stay.departure.map { $0.timeIntervalSince(stay.arrival) > 6 * 3600 } ?? false
        if !personal, UserMarkedSights.contains(stay) {
            // The user called this a sight; keep it one on every visit.
            if stay.categoryRaw == nil { stay.categoryRaw = MKPointOfInterestCategory.landmark.rawValue }
            stay.isLandmark = true
        } else if !personal, !overnight, let landmark = await nearestLandmark(around: location),
                  await reachedOnFoot(stay, sight: landmark) {
            guard !Self.isGone(stay) else { return .done }
            stay.placeName = landmark.name
            stay.categoryRaw = landmark.pointOfInterestCategory?.rawValue
            stay.isLandmark = true
        } else if let item = await nearestPointOfInterest(around: location, radius: 90, filter: .includingAll,
                                                          excluding: PlaceCategory.utilityCategories) {
            guard !Self.isGone(stay) else { return .done }
            stay.placeName = item.name
            if stay.categoryRaw == nil { stay.categoryRaw = item.pointOfInterestCategory?.rawValue }
        }
        guard !Self.isGone(stay) else { return .done }
        stay.tagState = stay.country == nil ? .failed : .tagged
        return .done
    }

    /// When Apple had nothing to say about a place (as it often hasn't, from mainland China,
    /// about one abroad), its country still comes from the outlines the app carries, and its
    /// city from the well-known cities the app knows, when it's near one.
    static func fillCountryOffline(_ stay: Stay) {
        if stay.city == nil, let city = WorldCities.near(stay.location) {
            stay.city = ContentText.pick(city.chinese, city.english)
        }
        guard stay.countryCode == nil, let code = CountryLookup.code(at: stay.coordinate) else { return }
        stay.countryCode = code
        if stay.country == nil { stay.country = appLocale.regionName(code) }
        Diagnostics.count("countryOffline")
    }

    private func nearestTagged(to stay: Stay, within radius: CLLocationDistance) -> Stay? {
        let tagged = TagState.tagged.rawValue
        let candidates = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == tagged && $0.countryCode != nil }))) ?? []
        let near = candidates
            .map { ($0, $0.location.distance(from: stay.location)) }
            .filter { $0.1 <= radius }
        // Near a border (澳门 beside 珠海, 罗湖 beside 深圳) neighbours disagree; look it up instead.
        guard Set(near.compactMap { $0.0.countryCode }).count <= 1 else { return nil }
        return near.min { $0.1 < $1.1 }?.0
    }

    /// Nearby-POI search works well in most of the world but returns little in mainland China,
    /// where a keyword search for sights finds them. Either way a sight counts only within its
    /// reach of its map point: 50 m, or 300 m for a park, a lake or an old town. The search can
    /// also wander to another country entirely, so results are always held to it.
    private func nearestLandmark(around location: CLLocation) async -> MKMapItem? {
        func nearest(_ items: [MKMapItem]) -> MKMapItem? {
            items
                .filter { PlaceCategory.isSight($0.pointOfInterestCategory) }
                .map { ($0, $0.location.distance(from: location)) }
                .filter { $0.1 <= PlaceCategory.reach(category: $0.0.pointOfInterestCategory, name: $0.0.name) }
                .min { PlaceCategory.rankingScore($0.0.pointOfInterestCategory, distance: $0.1)
                        < PlaceCategory.rankingScore($1.0.pointOfInterestCategory, distance: $1.1) }?.0
        }
        let nearby = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: PlaceCategory.largeSightRadius)
        nearby.pointOfInterestFilter = MKPointOfInterestFilter(including: PlaceCategory.landmarkCategories)
        if let items = try? await MKLocalSearch(request: nearby).start().mapItems, let item = nearest(items) {
            return item
        }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = "景点"
        request.resultTypes = .pointOfInterest
        request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 1000, longitudinalMeters: 1000)
        guard let response = try? await MKLocalSearch(request: request).start() else { return nil }
        return nearest(response.mapItems)
    }

    private func nearestPointOfInterest(around location: CLLocation, radius: CLLocationDistance,
                                        filter: MKPointOfInterestFilter,
                                        excluding excluded: Set<MKPointOfInterestCategory> = []) async -> MKMapItem? {
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: radius)
        request.pointOfInterestFilter = filter
        guard let response = try? await MKLocalSearch(request: request).start() else { return nil }
        return response.mapItems
            .filter { item in item.pointOfInterestCategory.map { !excluded.contains($0) } ?? true }
            .map { ($0, $0.location.distance(from: location)) }
            .filter { $0.1 <= radius }
            // The tower itself beats the café or event venue inside it, unless it is much farther.
            .min { PlaceCategory.rankingScore($0.0.pointOfInterestCategory, distance: $0.1)
                    < PlaceCategory.rankingScore($1.0.pointOfInterestCategory, distance: $1.1) }?.0
    }

    /// Spots known only by their city (what photos bring in) get the place or street they
    /// were at, a few at a time when a page listing them opens, so Apple's limit on lookups
    /// holds; the rest wait for the next time. Each group is one spot's visits.
    func nameSpots(_ groups: [[Stay]], limit: Int = 24) async {
        var queue = Array(groups.prefix(limit))
        var named = 0
        var waits = 0
        while !queue.isEmpty, !Task.isCancelled {
            let group = queue[0]
            guard let stay = group.max(by: { $0.arrival < $1.arrival }), !Self.isGone(stay),
                  let request = MKReverseGeocodingRequest(location: stay.location) else { queue.removeFirst(); continue }
            request.preferredLocale = appLocale
            do {
                let item = try await request.mapItems.first
                queue.removeFirst()
                guard let item else { continue }
                let poi = await nearestPointOfInterest(around: stay.location, radius: 60, filter: .includingAll,
                                                       excluding: PlaceCategory.utilityCategories)
                let street = Self.spotStreet(item)
                for visit in group where !Self.isGone(visit) && visit.placeName == nil && visit.customName == nil {
                    if let poi, let name = poi.name {
                        visit.placeName = name
                        if visit.categoryRaw == nil { visit.categoryRaw = poi.pointOfInterestCategory?.rawValue }
                    }
                    if visit.street == nil { visit.street = street }
                }
                named += 1
                if named % 4 == 0 { try? context.save() }
                try? await Task.sleep(for: .milliseconds(1200))
            } catch let error as NSError where Self.isThrottled(error) {
                // Apple asked for a pause: wait while the page is still open, a few times at most.
                waits += 1
                guard waits <= 4 else { break }
                try? await Task.sleep(for: .seconds(20))
            } catch {
                queue.removeFirst()
            }
        }
        try? context.save()
        Diagnostics.record("named \(named) spots, \(queue.count) left")
    }

    /// The street a spot was on, without the city in front ("西安市 含元路 342 号" reads
    /// "含元路 342 号" on the city's page); nil when the lookup gave no more than the country,
    /// province or city ("中国四川"), which would name nothing.
    static func spotStreet(_ item: MKMapItem) -> String? {
        let address = item.addressRepresentations
        let city = address?.cityName
        guard var street = CityName.street(item.address?.shortAddress, name: item.name, city: city)?
            .trimmingCharacters(in: .whitespaces), !street.isEmpty else { return nil }
        if let city, street.hasPrefix(city), street.count > city.count {
            street = String(street.dropFirst(city.count)).trimmingCharacters(in: .whitespaces)
        }
        let wider = [address?.cityWithContext(.full), address?.cityWithContext, address?.regionName, city].compactMap { $0 }
        return wider.contains { $0.contains(street) } ? nil : street
    }

    /// Retries stays that failed earlier, e.g. after the user was offline abroad.
    func retryFailed() {
        let failed = TagState.failed.rawValue
        let descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.tagStateRaw == failed })
        for stay in (try? context.fetch(descriptor)) ?? [] { stay.tagState = .pending }
        try? context.save()
        enqueue()
    }
}

/// Places the user has named ("家", "学校"). A name given once applies to every visit nearby.
enum KnownPlaces {
    static let radius: CLLocationDistance = 150

    static func applyName(to stay: Stay, in context: ModelContext, homes: [Home] = Homes.stored) {
        func nearest(_ stays: [Stay]) -> Stay? {
            stays.min { $0.location.distance(from: stay.location) < $1.location.distance(from: stay.location) }
                .flatMap { $0.location.distance(from: stay.location) <= radius ? $0 : nil }
        }
        let named = (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.customName != nil }))) ?? []
        if let match = nearest(named) {
            stay.customName = match.customName
            if let raw = match.categoryRaw, PlaceCategory.chosenRawValues.contains(raw) { stay.categoryRaw = raw }
        } else if let home = homes.filter({ $0.holds(stay.location) })
            .min(by: { $0.location.distance(from: stay.location) < $1.location.distance(from: stay.location) }) {
            // The first time at a home set in Settings.
            stay.customName = home.name
            stay.categoryRaw = "home"
        }
        // A mall, a café or a park keeps its own name, so it's found by its type alone.
        guard stay.categoryRaw == nil else { return }
        let typed = PlaceCategory.keptByTypeRawValues.flatMap { raw in
            (try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.categoryRaw == raw }))) ?? []
        }
        if let match = nearest(typed.filter { $0.persistentModelID != stay.persistentModelID }) { stay.categoryRaw = match.categoryRaw }
    }

    enum CategoryChange { case keep, set(String), sight, clear }

    static func rename(_ stay: Stay, to name: String?, category: CategoryChange, in context: ModelContext) {
        rename(around: stay.location, to: name, category: category, in: context)
    }

    static func rename(around location: CLLocation, to name: String?, category: CategoryChange, in context: ModelContext) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
        let all = (try? context.fetch(FetchDescriptor<Stay>())) ?? []
        for other in all where other.location.distance(from: location) <= radius {
            other.customName = trimmed
            switch category {
            case .keep: break
            case .set(let raw):
                other.categoryRaw = raw
                other.isLandmark = false
            case .sight:
                // Marked by hand: a sight even if MapKit has nothing famous there.
                if PlaceCategory.chosenRawValues.contains(other.categoryRaw ?? "") || other.categoryRaw == nil {
                    other.categoryRaw = MKPointOfInterestCategory.landmark.rawValue
                }
                other.isLandmark = true
            case .clear:
                other.categoryRaw = nil
                other.isLandmark = false
                other.tagState = .pending
            }
        }
        try? context.save()
    }

    /// Visits marked as home under one name are one home this far from each other: each new one
    /// takes its name from the nearest, so over the years they spread past `radius`.
    static let homeReach: CLLocationDistance = 500

    /// Everything within reach is home from now on, and the visits that were already part of it
    /// under another name take the new one.
    static func markHome(around location: CLLocation, from old: String? = nil, as name: String, in context: ModelContext) {
        if let old, old != name { for stay in home(around: location, named: old, in: context) { stay.customName = name } }
        rename(around: location, to: name, category: .set("home"), in: context)
    }

    /// Home no longer: its visits wait to be given the names the map has for them.
    static func unmarkHome(around location: CLLocation, named name: String?, in context: ModelContext) {
        for stay in home(around: location, named: name, in: context) {
            stay.customName = nil
            stay.categoryRaw = nil
            stay.tagState = .pending
        }
        try? context.save()
    }

    private static func home(around location: CLLocation, named name: String?, in context: ModelContext) -> [Stay] {
        ((try? context.fetch(FetchDescriptor<Stay>(predicate: #Predicate { $0.categoryRaw == "home" }))) ?? []).filter {
            let apart = $0.location.distance(from: location)
            return apart <= radius || ($0.customName == name && apart <= homeReach)
        }
    }
}

extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

/// Turns MapKit's city into the city people mean: "London" rather than "City of Westminster,
/// London", and "Tokyo" rather than one of its 23 wards.
enum CityName {
    /// The city something found on the map is in, under the name the app gives it everywhere.
    static func of(_ item: MKMapItem, at location: CLLocation) -> String? {
        let address = item.addressRepresentations, code = address?.region?.identifier
        return readable(normalized(cityName: address?.cityName, shortContext: address?.cityWithContext(.short),
                                   countryCode: code, regionName: address?.regionName), at: location, in: code)
    }

    /// A Chinese short address is the city and the place run together, even when the place
    /// already starts with the city: "北京北京首都国际机场".
    static func street(_ address: String?, name: String?, city: String?) -> String? {
        guard let address else { return name }
        if let name, let city, name.hasPrefix(city), address == city + name { return name }
        return address
    }

    /// A state's letters tacked on to a city aren't part of its name: "里约热内卢 - RJ",
    /// "Mascot NSW".
    static func tidy(_ name: String) -> String {
        var name = name
        if let dash = name.range(of: " - ") { name = String(name[..<dash.lowerBound]) }
        let words = name.split(separator: " ")
        if words.count > 1, let last = words.last, (2...3).contains(last.count),
           last.unicodeScalars.allSatisfy({ ("A"..."Z").contains(Character($0)) }) {
            name = words.dropLast().joined(separator: " ")
        }
        // Thailand's towns come as the district round them: "Pak Phayun District".
        if name.hasSuffix(" District"), !["Lake District", "Peak District"].contains(name) { name = String(name.dropLast(9)) }
        return name
    }

    /// A name the app's language can show. A local name in a script it can't ("อ.ถลาง",
    /// what Apple gives for Phuket's airport) gives way to the well-known city nearby ("普吉");
    /// with none near, the name stays as it is. A country's name isn't a city's: the well-known
    /// city nearby, or none.
    static func readable(_ name: String?, at location: CLLocation, in code: String? = nil) -> String? {
        if let name, isCountry(name, code: code) {
            return WorldCities.near(location).map { ContentText.pick($0.chinese, $0.english) }
        }
        let name = name.map(tidy)
        guard let name, !isReadable(name), let city = WorldCities.near(location) else { return name }
        return ContentText.pick(city.chinese, city.english)
    }

    /// Whether a place's "city" is only its country: away from towns, that's all Apple gives
    /// ("Thailand"). Some countries do share their name with a city.
    static func isCountry(_ name: String, code: String?) -> Bool {
        guard let code, !namedAfterACity.contains(code) else { return false }
        let names = countryNames.withLock { known in
            if let names = known[code] { return names }
            let names = Set(["en", "zh-Hans", "zh-Hant", "ja"].compactMap {
                Locale(identifier: $0).localizedString(forRegionCode: code)?.lowercased()
            })
            known[code] = names
            return names
        }
        return names.contains(name.lowercased())
    }

    /// Looked up once per country: thousands of places are checked in one go.
    private static let countryNames = OSAllocatedUnfairLock(initialState: [String: Set<String>]())

    private static let namedAfterACity: Set<String> = ["SG", "HK", "MO", "MC", "VA", "SM", "LU", "DJ", "KW", "GI", "PA", "GT", "TN", "AD", "MX"]

    /// Chinese characters in a Chinese app, those or kana in a Japanese one, Latin letters
    /// otherwise (Thai, Arabic or Cyrillic in an English app can't be read either).
    static func isReadable(_ name: String) -> Bool {
        if appLocalization.hasPrefix("zh") || appLocalization == "ja" { return CityNames.fitsAppLanguage(name) }
        return name.unicodeScalars.allSatisfy { !$0.properties.isAlphabetic || $0.value < 0x0250 || (0x1E00...0x1EFF).contains($0.value) }
    }

    private static let tokyoNames: Set<String> = ["Tokyo", "東京", "東京都", "东京", "东京都", "도쿄", "도쿄도"]

    static func normalized(cityName: String?, shortContext: String?, countryCode: String?, regionName: String? = nil) -> String? {
        // In Chinese the context reads "日本东京千代田区", with no separators to split on below.
        if countryCode == "JP", let context = shortContext, context.contains("东京") || context.contains("東京") {
            return "东京"
        }
        // Hong Kong and Macau are one city each; geocoding reports their districts ("Central").
        if countryCode == "HK" || countryCode == "MO" {
            let chinese = (regionName ?? cityName ?? "").unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            return countryCode == "HK" ? (chinese ? "香港" : "Hong Kong") : (chinese ? "澳门" : "Macao")
        }
        // Chinese addresses run together without separators ("中国浙江杭州"); the city is at the end.
        if let cityName, let context = shortContext, !context.contains(where: { $0 == "," || $0 == "，" || $0 == "、" }),
           context != cityName, context.hasSuffix(cityName) {
            return cityName
        }
        let parts = (shortContext ?? "")
            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" })
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if countryCode == "JP", parts.count >= 2, tokyoNames.contains(parts[1]) {
            return parts[1].hasSuffix("都") ? String(parts[1].dropLast()) : parts[1]
        }
        // A river or a lake can lead the context: "Huangpu River, Shanghai".
        if let cityName, parts.dropFirst().contains(cityName) { return cityName }
        return (parts.first ?? cityName?.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }).map(tidy)
    }
}

/// Named places bucketed by a ~3 km grid, for finding a neighbour without scanning them all.
private struct PhotoGrid {
    private var cells: [Int64: [Stay]] = [:]
    private let size = 0.03

    private func cell(_ lat: Double, _ lon: Double) -> (Int64, Int64) {
        (Int64((lat / size).rounded(.down)), Int64((lon / size).rounded(.down)))
    }

    private func key(_ c: (Int64, Int64)) -> Int64 { c.0 &* 100_000 &+ c.1 }

    mutating func add(_ stay: Stay) {
        cells[key(cell(stay.latitude, stay.longitude)), default: []].append(stay)
    }

    func nearest(to stay: Stay, within radius: CLLocationDistance) -> Stay? {
        let c = cell(stay.latitude, stay.longitude)
        var best: (Stay, CLLocationDistance)?
        var countries = Set<String>()
        for dy in -1...1 {
            for dx in -1...1 {
                for other in cells[key((c.0 + Int64(dy), c.1 + Int64(dx)))] ?? [] {
                    let d = other.location.distance(from: stay.location)
                    guard d <= radius else { continue }
                    if let code = other.countryCode { countries.insert(code) }
                    if d < (best?.1 ?? .infinity) { best = (other, d) }
                }
            }
        }
        // Neighbours in two countries means a border nearby: look this one up instead.
        return countries.count > 1 ? nil : best?.0
    }
}

private extension Stay {
    func copyPlace(from neighbour: Stay) {
        country = neighbour.country
        countryCode = neighbour.countryCode
        city = neighbour.city
        region = neighbour.region
        timeZoneID = neighbour.timeZoneID
        tagState = .tagged
    }
}
