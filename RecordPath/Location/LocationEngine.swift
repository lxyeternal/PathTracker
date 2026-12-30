import Foundation
import CoreLocation
import MapKit
import SwiftData
import UIKit
import UserNotifications
import os

/// The always-on recorder. It listens to Core Location's live updates (which pause by
/// themselves when the phone is still, so battery use follows how much you move),
/// writes the path into `TrackChunk`s and detects `Stay`s along the way. During a long stay
/// it turns GPS off and waits on a geofence around the stay instead.
///
/// Live updates only run in the background under a `CLBackgroundActivitySession`, and iOS
/// shows its location indicator in the Dynamic Island for as long as one is held. Someone who
/// allowed location "Always" has already agreed to recording in the background, so for them
/// the fixes come from a plain location manager instead, which needs no session and shows
/// no indicator. With "While Using" the session, and its indicator, is the only way.
@MainActor
@Observable
final class LocationEngine {
    enum Activity: Equatable { case off, starting, moving, stationary, unavailable }

    /// How hard to work for track detail. Manual recordings always use `.precise`.
    enum Precision: String, CaseIterable, Identifiable {
        case battery, balanced, precise
        var id: String { rawValue }
    }

    private(set) var authorization: CLAuthorizationStatus
    private(set) var isPreciseLocation = true
    private(set) var activity: Activity = .off
    private(set) var currentLocation: CLLocation?
    /// Points recorded since the last chunk was written, as they came in.
    private(set) var pendingPoints: [TrackPoint] = []
    /// The way since the last chunk was written, put right as it will be when it's saved: drawn live on the map and
    /// counted, so that neither the line nor the distance jumps back at that moment.
    var livePoints: [TrackPoint] {
        let points = pendingPoints
        guard usesLiveUpdates, points.count > 2 else { return points }
        if let live, live.raw.count == points.count, live.raw.last == points.last, live.raw.first == points.first { return live.settled }
        let settled = TrackSettler.settled(points, joined: goesOn(points))
        live = (points, settled)
        return settled
    }
    private(set) var openStay: Stay?
    private(set) var activeTripID: UUID?

    /// All-day automatic recording. A manually started recording runs on its own and is not
    /// affected by this switch.
    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Keys.enabled)
            guard activeTripID == nil else { return }
            isEnabled ? start() : stop()
        }
    }

    var precision: Precision {
        didSet {
            UserDefaults.standard.set(precision.rawValue, forKey: Keys.precision)
            if activeTripID == nil, isRecording { restart() }
        }
    }

    /// All-day recording is paused until this moment, e.g. for an hour at a private place.
    /// `.distantFuture` is a pause with no end: it lasts until the person resumes.
    private(set) var pausedUntil: Date?

    var isPaused: Bool { pausedUntil.map { $0 > Date() } ?? false }
    /// Paused with no time set to come back.
    var isPausedIndefinitely: Bool { pausedUntil == .distantFuture }

    /// Whether location is being recorded right now, automatically or manually.
    var isRecording: Bool { (isEnabled && !isPaused) || activeTripID != nil }

    private let context: ModelContext
    private let tagger: PlaceTagger
    private let classifier = MotionClassifier()
    private let manager = CLLocationManager()
    private let delegate = AuthorizationDelegate()
    private var updatesTask: Task<Void, Never>?
    private var backgroundSession: CLBackgroundActivitySession?
    /// The source of fixes under "Always": kept apart from `manager`, whose locations are the
    /// coarse ones of significant changes.
    private let quietManager = CLLocationManager()
    private let quietDelegate = QuietUpdatesDelegate()
    private var isUpdatingQuietly = false
    /// Stands in for live updates' "stationary": no fix for a while means the phone is still.
    private var stillTask: Task<Void, Never>?
    /// Where the phone last got to; fixes that stay around it don't count as moving.
    private var quietReference: CLLocation?
    /// Whether fixes are coming in, from either source.
    private var isUpdating: Bool { updatesTask != nil || isUpdatingQuietly }
    private var anchor: (location: CLLocation, since: Date, latSum: Double, lonSum: Double, count: Int)?
    /// The best accuracy among the anchor's fixes, handed to the tagger with the stay.
    private var anchorAccuracy: CLLocationAccuracy = .infinity
    private var lastAcceptedLocation: CLLocation?
    /// Notices where the way turns back between two points.
    private var bends = BendFinder()
    private var rejectedJumps = 0
    /// The end of the stretch saved last, while `pendingPoints` go on from it.
    private var joint: TrackPoint?
    /// `livePoints` as last worked out, and what from.
    @ObservationIgnored private var live: (raw: [TrackPoint], settled: [TrackPoint])?
    private var dwellTask: Task<Void, Never>?
    private var resumeTask: Task<Void, Never>?
    /// When the last fix of any kind came in, to notice iOS putting the app to sleep.
    private var lastFixAt: Date?
    /// Settled: a long stay where GPS is off and a geofence around the stay wakes us on leaving.
    private var isSettled = false
    /// While settled with "Always": coarse updates that cost next to nothing keep the app
    /// running, so the motion chip can be asked each minute whether we've left. Without them
    /// iOS suspended the app and only the geofence, often late by hundreds of metres or more,
    /// woke it; the way there came out as one straight line.
    private var isKeepingAlive = false
    private var keepAliveTask: Task<Void, Never>?
    /// Runs for two minutes after the chip felt something, to see whether it is somebody leaving.
    private var feltTask: Task<Void, Never>?
    private var settleTask: Task<Void, Never>?
    /// Keeps `RecordingWatch`'s notification ahead of us while GPS runs.
    private var watchTask: Task<Void, Never>?
    private var fenceMonitor: Task<CLMonitor, Never>?
    private var fenceWork: Task<Void, Never>?
    private let log = Logger(subsystem: "PathTracker", category: "LocationEngine")

    private enum Keys {
        static let enabled = "tracking.enabled"
        static let tripID = "tracking.activeTripID"
        static let precision = "tracking.precision"
        static let pausedUntil = "tracking.pausedUntil"
    }

    private enum Tuning {
        static let maxAccuracy: CLLocationAccuracy = 65
        static let minStepDistance: CLLocationDistance = 8
        static let stayRadius: CLLocationDistance = 120
        static let stayMinimumDwell: TimeInterval = 5 * 60
        static let stayMinimumDuration: TimeInterval = 3 * 60
        static let stayMergeGap: TimeInterval = 15 * 60
        static let chunkMaxPoints = 400
        static let chunkMaxDuration: TimeInterval = 20 * 60
        static let gapBreak: TimeInterval = 10 * 60
        /// Coarse fixes come only every few hundred metres, so a longer silence ends a track.
        static let coarseGapBreak: TimeInterval = 30 * 60
        /// Faster than this between two fixes, outside of a plane, is a GPS jump.
        static let maxGroundSpeed: CLLocationSpeed = 75
        static let coarseAccuracy: CLLocationAccuracy = 250
        /// How long a stay lasts before GPS hands over to the geofence. Shorter stops (a red
        /// light, a shop) keep live updates so the next stretch of path starts on time.
        static let settleAfter: TimeInterval = 10 * 60
        static let fenceRadius: CLLocationDistance = 150
        /// Further than this from the last place with nothing in between is a flight when it
        /// ran between two airports or faster than any train: there's no GPS on a plane, so the
        /// next fix is simply somewhere else.
        static let flightDistance: CLLocationDistance = 150_000
        /// Roughly how fast planes go, and the boarding and taxiing around it, to place the
        /// take-off when only the landing is known.
        static let cruiseSpeed: CLLocationSpeed = 230
        static let groundTime: TimeInterval = 40 * 60
        /// A fix this far from the last one, with nothing in between for this long, means the
        /// signal was gone on the way: underground, or iOS had stopped the app. Beyond the
        /// timeline's own break distance with room for a rough fix, so what the timeline would
        /// ask to be filled in is mostly filled in already.
        static let gapDistance: CLLocationDistance = 400
        static let gapSilence: TimeInterval = 3 * 60
        /// Faster than this just before the signal went, it was a drive through a tunnel.
        static let drivingSpeed: CLLocationSpeed = 7
    }

    private static let fenceID = "stay"

    init(context: ModelContext, tagger: PlaceTagger) {
        self.context = context
        self.tagger = tagger
        self.authorization = manager.authorizationStatus
        self.isEnabled = UserDefaults.standard.bool(forKey: Keys.enabled)
        self.activeTripID = UserDefaults.standard.string(forKey: Keys.tripID).flatMap(UUID.init)
        self.isPreciseLocation = manager.accuracyAuthorization == .fullAccuracy
        self.precision = Precision(rawValue: UserDefaults.standard.string(forKey: Keys.precision) ?? "") ?? .balanced
        let paused = UserDefaults.standard.object(forKey: Keys.pausedUntil) as? Date
        self.pausedUntil = paused.flatMap { $0 > Date() ? $0 : nil }

        manager.delegate = delegate
        delegate.onChange = { [weak self] manager in
            Task { @MainActor in self?.authorizationChanged(manager) }
        }
        delegate.onLocations = { [weak self] locations in
            Task { @MainActor in self?.handleCoarse(locations) }
        }
        delegate.onVisit = { [weak self] visit in
            Task { @MainActor in self?.handleVisit(visit) }
        }
        quietManager.delegate = quietDelegate
        quietDelegate.onLocations = { [weak self] locations in
            Task { @MainActor in self?.handleQuiet(locations) }
        }
        quietDelegate.onFailure = { error in
            Diagnostics.record("quiet updates error=\(error.localizedDescription)")
        }
        if isPaused { schedulePauseEnd() }
        pendingPoints = PendingTrackStore.load()
        restoreOpenStay()
        validateActiveTrip()
        // Not recording: nothing may be left watching from an earlier run, or the location
        // arrow stays in the status bar with the app doing nothing.
        if isRecording { start() } else { releaseLocation() }
        refreshWatch()
        NotificationCenter.default.addObserver(forName: UIApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.willTerminate() }
        }
    }

    /// The interruption notice is pending only while GPS is meant to be running in the
    /// background under "Always": those updates keep the app alive, so silence there means
    /// it was killed or frozen. Settled at a place, paused, saving battery or recording only
    /// while in use, the app sleeps on purpose and iOS wakes it.
    func refreshWatch() {
        let watching = RecordingWatch.isOn && isRecording && isUpdatingQuietly && !isSettled
        RecordingWatch.remindOfPause(isPausedIndefinitely && activeTripID == nil)
        guard watching else {
            if watchTask != nil { Diagnostics.record("watch off") }
            watchTask?.cancel()
            watchTask = nil
            RecordingWatch.disarm()
            return
        }
        guard watchTask == nil else { return }
        Diagnostics.record("watch on")
        // Back on its own after an interruption: the notice asking to open the app is stale.
        RecordingWatch.clearDelivered()
        watchTask = Task {
            while !Task.isCancelled {
                RecordingWatch.arm()
                try? await Task.sleep(for: .seconds(RecordingWatch.beat))
            }
        }
    }

    /// The app is being closed from the app switcher with recording on: nothing will wake it
    /// until it is opened again, so say so now instead of in a quarter of an hour.
    private func willTerminate() {
        guard RecordingWatch.isOn, isRecording else { return }
        Diagnostics.record("terminate while recording")
        RecordingWatch.arm(after: 3)
    }

    // MARK: Permissions

    var hasAlwaysPermission: Bool { authorization == .authorizedAlways }
    var hasAnyPermission: Bool { authorization == .authorizedAlways || authorization == .authorizedWhenInUse }

    func requestWhenInUse() { manager.requestWhenInUseAuthorization() }
    /// Asks for "Always". iOS shows that prompt only once per install; after that the request is
    /// silently ignored, so later taps open the app's page in Settings instead.
    func requestAlways() {
        let key = "location.alwaysRequested"
        if UserDefaults.standard.bool(forKey: key) {
            Diagnostics.record("requestAlways -> open Settings")
            if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            return
        }
        UserDefaults.standard.set(true, forKey: key)
        Diagnostics.record("requestAlways prompt")
        manager.requestAlwaysAuthorization()
        // If iOS shows nothing (it already asked before this version tracked it), go to Settings.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, self.authorization == .authorizedWhenInUse,
                  UIApplication.shared.applicationState == .active else { return }
            if let url = URL(string: UIApplication.openSettingsURLString) { await UIApplication.shared.open(url) }
        }
    }

    private func authorizationChanged(_ manager: CLLocationManager) {
        authorization = manager.authorizationStatus
        isPreciseLocation = manager.accuracyAuthorization == .fullAccuracy
        Diagnostics.record("authorization status=\(authorization.rawValue) precise=\(isPreciseLocation)")
        // Also when "Always" was given or taken away while recording: the source follows it.
        let wrongSource = isUpdating && usesLiveUpdates && isUpdatingQuietly != hasAlwaysPermission
        if isRecording, hasAnyPermission, !isUpdating || wrongSource, !isSettled { start() }
        if !hasAnyPermission { activity = .unavailable }
    }

    // MARK: Lifecycle

    private var usesLiveUpdates: Bool { activeTripID != nil || precision != .battery }

    private func start() {
        guard isRecording else { return }
        guard hasAnyPermission else {
            activity = authorization == .notDetermined ? .off : .unavailable
            return
        }
        updatesTask?.cancel()
        updatesTask = nil
        stopQuietUpdates()
        unsettle()
        defer { refreshWatch() }
        Diagnostics.record("start precision=\(precision.rawValue) trip=\(activeTripID != nil) live=\(usesLiveUpdates) always=\(hasAlwaysPermission) \(Diagnostics.battery)")
        // Lets iOS relaunch the app after it was terminated while the user moves on.
        manager.startMonitoringSignificantLocationChanges()
        activity = .starting
        guard usesLiveUpdates else {
            // Battery saver: system visits for places, significant changes for a rough path.
            backgroundSession?.invalidate()
            backgroundSession = nil
            manager.startMonitoringVisits()
            activity = .stationary
            return
        }
        manager.stopMonitoringVisits()
        // A phone lying still may get no fix at all; don't say "starting" forever.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if self?.activity == .starting { self?.activity = .stationary }
        }
        let detailed = activeTripID != nil || precision == .precise
        if hasAlwaysPermission {
            // No session, so no indicator in the Dynamic Island; "Always" lets these run in the
            // background and start there too, after a geofence or a significant change wakes us.
            backgroundSession?.invalidate()
            backgroundSession = nil
            quietManager.allowsBackgroundLocationUpdates = true
            quietManager.showsBackgroundLocationIndicator = false
            // Stops are noticed here, by `stillTask` and the stay geofence, not by iOS: once it
            // pauses updates in the background it doesn't bring them back on its own.
            quietManager.pausesLocationUpdatesAutomatically = false
            quietManager.desiredAccuracy = detailed ? kCLLocationAccuracyBest : kCLLocationAccuracyNearestTenMeters
            // Never a distance in metres: with significant changes also on, iOS suspends an app
            // in the background that asks for filtered fixes, and the path came out as a few
            // points joined by straight lines. Every fix comes in; `record` keeps one every
            // few metres.
            quietManager.distanceFilter = kCLDistanceFilterNone
            quietManager.activityType = detailed ? .fitness : .other
            quietManager.startUpdatingLocation()
            isUpdatingQuietly = true
            watchForStillness()
            return
        }
        // Keep the session we have: a new one only takes effect in the foreground, so replacing it
        // when a geofence wakes us in the background would leave GPS unable to run there.
        if backgroundSession == nil { backgroundSession = CLBackgroundActivitySession() }
        let configuration: CLLocationUpdate.LiveConfiguration = detailed ? .fitness : .default
        updatesTask = Task { [weak self] in
            do {
                for try await update in CLLocationUpdate.liveUpdates(configuration) {
                    guard let self, !Task.isCancelled else { return }
                    self.handle(update)
                }
            } catch {
                self?.log.error("Live updates ended: \(error.localizedDescription)")
                Diagnostics.record("liveUpdates ended error=\(error.localizedDescription)")
            }
        }
    }

    /// `keepingSession` leaves the background session running while GPS stops. Nothing uses it
    /// now: a session left open keeps the location indicator showing.
    private func stop(keepingSession: Bool = false) {
        Diagnostics.record("stop paused=\(isPaused)")
        updatesTask?.cancel()
        updatesTask = nil
        stopQuietUpdates()
        unsettle()
        // A new session only takes effect in the foreground, so without this one a wake-up
        // after the pause couldn't turn GPS back on.
        if !keepingSession {
            backgroundSession?.invalidate()
            backgroundSession = nil
        }
        releaseLocation()
        flushChunk(carryOver: false)
        if let openStay { close(openStay, at: Date()) }
        anchor = nil
        dwellTask?.cancel()
        activity = .off
        refreshWatch()
    }

    private func stopQuietUpdates() {
        stillTask?.cancel()
        stillTask = nil
        quietReference = nil
        guard isUpdatingQuietly else { return }
        quietManager.stopUpdatingLocation()
        isUpdatingQuietly = false
    }

    /// Lets go of everything that watches where the phone is: visits, significant changes and
    /// the stay geofence, including ones registered by an earlier run of the app. iOS shows its
    /// location arrow for as long as any of them is on, so a pause or "manual only" that kept
    /// one looked like recording that never stopped.
    private func releaseLocation() {
        manager.stopMonitoringVisits()
        manager.stopMonitoringSignificantLocationChanges()
        updateFence(around: nil)
    }

    private func restart() {
        guard isRecording else { return }
        flushChunk(carryOver: true)
        start()
    }

    /// Called when the app moves to the background so nothing is lost if iOS kills it.
    func persistNow() {
        PendingTrackStore.save(pendingPoints)
        try? context.save()
    }

    /// Re-reads state after stays were deleted or replaced outside the engine (wiping data,
    /// deleting a visit), so it never holds on to a deleted model.
    func reloadAfterDataChange(discardPending: Bool) {
        openStay = nil
        anchor = nil
        if discardPending {
            lastAcceptedLocation = nil
            pendingPoints = []
            PendingTrackStore.save([])
        }
        restoreOpenStay()
        validateActiveTrip()
    }

    /// The recording trip can disappear underneath us (deleted here, or on another device
    /// and synced over). Without this the app would say "recording" with nothing to stop.
    private func validateActiveTrip() {
        guard let id = activeTripID else { return }
        let descriptor = FetchDescriptor<Trip>(predicate: #Predicate { $0.id == id && $0.endDate == nil })
        guard ((try? context.fetchCount(descriptor)) ?? 0) == 0 else { return }
        activeTripID = nil
        UserDefaults.standard.removeObject(forKey: Keys.tripID)
        if isRecording { restart() } else { stop() }
    }

    // MARK: Pause

    /// Pauses all-day recording until `date`, or with no date until the person resumes.
    func pause(until date: Date? = nil) {
        // Far enough off to mean "until I say so", however it was sent (the Watch sends a date).
        let date = date.flatMap { $0.timeIntervalSinceNow < 50 * 365 * 86_400 ? $0 : nil } ?? .distantFuture
        Diagnostics.record(date == .distantFuture ? "pause until resumed" : "pause until=\(date.formatted(.iso8601))")
        pausedUntil = date
        UserDefaults.standard.set(date, forKey: Keys.pausedUntil)
        // Everything goes, the background session and the wake-ups alike: while any of them
        // lives iOS keeps its location indicator up, which reads as "still recording".
        if activeTripID == nil { stop() }
        schedulePauseEnd()
        Self.remindWhenPauseEnds(at: date)
        refreshWatch()
    }

    /// iOS may not let recording start again from the background once the pause is over, so
    /// a notification at that time asks for a tap. Opening the app resumes it.
    private static func remindWhenPauseEnds(at date: Date) {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["pause.end"])
        // A pause with no end has nothing to remind about.
        guard date != .distantFuture, date.timeIntervalSinceNow > 60 else { return }
        let content = UNMutableNotificationContent()
        content.title = String(localized: "暂停结束了", bundle: .appLanguage)
        content.body = String(localized: "打开漫迹，继续记录你的足迹。", bundle: .appLanguage)
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: date.timeIntervalSinceNow, repeats: false)
        center.add(UNNotificationRequest(identifier: "pause.end", content: content, trigger: trigger))
    }

    func resume() {
        Diagnostics.record("resume")
        resumeTask?.cancel()
        // Resumed by hand, or with the app open: no need to ask.
        if UIApplication.shared.applicationState == .active || pausedUntil.map({ $0 > Date() }) == true {
            UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["pause.end"])
        }
        pausedUntil = nil
        UserDefaults.standard.removeObject(forKey: Keys.pausedUntil)
        if isRecording, !isUpdating || !usesLiveUpdates { start() }
        refreshWatch()
    }

    /// Resumes when the pause ends while the app is running; otherwise opening the app (the
    /// reminder asks for that) notices and resumes. Nothing watches the location meanwhile.
    private func schedulePauseEnd() {
        resumeTask?.cancel()
        guard let pausedUntil, pausedUntil != .distantFuture else { return }
        resumeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, pausedUntil.timeIntervalSinceNow)))
            guard !Task.isCancelled else { return }
            self?.resume()
        }
    }

    /// Called whenever the app becomes active.
    func refreshState() {
        Task {
            await splitRecentLegs()
            repairShortFlights()
            await rejoinRecentJourneys()
            await findBoats()
        }
        validateActiveTrip()
        if pausedUntil != nil, !isPaused { resume() }
        // Opening the app during a settled stay turns GPS back on; if we're still there it
        // settles again on its own.
        if isRecording, activity == .off || isSettled { start() }
    }

    // MARK: Trips

    func beginTrip(_ trip: Trip) {
        // What was recorded before belongs to the all-day track, not to this trip.
        flushChunk(carryOver: true)
        activeTripID = trip.id
        UserDefaults.standard.set(trip.id.uuidString, forKey: Keys.tripID)
        if !isUpdating { start() } else { restart() }
    }

    func endTrip(_ trip: Trip) {
        trip.endDate = Date()
        // A trip gathers all-day tracks and doesn't drive recording; only a recording does.
        guard activeTripID == trip.id else {
            try? context.save()
            return
        }
        // The trip's last stretch is saved as part of it.
        flushChunk(carryOver: true)
        activeTripID = nil
        UserDefaults.standard.removeObject(forKey: Keys.tripID)
        // Back to all-day recording if it is on; otherwise a manual recording simply stops.
        if isRecording { restart() } else { stop() }
        try? context.save()
    }

    // MARK: Updates

    private func handle(_ update: CLLocationUpdate) {
        if update.authorizationDenied || update.authorizationDeniedGlobally {
            if activity != .unavailable { Diagnostics.record("update authorizationDenied") }
            activity = .unavailable
            return
        }
        if update.stationary {
            becameStill(at: update.location)
            return
        }
        guard let location = update.location else { return }
        handle(location)
    }

    /// The phone has stopped: where it is counts as a stay right away, the path so far is
    /// saved, and a long stop hands over to the geofence.
    private func becameStill(at location: CLLocation?) {
        if activity != .stationary { Diagnostics.record("stationary") }
        activity = .stationary
        let still = stillLocation(location)
        flushChunk(carryOver: true)
        // A train at a station, a bicycle at a red light: still for a moment, but riding.
        // Only a stop the motion chip agrees with becomes a place right away; otherwise the
        // usual few minutes in one spot decide.
        Task {
            if let still, !(await classifier.isRiding(within: 120)), activity == .stationary {
                promoteAnchorIfStill(at: still)
            }
            scheduleSettle()
        }
    }

    /// Fixes from the plain location manager, oldest first.
    private func handleQuiet(_ locations: [CLLocation]) {
        if isKeepingAlive {
            // A coarse fix clearly outside the stay means we've gone.
            if isSettled, let stay = openStay,
               locations.contains(where: { $0.horizontalAccuracy > 0 && $0.horizontalAccuracy <= Tuning.coarseAccuracy
                   && $0.distance(from: stay.location) > Tuning.fenceRadius + $0.horizontalAccuracy }) {
                Diagnostics.record("left by coarse fix")
                leftFence()
            }
            return
        }
        guard isUpdatingQuietly else { return }
        var moved = stillTask == nil
        for location in locations {
            handle(location)
            if Self.hasMoved(to: location, from: quietReference, maxAccuracy: Tuning.maxAccuracy, minStep: Tuning.minStepDistance) {
                quietReference = location
                moved = true
            }
        }
        if moved { watchForStillness() }
    }

    /// Whether a fix is somewhere new, rather than the same spot reported again: fixes come
    /// every second whether the phone moves or not, and wander by a few metres indoors.
    nonisolated static func hasMoved(to location: CLLocation, from reference: CLLocation?,
                                     maxAccuracy: CLLocationAccuracy, minStep: CLLocationDistance) -> Bool {
        guard location.horizontalAccuracy > 0, location.horizontalAccuracy <= maxAccuracy else { return false }
        guard let reference else { return true }
        return location.distance(from: reference) >= max(minStep, location.horizontalAccuracy * 0.5)
    }

    /// Half a minute without getting anywhere, with the motion chip agreeing, is what live
    /// updates called stationary.
    private func watchForStillness() {
        stillTask?.cancel()
        stillTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            // Fixes also stop underground. The motion chip still feels a ride, so while it
            // does this isn't a stop; the gap is filled in when the signal comes back.
            while !Task.isCancelled, let self, self.isUpdatingQuietly, await self.classifier.isMoving() {
                try? await Task.sleep(for: .seconds(30))
            }
            guard let self, !Task.isCancelled, self.isUpdatingQuietly, self.activity != .unavailable else { return }
            self.becameStill(at: nil)
        }
    }

    private func handle(_ location: CLLocation) {
        // Fixes come every second or so while GPS is on. A long hole between two of them,
        // with the app still running, means iOS had it asleep in between.
        let now = Date()
        if let last = lastFixAt, now.timeIntervalSince(last) > 120 {
            Diagnostics.record("fixes back after \(Int(now.timeIntervalSince(last)))s \(Diagnostics.memory)")
        }
        lastFixAt = now
        currentLocation = location
        // Any fix ends "starting"; a slow one reads as still until movement is confirmed.
        if activity == .starting { activity = location.speed > 0.5 ? .moving : .stationary }
        Diagnostics.count("fix")
        guard location.horizontalAccuracy > 0, location.horizontalAccuracy <= Tuning.maxAccuracy else { return Diagnostics.count("inaccurate") }
        guard abs(location.timestamp.timeIntervalSinceNow) < 60 else { return Diagnostics.count("stale") }
        guard !isJump(location) else {
            Diagnostics.record("jump rejected \(Diagnostics.describe(location))")
            return
        }
        Diagnostics.count("accepted")
        activity = location.speed >= 0 && location.speed < 0.5 && openStay != nil ? .stationary : .moving
        if !noteFlight(to: location) { bridgeGap(to: location) }
        record(location)
        detectStay(with: location)
    }

    /// Where a stationary update says we are, held to the same accuracy as any other fix;
    /// otherwise the last fix that was accepted.
    private func stillLocation(_ location: CLLocation?) -> CLLocation? {
        if let location, location.horizontalAccuracy > 0, location.horizontalAccuracy <= Tuning.maxAccuracy,
           abs(location.timestamp.timeIntervalSinceNow) < Tuning.gapBreak,
           location.timestamp >= lastAcceptedLocation?.timestamp ?? .distantPast {
            return location
        }
        return lastAcceptedLocation
    }

    /// Drops fixes that imply an impossible speed (a fix from the wrong tower in a subway, a
    /// reflection between towers). Several in a row are accepted: we really did move that far.
    private func isJump(_ location: CLLocation) -> Bool {
        guard let last = lastAcceptedLocation else { return false }
        let elapsed = location.timestamp.timeIntervalSince(last.timestamp)
        guard elapsed > 0, elapsed < Tuning.gapBreak else { rejectedJumps = 0; return false }
        let implied = location.distance(from: last) / elapsed
        let reported = max(location.speed, 0)
        let flying = reported > 50
        if !flying, implied > Tuning.maxGroundSpeed, implied > reported * 3 + 10, rejectedJumps < 3 {
            rejectedJumps += 1
            return true
        }
        rejectedJumps = 0
        return false
    }

    /// Tracks saved before journeys were split by how they were travelled, read again once
    /// against the motion history the phone keeps for a week. A stretch travelled one way
    /// only, or corrected by hand to one way, is left as it is.
    private func splitRecentLegs() async {
        let key = "tracks.legsSplit.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let since = Date().addingTimeInterval(-7 * 86_400)
        let flying = MovementMode.flying.rawValue
        let chunks = (try? context.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.startDate >= since && $0.modeRaw != flying }))) ?? []
        var split = 0
        for chunk in chunks {
            let legs = await classifier.legs(of: chunk.points)
            guard legs.count > 1 else { continue }
            for leg in legs where leg.points.count >= 2 {
                context.insert(TrackChunk(points: leg.points, mode: leg.mode, tripID: chunk.tripID))
            }
            context.delete(chunk)
            split += 1
        }
        try? context.save()
        Diagnostics.record("legs split=\(split) of \(chunks.count)")
    }

    /// "Flights" of a few hundred metres saved before short ones were ruled out: the GPS
    /// jumped between two fixes a moment apart. Each takes the way of travelling of the
    /// stretch just before it, or a walk. Ways set by hand are left as they are.
    private func repairShortFlights() {
        let key = "tracks.shortFlightsRepaired.v1"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let flying = MovementMode.flying.rawValue
        let flights = (try? context.fetch(FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.modeRaw == flying }))) ?? []
        var repaired = 0
        for chunk in flights where chunk.distance < MotionClassifier.shortestFlight && !ManualModes.isMarked(chunk) {
            let start = chunk.startDate, since = start.addingTimeInterval(-30 * 60)
            var before = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.endDate <= start && $0.endDate > since && $0.modeRaw != flying },
                                                     sortBy: [SortDescriptor(\.endDate, order: .reverse)])
            before.fetchLimit = 1
            chunk.modeRaw = ((try? context.fetch(before).first)?.mode ?? .walking).rawValue
            repaired += 1
        }
        guard repaired > 0 else { return }
        try? context.save()
        Diagnostics.record("short flights repaired=\(repaired)")
    }

    // MARK: Boats

    /// Rides of the last two weeks that crossed water become boat rides: a ferry, or a boat
    /// out to an island, which went at a car's speed. Only the stretch out on the water
    /// changes; the drive to the pier stays a drive. Each ride is looked at once, after it
    /// ended, and ways set by hand are left as they are.
    private func findBoats() async {
        let since = Date().addingTimeInterval(-14 * 86_400)
        let settled = Date().addingTimeInterval(-10 * 60)
        let car = MovementMode.automotive.rawValue, unknown = MovementMode.unknown.rawValue
        let rides = (try? context.fetch(FetchDescriptor<TrackChunk>(
            predicate: #Predicate { $0.startDate >= since && $0.endDate < settled && ($0.modeRaw == car || $0.modeRaw == unknown) },
            sortBy: [SortDescriptor(\.startDate, order: .reverse)]))) ?? []
        var asked = 0, found = 0
        for ride in rides where ride.distance >= Waterways.shortest && !ManualModes.isMarked(ride) && !WaterChecks.isChecked(ride) {
            guard asked < 10 else { break }
            let points = ride.points
            let spans = Waterways.offshore(points, isLand: CountryLookup.isOnLand)
            var water: [Waterways.Span] = []
            var unanswered = false
            for span in spans.prefix(3) {
                asked += 1
                switch await Waterways.answer(at: CLLocation(latitude: span.probe.latitude, longitude: span.probe.longitude)) {
                case .water?: water.append(span)
                case .unnamed? where Waterways.isOpenSea(span, in: points): water.append(span)
                case .street?, .unnamed?: break
                case nil: unanswered = true
                }
            }
            // Asked again next time, once the map can answer.
            if unanswered { continue }
            guard ride.modelContext != nil, !ride.isDeleted else { continue }
            WaterChecks.check(ride)
            guard !water.isEmpty else { continue }
            let spansByTime = water.map { points[$0.range.lowerBound].timestamp...points[$0.range.upperBound].timestamp }
            let cuts = spansByTime.flatMap { [$0.lowerBound, $0.upperBound] }
            let mode = ride.mode
            MoveSplit.cut(ride, at: cuts, byHand: false, in: context) { piece in
                let middle = piece.lowerBound.addingTimeInterval(piece.upperBound.timeIntervalSince(piece.lowerBound) / 2)
                return spansByTime.contains { $0.contains(middle) } ? .boat : mode
            }
            found += water.count
        }
        // The pieces left on land end at the shore, so looking at them again asks nothing.
        guard found > 0 else { return }
        try? context.save()
        Diagnostics.record("boats found=\(found)")
    }

    // MARK: Flights

    /// A fix far from where we last were, sooner than anything on the ground could get there,
    /// means a flight. It's drawn as a great-circle arc from the last place to here, and the
    /// stay at the departure airport ends at about take-off rather than at landing.
    @discardableResult
    private func noteFlight(to location: CLLocation) -> Bool {
        var from: CLLocation?
        var left: Date?
        if let last = lastAcceptedLocation ?? pendingPoints.last?.location {
            from = last
            left = last.timestamp
        } else if let stay = openStay ?? lastClosedStay().flatMap({ stay in
            stay.departure.map { location.timestamp.timeIntervalSince($0) < 86_400 } == true ? stay : nil
        }) {
            from = stay.location
            left = stay.departure ?? stay.arrival
        }
        guard let from, let left else { return false }
        let distance = location.distance(from: from)
        guard distance > Tuning.flightDistance else { return false }
        // When take-off isn't known (still "at" the airport), work back from the landing.
        let flightTime = distance / Tuning.cruiseSpeed
        var takeoff = left
        if let stay = openStay {
            takeoff = max(stay.arrival.addingTimeInterval(Tuning.stayMinimumDuration),
                          location.timestamp.addingTimeInterval(-flightTime - Tuning.groundTime))
        }
        let elapsed = location.timestamp.timeIntervalSince(takeoff)
        // Faster than any train, it was a flight. Slower, the gap decides from what is at
        // either end: two airports make it a flight, anything else a train or a drive.
        guard elapsed > 0, distance / elapsed >= MotionClassifier.onlyByAir else { return false }

        // The landing is a little before this fix, once the phone found a signal.
        let landing = max(takeoff.addingTimeInterval(flightTime), location.timestamp.addingTimeInterval(-15 * 60))
        let path = FlightPath.points(from: from.coordinate, to: location.coordinate,
                                     start: takeoff, end: min(landing, location.timestamp))
        Diagnostics.record("flight \(Int(distance / 1000))km takeoff=\(takeoff.formatted(.iso8601))")
        flushChunk(carryOver: false)
        if let stay = openStay { close(stay, at: takeoff) }
        context.insert(TrackChunk(points: path, mode: .flying, tripID: activeTripID))
        try? context.save()
        anchor = nil
        lastAcceptedLocation = nil
        pendingPoints = []
        return true
    }

    // MARK: Gaps

    /// A fix far from the last one with nothing in between: a subway ride, a long tunnel, or a
    /// stretch when iOS had stopped the app. The motion history the phone keeps anyway says
    /// when we really left and when we got there; the way between is drawn as a dashed line.
    private func bridgeGap(to location: CLLocation) {
        let stay = openStay
        let from: CLLocation
        // The earliest the journey could have begun: a point put down when the geofence fired
        // stands for the whole stay, not for the moment it was put down.
        var earliest: Date
        if let last = lastAcceptedLocation ?? pendingPoints.last?.location {
            from = last
            earliest = last.timestamp
            if let stay, last.distance(from: stay.location) <= Tuning.stayRadius + 30 {
                earliest = min(earliest, stay.arrival.addingTimeInterval(Tuning.stayMinimumDuration))
            }
        } else if let stay = stay ?? lastClosedStay().flatMap({ stay in
            stay.departure.map { location.timestamp.timeIntervalSince($0) < 6 * 3600 } == true ? stay : nil
        }) {
            earliest = stay.departure ?? stay.arrival.addingTimeInterval(Tuning.stayMinimumDuration)
            // `stay.location` is stamped now; the journey can't have begun before we left.
            from = CLLocation(coordinate: stay.location.coordinate, altitude: 0, horizontalAccuracy: 10,
                              verticalAccuracy: -1, timestamp: earliest)
        } else { return }
        let distance = location.distance(from: from)
        let silence = location.timestamp.timeIntervalSince(from.timestamp)
        guard distance >= Tuning.gapDistance,
              silence >= Tuning.gapSilence || earliest < from.timestamp else { return }

        let drove = from.speed > Tuning.drivingSpeed
        let known = from.timestamp
        // Nothing accepted since GPS came on: it was off for a long stay, or iOS had ended the
        // app and brought it back. The hole is ours and says nothing about a tunnel.
        let wasAway = lastAcceptedLocation == nil
        Diagnostics.record("gap \(Int(distance))m silent=\(Int(silence / 60))min drove=\(drove) away=\(wasAway)")
        // What led up to the gap is kept as it is; the gap gets a line of its own.
        flushChunk(carryOver: false)
        let tripID = activeTripID
        Task {
            let journey = await classifier.journey(from: earliest, to: location.timestamp)
            var start = journey.map { max($0.start, earliest) } ?? known
            var end = journey.map { min($0.end, location.timestamp) } ?? location.timestamp
            if end.timeIntervalSince(start) < 60 {
                start = known
                end = location.timestamp
            }
            // A gap says nothing by itself: iOS stopping the app leaves one just like a tunnel.
            // The motion chip says whether it was on foot, on a bike or a ride; a ride is a
            // subway only when it began and ended at stations, and otherwise just a ride.
            let speed = distance / max(end.timeIntervalSince(start), 1)
            // The chip's word counts only where it fits the speed: on a plane it often feels a bicycle.
            let said = journey?.mode.flatMap { MotionClassifier.plausible($0, speed: speed) ? $0 : .automotive }
            let mode: MovementMode
            if speed >= MotionClassifier.onlyByAir, distance < MotionClassifier.shortestFlight {
                // Plane-fast over a short way: the times are wrong, not the way of travelling.
                mode = said ?? (drove ? .automotive : .walking)
            } else if distance >= Tuning.flightDistance || speed >= MotionClassifier.onlyByAir {
                // A long way with nothing in between: a flight when it ran from one airport
                // to another, else a train at train speeds and a drive below them.
                async let leftAirport = TransitStations.isNearAirport(from)
                async let reachedAirport = TransitStations.isNearAirport(location)
                let (left, reached) = await (leftAirport, reachedAirport)
                mode = MotionClassifier.longWay(speed: speed, betweenAirports: left && reached)
            } else if speed >= MotionClassifier.fastRail, drove || said == .automotive || journey == nil {
                // Motorway pace through a gap is a train when it began or ended at a station.
                async let leftStation = TransitStations.isNearRailway(from)
                async let reachedStation = TransitStations.isNearRailway(location)
                let (left, reached) = await (leftStation, reachedStation)
                mode = left || reached ? .train : .automotive
            } else if let said, [.walking, .running, .cycling].contains(said) {
                mode = said
            } else if drove {
                mode = .automotive
            } else if said == .automotive || (journey == nil && speed > 2.6) {
                async let leftStation = TransitStations.isNear(from)
                async let reachedStation = TransitStations.isNear(location)
                let (left, reached) = await (leftStation, reachedStation)
                mode = left && reached ? .subway : .automotive
            } else {
                mode = MotionClassifier.mode(forSpeeds: [speed])
            }
            let points = mode == .flying
                ? FlightPath.points(from: from.coordinate, to: location.coordinate, start: start, end: end)
                : [
                    TrackPoint(latitude: from.coordinate.latitude, longitude: from.coordinate.longitude, altitude: from.altitude,
                               speed: speed, accuracy: 1000, timestamp: start),
                    TrackPoint(latitude: location.coordinate.latitude, longitude: location.coordinate.longitude,
                               altitude: location.altitude, speed: speed, accuracy: 1000, timestamp: end),
                ]
            context.insert(TrackChunk(points: points, mode: mode, tripID: tripID))
            // The place we were at ends when we set off, not when the signal came back.
            if let stay, !stay.isDeleted, let departure = stay.departure, departure > start {
                stay.departure = max(start, stay.arrival.addingTimeInterval(Tuning.stayMinimumDuration))
            }
            // And the place we got to began when we arrived, not when we noticed.
            if location.timestamp.timeIntervalSince(end) >= Tuning.stayMinimumDuration {
                if let here = openStay, here.location.distance(from: location) <= Tuning.stayRadius, here.arrival > end {
                    here.arrival = end
                } else if openStay == nil {
                    let arrived = Stay(arrival: end, coordinate: location.coordinate)
                    arrived.departure = location.timestamp
                    KnownPlaces.applyName(to: arrived, in: context)
                    context.insert(arrived)
                    tagger.enqueue()
                }
            }
            try? context.save()
            Diagnostics.record("gap filled \(mode.rawValue) \(start.formatted(.iso8601))-\(end.formatted(.iso8601))")
            // The place reached at the end of the gap is already saved; the journey is the one before it.
            await joinJourney(before: start)
        }
    }

    /// Reads the journey that was under way at `moment` again as a whole, from the place left
    /// before it to the place reached after it: rides with no real walk between them (a train
    /// and its stops, a bicycle and its red lights, a car in a jam, a plane and its climb) become
    /// one ride. Recordings started by hand are left as they are.
    private func joinJourney(before moment: Date = Date()) async {
        let since = max(departure(before: moment) ?? .distantPast, moment.addingTimeInterval(-6 * 3600))
        await joinJourney(since: since)
    }

    private func joinJourney(since: Date) async {
        let descriptor = FetchDescriptor<TrackChunk>(predicate: #Predicate { $0.endDate > since && $0.tripID == nil },
                                                     sortBy: [SortDescriptor(\.startDate)])
        // The journey ends where the next place begins.
        var next = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival > since && $0.sourceRaw == nil },
                                         sortBy: [SortDescriptor(\.arrival)])
        next.fetchLimit = 1
        let until = (try? context.fetch(next).first)?.arrival ?? .distantFuture
        let journey = ((try? context.fetch(descriptor)) ?? []).filter { $0.startDate < until }
        await confirmFastRides(journey)
        let chunks = journey.filter { $0.modelContext != nil && !$0.isDeleted }
        guard chunks.count > 1 else { return }
        var parts: [MotionClassifier.Part] = []
        for chunk in chunks {
            var part = MotionClassifier.Part(mode: chunk.mode, duration: chunk.endDate.timeIntervalSince(chunk.startDate),
                                             fixed: ManualModes.isMarked(chunk), distance: chunk.distance)
            if chunk.mode == .walking { part.stepRate = await classifier.stepRate(from: chunk.startDate, to: chunk.endDate) }
            parts.append(part)
        }
        var changed = 0
        for (chunk, mode) in zip(chunks, MotionClassifier.journeyModes(parts))
        where chunk.modelContext != nil && !chunk.isDeleted && chunk.mode != mode {
            chunk.modeRaw = mode.rawValue
            changed += 1
        }
        guard changed > 0 else { return }
        try? context.save()
        Diagnostics.record("journey joined=\(changed) of \(chunks.count)")
    }

    /// Fast stretches recorded with fixes all the way, checked against where the ride began
    /// and ended (the walk before and after it, not the moment it got fast): plane-fast fixes
    /// are a flight only between two airports or above train speed, and a motorway-fast
    /// drive is a train when it kept that pace for minutes and began or ended at a station.
    private func confirmFastRides(_ chunks: [TrackChunk]) async {
        var rides: [[TrackChunk]] = [[]]
        for chunk in chunks where chunk.modelContext != nil && !chunk.isDeleted {
            if chunk.mode == .walking || chunk.mode == .running { rides.append([]) } else { rides[rides.count - 1].append(chunk) }
        }
        var changed = 0
        for ride in rides where !ride.isEmpty {
            guard let first = ride.first?.points.first, let last = ride.last?.points.last else { continue }
            let from = CLLocation(latitude: first.latitude, longitude: first.longitude)
            let to = CLLocation(latitude: last.latitude, longitude: last.longitude)
            for chunk in ride where !ManualModes.isMarked(chunk) && chunk.points.count > 2 {
                if chunk.mode == .flying {
                    let left = await TransitStations.isNearAirport(from)
                    let reached = left ? await TransitStations.isNearAirport(to) : false
                    if !MotionClassifier.isFlight(chunk.points, betweenAirports: left && reached) {
                        chunk.modeRaw = MovementMode.train.rawValue
                        changed += 1
                    }
                } else if chunk.mode == .automotive,
                          MotionClassifier.longestStretch(chunk.points, above: MotionClassifier.fastRail) >= MotionClassifier.fastStretch {
                    let left = await TransitStations.isNearRailway(from)
                    let reached = left ? true : await TransitStations.isNearRailway(to)
                    if MotionClassifier.isTrainRide(chunk.points, atRailway: left || reached) {
                        chunk.modeRaw = MovementMode.train.rawValue
                        changed += 1
                    }
                }
            }
        }
        guard changed > 0 else { return }
        try? context.save()
        Diagnostics.record("fast rides confirmed=\(changed)")
    }

    // MARK: Battery saver

    /// Significant-change locations: a rough path in battery mode, and a second way to notice
    /// leaving a settled stay.
    private func handleCoarse(_ locations: [CLLocation]) {
        if let last = locations.last { Diagnostics.record("significantChange \(Diagnostics.describe(last))") }
        if pausedUntil != nil, !isPaused { resume() }
        // A backup for the geofence: a coarse fix well away from the stay also wakes GPS.
        if isSettled, let stay = openStay, let last = locations.last,
           last.distance(from: stay.location) > Tuning.fenceRadius + last.horizontalAccuracy {
            leftFence()
        }
        guard !usesLiveUpdates, isRecording else { return }
        for location in locations where location.horizontalAccuracy > 0 && location.horizontalAccuracy <= Tuning.coarseAccuracy {
            // Long enough with nothing new and the phone sat still: the last fix of the evening
            // isn't joined to the first of the morning as a journey through the night.
            if let last = pendingPoints.last, location.timestamp.timeIntervalSince(last.timestamp) > Tuning.coarseGapBreak {
                flushChunk(carryOver: false)
            }
            currentLocation = location
            noteFlight(to: location)
            lastAcceptedLocation = nil
            // Visit departures can arrive late or not at all; clearly being elsewhere ends the stay.
            if let stay = openStay,
               location.distance(from: stay.location) > Tuning.stayRadius + location.horizontalAccuracy {
                close(stay, at: location.timestamp)
                activity = .moving
            }
            pendingPoints.append(TrackPoint(location))
        }
        // Coarse points are sparse; collect them into fewer, longer chunks.
        if let first = pendingPoints.first, pendingPoints.count >= 2,
           pendingPoints.count >= 30 || Date().timeIntervalSince(first.timestamp) >= 30 * 60 {
            flushChunk(carryOver: true)
        }
    }

    /// System-detected visits: arrival opens a stay, departure closes it.
    private func handleVisit(_ visit: CLVisit) {
        // During a settled stay, a visit's departure is another sign we've left.
        if isSettled, visit.departureDate != .distantFuture { leftFence() }
        Diagnostics.record("visit arrival=\(visit.arrivalDate.formatted(.iso8601)) departure=\(visit.departureDate == .distantFuture ? "-" : visit.departureDate.formatted(.iso8601))")
        guard !usesLiveUpdates, isRecording else { return }
        let arrived = visit.arrivalDate != .distantPast ? visit.arrivalDate : Date()
        let location = CLLocation(latitude: visit.coordinate.latitude, longitude: visit.coordinate.longitude)
        if visit.departureDate == .distantFuture {
            guard openStay == nil else { return }
            beginStay(from: (location, arrived, visit.coordinate.latitude, visit.coordinate.longitude, 1))
            return
        }
        // A departure only ends the open stay if it's the same place; visits arrive late and
        // can describe somewhere we've already left.
        if let stay = openStay, location.distance(from: stay.location) <= 200 {
            // Leaving before we arrived is an earlier visit here, not this one.
            if visit.departureDate > stay.arrival { close(stay, at: visit.departureDate) }
            return
        }
        // A whole visit we never saw begin is kept as a stay, unless one already covers it.
        guard visit.arrivalDate != .distantPast,
              visit.departureDate.timeIntervalSince(visit.arrivalDate) >= Tuning.stayMinimumDuration,
              !hasStay(overlapping: visit.arrivalDate, visit.departureDate) else { return }
        let stay = Stay(arrival: visit.arrivalDate, coordinate: visit.coordinate)
        stay.departure = visit.departureDate
        KnownPlaces.applyName(to: stay, in: context)
        context.insert(stay)
        try? context.save()
        tagger.enqueue()
    }

    private func hasStay(overlapping start: Date, _ end: Date) -> Bool {
        let earliest = start.addingTimeInterval(-2 * 86_400)
        let descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival < end && $0.arrival > earliest })
        let stays = (try? context.fetch(descriptor)) ?? []
        return stays.contains { ($0.departure ?? .distantFuture) > start }
    }

    private func record(_ location: CLLocation) {
        if let last = lastAcceptedLocation ?? pendingPoints.last?.location {
            let gap = location.timestamp.timeIntervalSince(last.timestamp)
            if gap > Tuning.gapBreak { flushChunk(carryOver: false) }
            let step = location.distance(from: last)
            guard step >= max(Tuning.minStepDistance, location.horizontalAccuracy * 0.5) || gap > Tuning.gapBreak else {
                if let bend = bends.bend(before: location, since: last) { keep(bend) }
                return
            }
        }
        keep(location)
    }

    private func keep(_ location: CLLocation) {
        lastAcceptedLocation = location
        pendingPoints.append(TrackPoint(location))
        if pendingPoints.count % 10 == 0 { PendingTrackStore.save(pendingPoints) }

        if let first = pendingPoints.first,
           pendingPoints.count >= Tuning.chunkMaxPoints || location.timestamp.timeIntervalSince(first.timestamp) >= Tuning.chunkMaxDuration {
            flushChunk(carryOver: true)
        }
    }

    /// Whether the first of these is where the stretch saved last ended.
    private func goesOn(_ points: [TrackPoint]) -> Bool { joint != nil && points.first == joint }

    /// Writes the pending points as a new chunk. With `carryOver`, the last point starts the
    /// next chunk so the line on the map stays continuous.
    private func flushChunk(carryOver: Bool) {
        let points = pendingPoints, joined = goesOn(points)
        pendingPoints = carryOver ? Array(points.suffix(1)) : []
        joint = pendingPoints.first
        if !carryOver { lastAcceptedLocation = nil }
        PendingTrackStore.save(pendingPoints)
        guard points.count >= 2, TrackPoint.distance(of: points) > 15 else { return }

        // The battery saver's fixes come minutes and hundreds of metres apart: there's nothing in them to put right.
        let settles = usesLiveUpdates
        // Saved right away so nothing is lost if iOS suspends us; what the motion chip felt puts it right for good, and
        // splits it into legs, a moment later.
        let chunk = TrackChunk(points: settles ? TrackSettler.settled(points, joined: joined) : points,
                               mode: MotionClassifier.mode(forSpeeds: points.map(\.speed)), tripID: activeTripID)
        context.insert(chunk)
        try? context.save()
        Task {
            let felt = settles ? await classifier.felt(during: points) : .init()
            let settled = settles ? TrackSettler.settled(points, felt: felt, joined: joined) : points
            // A walk to the bus stop and the ride after it are saved as two legs, not one.
            let legs = await classifier.legs(of: settled)
            guard chunk.modelContext != nil, !chunk.isDeleted else { return }
            // The stretch after this one goes on from where the line now ends.
            if carryOver, let end = settled.last, pendingPoints.first == points.last { pendingPoints[0] = end; joint = end }
            if TrackPoint.distance(of: settled) <= 15 {
                // The GPS wandered about while the phone lay still, and that was all.
                context.delete(chunk)
            } else if legs.count > 1 {
                for leg in legs where leg.points.count >= 2 {
                    context.insert(TrackChunk(points: leg.points, mode: leg.mode, tripID: chunk.tripID))
                }
                context.delete(chunk)
            } else if let leg = legs.first {
                chunk.modeRaw = leg.mode.rawValue
                if settles { chunk.take(settled) }
            }
            Diagnostics.record("chunk points=\(points.count)→\(settled.count) distance=\(Int(TrackPoint.distance(of: points)))→\(Int(TrackPoint.distance(of: settled)))m legs=\(legs.map(\.mode.rawValue).joined(separator: ","))")
            try? context.save()
            await joinJourney()
        }
    }

    // MARK: Stays

    private func detectStay(with location: CLLocation) {
        if let stay = openStay {
            if location.distance(from: stay.location) <= Tuning.stayRadius + location.horizontalAccuracy {
                refine(stay, with: location)
            } else {
                close(stay, at: location.timestamp)
                setAnchor(location)
            }
            return
        }

        guard var current = anchor, location.distance(from: current.location) <= Tuning.stayRadius else {
            setAnchor(location)
            return
        }
        current.latSum += location.coordinate.latitude
        current.lonSum += location.coordinate.longitude
        current.count += 1
        anchor = current
        anchorAccuracy = min(anchorAccuracy, location.horizontalAccuracy)
        if location.timestamp.timeIntervalSince(current.since) >= Tuning.stayMinimumDwell {
            beginStay(from: current)
        }
    }

    /// Starts watching a possible stay. A phone lying still may stop reporting fixes
    /// altogether, so the stay is confirmed by a timer rather than by the next fix.
    private func setAnchor(_ location: CLLocation) {
        anchor = (location, location.timestamp, location.coordinate.latitude, location.coordinate.longitude, 1)
        anchorAccuracy = location.horizontalAccuracy
        dwellTask?.cancel()
        let since = location.timestamp
        dwellTask = Task { [weak self] in
            let wait = Tuning.stayMinimumDwell - Date().timeIntervalSince(since)
            try? await Task.sleep(for: .seconds(max(1, wait)))
            // Fixes stop underground too. While the motion chip still feels a ride, the last
            // fix is where the signal went, not a place we stopped at.
            while !Task.isCancelled, let self, self.anchor?.since == since, await self.classifier.isRiding() {
                Diagnostics.record("stay held: still riding")
                try? await Task.sleep(for: .seconds(60))
            }
            guard let self, !Task.isCancelled, self.openStay == nil,
                  let current = self.anchor, current.since == since, self.isRecording else { return }
            self.beginStay(from: current)
            self.activity = .stationary
        }
    }

    /// Core Location says the phone has stopped: treat where we are as a stay right away.
    private func promoteAnchorIfStill(at location: CLLocation) {
        guard openStay == nil else { return }
        if let current = anchor, location.distance(from: current.location) <= Tuning.stayRadius {
            beginStay(from: current)
        } else {
            anchorAccuracy = location.horizontalAccuracy
            beginStay(from: (location, location.timestamp, location.coordinate.latitude, location.coordinate.longitude, 1))
        }
    }

    private func beginStay(from anchor: (location: CLLocation, since: Date, latSum: Double, lonSum: Double, count: Int)) {
        dwellTask?.cancel()
        let center = CLLocationCoordinate2D(latitude: anchor.latSum / Double(anchor.count),
                                            longitude: anchor.lonSum / Double(anchor.count))
        self.anchor = nil
        flushChunk(carryOver: true)

        // Stepping out for a few minutes (or a GPS wobble) shouldn't split one visit in two.
        if let previous = lastClosedStay(),
           let left = previous.departure, anchor.since.timeIntervalSince(left) < Tuning.stayMergeGap,
           previous.location.distance(from: CLLocation(latitude: center.latitude, longitude: center.longitude)) < Tuning.stayRadius {
            previous.departure = nil
            openStay = previous
            try? context.save()
            scheduleSettle()
            return
        }

        Diagnostics.record(String(format: "stay begin %.3f,%.3f samples=%d", center.latitude, center.longitude, anchor.count))
        let stay = Stay(arrival: anchor.since, coordinate: center)
        stay.sampleCount = anchor.count
        KnownPlaces.applyName(to: stay, in: context)
        context.insert(stay)
        openStay = stay
        tagger.noteAccuracy(anchorAccuracy, for: stay)
        try? context.save()
        tagger.enqueue()
        scheduleSettle()
    }

    private func refine(_ stay: Stay, with location: CLLocation) {
        guard location.horizontalAccuracy <= 30, stay.sampleCount < 200 else { return }
        tagger.noteAccuracy(location.horizontalAccuracy, for: stay)
        let n = Double(stay.sampleCount)
        stay.latitude = (stay.latitude * n + location.coordinate.latitude) / (n + 1)
        stay.longitude = (stay.longitude * n + location.coordinate.longitude) / (n + 1)
        stay.sampleCount += 1
    }

    private func close(_ stay: Stay, at date: Date) {
        Diagnostics.record("stay close duration=\(Int(date.timeIntervalSince(stay.arrival) / 60))min")
        openStay = nil
        // A stop shorter than the visit asked for in Settings isn't kept as one.
        if date.timeIntervalSince(stay.arrival) < max(Tuning.stayMinimumDuration, VisitRule.chosen ?? 0) {
            context.delete(stay)
        } else {
            stay.departure = date
        }
        try? context.save()
    }

    // MARK: Settling

    /// Live updates pause when the phone is still but wake every time it is picked up, so a day
    /// at the office kept GPS on about half the time. Once a stay has lasted a while, hand over
    /// to a geofence around it and turn GPS off until we leave.
    private func scheduleSettle() {
        guard let stay = openStay, activeTripID == nil, usesLiveUpdates, !isSettled else { return }
        settleTask?.cancel()
        let wait = Tuning.settleAfter - Date().timeIntervalSince(stay.arrival)
        settleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(0, wait)))
            // GPS goes quiet on a train underground and can call that still; the motion chip
            // still feels the ride, so wait until it agrees.
            while !Task.isCancelled, let self, self.openStay === stay, await self.classifier.isMoving() {
                Diagnostics.record("settle held: still moving")
                try? await Task.sleep(for: .seconds(120))
            }
            // Without live updates' own "stationary", a stay still open after this long is the
            // sign: leaving its radius would have closed it.
            guard let self, !Task.isCancelled, self.openStay === stay,
                  self.activity == .stationary || self.isUpdatingQuietly else { return }
            self.settle()
        }
    }

    private func settle() {
        guard let stay = openStay, isRecording, activeTripID == nil, usesLiveUpdates, !isSettled else { return }
        isSettled = true
        lastFixAt = nil
        updatesTask?.cancel()
        updatesTask = nil
        stopQuietUpdates()
        flushChunk(carryOver: false)
        Diagnostics.record("settle radius=\(Int(Tuning.fenceRadius))m \(Diagnostics.battery)")
        updateFence(around: stay.location.coordinate)
        // A third way to notice leaving, after the geofence and significant changes.
        manager.startMonitoringVisits()
        keepAliveWhileSettled()
        refreshWatch()
    }

    /// The first way to notice leaving: stay running on coarse updates (cell towers and Wi-Fi,
    /// no GPS) and ask the motion chip whether we've set off, as soon as it feels something and
    /// each minute in any case.
    private func keepAliveWhileSettled() {
        guard hasAlwaysPermission, !isKeepingAlive else { return }
        quietManager.allowsBackgroundLocationUpdates = true
        quietManager.showsBackgroundLocationIndicator = false
        quietManager.pausesLocationUpdatesAutomatically = false
        quietManager.desiredAccuracy = kCLLocationAccuracyThreeKilometers
        quietManager.distanceFilter = kCLDistanceFilterNone
        quietManager.startUpdatingLocation()
        isKeepingAlive = true
        keepAliveTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled, self.isSettled else { return }
                if await self.leaveIfSetOff() { return }
            }
        }
        classifier.watch { [weak self] in self?.feltMoving() }
    }

    /// Wakes the GPS if the phone has set off.
    private func leaveIfSetOff(surely: Bool = false) async -> Bool {
        guard await classifier.hasSetOff(surely: surely), !Task.isCancelled, isSettled else { return false }
        Diagnostics.record("left by motion \(Diagnostics.battery)")
        leftFence()
        return true
    }

    /// The way before the GPS wakes is drawn as one straight line, and a car is half a kilometre
    /// down the road by the next full minute: from the first step on, it's asked every few seconds.
    private func feltMoving() {
        guard isSettled, feltTask == nil else { return }
        feltTask = Task { [weak self] in
            for _ in 0..<12 {
                try? await Task.sleep(for: .seconds(10))
                guard let self, !Task.isCancelled, self.isSettled else { return }
                if await self.leaveIfSetOff(surely: true) { return }
            }
            if !Task.isCancelled { self?.feltTask = nil }
        }
    }

    private func stopKeepingAlive() {
        keepAliveTask?.cancel()
        keepAliveTask = nil
        feltTask?.cancel()
        feltTask = nil
        classifier.stopWatching()
        guard isKeepingAlive else { return }
        isKeepingAlive = false
        if !isUpdatingQuietly { quietManager.stopUpdatingLocation() }
    }

    private func unsettle() {
        settleTask?.cancel()
        settleTask = nil
        stopKeepingAlive()
        guard isSettled else {
            // After a relaunch the monitor may still hold a fence from before; clear it.
            if fenceMonitor == nil, isRecording { updateFence(around: nil) }
            return
        }
        isSettled = false
        updateFence(around: nil)
    }

    private func leftFence() {
        guard isSettled else { return }
        Diagnostics.record("fence exit \(Diagnostics.battery)")
        // GPS was off on the way to the edge of the fence; start the path at the stay so it
        // doesn't begin 150 m down the road.
        if isRecording, let stay = openStay, pendingPoints.isEmpty {
            pendingPoints = [TrackPoint(CLLocation(coordinate: stay.location.coordinate, altitude: 0, horizontalAccuracy: 10,
                                                   verticalAccuracy: -1, timestamp: Date()))]
        }
        if isRecording { start() } else { unsettle() }
    }

    /// Adds or removes the stay geofence, one change at a time and in order.
    private func updateFence(around center: CLLocationCoordinate2D?) {
        let previous = fenceWork
        let monitor = monitorTask()
        fenceWork = Task {
            await previous?.value
            let monitor = await monitor.value
            if let center {
                let condition = CLMonitor.CircularGeographicCondition(center: center, radius: Tuning.fenceRadius)
                await monitor.add(condition, identifier: Self.fenceID, assuming: .satisfied)
            } else {
                await monitor.remove(Self.fenceID)
            }
        }
    }

    /// One monitor for the app's lifetime; its events also arrive when iOS relaunches us for them.
    private func monitorTask() -> Task<CLMonitor, Never> {
        if let fenceMonitor { return fenceMonitor }
        let task = Task { [weak self] in
            let monitor = await CLMonitor("StayFence")
            Task {
                do {
                    for try await event in await monitor.events
                    where event.identifier == Self.fenceID && event.state == .unsatisfied {
                        self?.leftFence()
                    }
                } catch {
                    Diagnostics.record("fence ended error=\(error.localizedDescription)")
                }
            }
            return monitor
        }
        fenceMonitor = task
        return task
    }

    /// When the last place left at or before `moment` was left.
    private func departure(before moment: Date) -> Date? {
        var descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.departure != nil && $0.sourceRaw == nil },
                                               sortBy: [SortDescriptor(\.arrival, order: .reverse)])
        descriptor.fetchLimit = 20
        let stays = (try? context.fetch(descriptor)) ?? []
        return stays.compactMap(\.departure).filter { $0 <= moment }.max()
    }

    /// Journeys of the last week read again once, now that a flight takes in what the motion
    /// chip felt on board and a journey that ended in a gap is read as a whole.
    private func rejoinRecentJourneys() async {
        let key = "tracks.journeysJoined.v2"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.arrival > weekAgo && $0.departure != nil && $0.sourceRaw == nil },
                                               sortBy: [SortDescriptor(\.arrival)])
        for stay in (try? context.fetch(descriptor)) ?? [] {
            guard let departure = stay.departure else { continue }
            await joinJourney(since: departure)
        }
    }

    private func lastClosedStay() -> Stay? {
        // Visits found in photos aren't reopened by live recording.
        var descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.departure != nil && $0.sourceRaw == nil },
                                               sortBy: [SortDescriptor(\.arrival, order: .reverse)])
        descriptor.fetchLimit = 1
        return try? context.fetch(descriptor).first
    }

    #if DEBUG
    /// Sample data is written after the engine has looked for an open stay in the empty store.
    func restoreOpenStayAfterSampleData() { restoreOpenStay() }
    #endif

    private func restoreOpenStay() {
        let descriptor = FetchDescriptor<Stay>(predicate: #Predicate { $0.departure == nil },
                                               sortBy: [SortDescriptor(\.arrival, order: .reverse)])
        // Not recording here: an open stay belongs to another device that is, so leave it be.
        guard isRecording else {
            openStay = nil
            return
        }
        let open = (try? context.fetch(descriptor)) ?? []
        openStay = open.first
        // Another device or an old crash may have left extra open stays behind.
        for stale in open.dropFirst() { stale.departure = stale.arrival.addingTimeInterval(Tuning.stayMinimumDuration) }
    }
}

private final class QuietUpdatesDelegate: NSObject, CLLocationManagerDelegate {
    var onLocations: (([CLLocation]) -> Void)?
    var onFailure: ((Error) -> Void)?

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        onLocations?(locations)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        onFailure?(error)
    }
}

private final class AuthorizationDelegate: NSObject, CLLocationManagerDelegate {
    var onChange: ((CLLocationManager) -> Void)?
    var onLocations: (([CLLocation]) -> Void)?
    var onVisit: ((CLVisit) -> Void)?

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        onChange?(manager)
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        onLocations?(locations)
    }

    func locationManager(_ manager: CLLocationManager, didVisit visit: CLVisit) {
        onVisit?(visit)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

/// Points not yet written as a chunk, kept on disk so a terminated app loses nothing.
enum PendingTrackStore {
    private static var url: URL {
        URL.applicationSupportDirectory.appending(path: "pending-track.bin")
    }

    static func save(_ points: [TrackPoint]) {
        try? FileManager.default.createDirectory(at: URL.applicationSupportDirectory, withIntermediateDirectories: true)
        try? TrackCodec.encode(points).write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func load() -> [TrackPoint] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return TrackCodec.decode(data)
    }
}

/// Whether a spot is at a station, to tell a subway ride from any other ride through a gap.
@MainActor
enum TransitStations {
    static func isNear(_ location: CLLocation, radius: CLLocationDistance = 400) async -> Bool {
        let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: radius)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.publicTransport])
        guard let response = try? await MKLocalSearch(request: request).start() else { return false }
        return response.mapItems.contains { $0.pointOfInterestCategory == .publicTransport }
    }

    /// Whether a spot is within a kilometre of a railway station (stations are large, and
    /// the fixes on the way in and out are rough).
    static func isNearRailway(_ location: CLLocation) async -> Bool {
        await cached("rail", location) {
            var asked = 0
            for query in ["火车站", "train station"] {
                let request = MKLocalSearch.Request()
                request.naturalLanguageQuery = query
                request.region = MKCoordinateRegion(center: location.coordinate, latitudinalMeters: 3_000, longitudinalMeters: 3_000)
                request.resultTypes = .pointOfInterest
                guard let items = await found(MKLocalSearch(request: request)) else { continue }
                asked += 1
                if items.contains(where: { item in
                    item.pointOfInterestCategory == .publicTransport && isRail(item.name ?? "")
                        && CLLocation(latitude: item.placemark.coordinate.latitude, longitude: item.placemark.coordinate.longitude)
                            .distance(from: location) <= 1_000
                }) { return true }
            }
            return asked == 2 ? false : nil
        }
    }

    /// Whether a spot is at an airport: within 5 km, since the terminal, the runway and the
    /// first fix after landing can be far apart.
    static func isNearAirport(_ location: CLLocation) async -> Bool {
        await cached("air", location) {
            let request = MKLocalPointsOfInterestRequest(center: location.coordinate, radius: 5_000)
            request.pointOfInterestFilter = MKPointOfInterestFilter(including: [.airport])
            return await found(MKLocalSearch(request: request))?.contains { $0.pointOfInterestCategory == .airport }
        }
    }

    /// Names that mean a railway station rather than a metro or bus stop.
    nonisolated static func isRail(_ name: String) -> Bool {
        let lower = name.lowercased()
        let words = ["火车", "火車", "高铁", "高鐵", "铁路", "鐵路", "railway", "train station", "rail station", "新幹線", "鉄道"]
        if words.contains(where: { lower.contains($0) }) { return true }
        // Chinese rail stations are often just "杭州东站"; metro stops add 地铁 or a line.
        guard !name.contains("地铁"), !name.contains("地鐵"), !name.contains("公交"), name.count <= 6 else { return false }
        return ["东站", "西站", "南站", "北站", "東站"].contains { name.hasSuffix($0) }
    }

    private static var answers: [String: Bool] = [:]

    /// What the map knows there: empty when that is nothing, nil when it couldn't be asked.
    private static func found(_ search: MKLocalSearch) async -> [MKMapItem]? {
        do {
            return try await search.start().mapItems
        } catch let error as MKError where error.code == .placemarkNotFound {
            return []
        } catch {
            return nil
        }
    }

    /// `ask` says nil when it couldn't find out: with no network just off a train, that isn't a no to be remembered.
    private static func cached(_ kind: String, _ location: CLLocation, _ ask: () async -> Bool?) async -> Bool {
        // About 1 km cells: the same station is asked about once.
        let key = "\(kind) \((location.coordinate.latitude * 100).rounded()) \((location.coordinate.longitude * 100).rounded())"
        if let known = answers[key] { return known }
        guard let answer = await ask() else { return false }
        answers[key] = answer
        return answer
    }
}
