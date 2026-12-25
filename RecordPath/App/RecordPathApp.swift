import SwiftUI
import CloudKit
import SwiftData
import UserNotifications

@main
struct RecordPathApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase
    // Created at launch, including background relaunches triggered by location events,
    // so recording resumes before any UI exists.
    private let services = AppServices.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(services.engine)
                .environment(services.activity)
                .environment(services.account)
                .environment(services.notifier)
                .environment(\.placeTagger, services.tagger)
        }
        .modelContainer(services.container)
        .onChange(of: scenePhase, initial: true) { _, phase in
            switch phase {
            case .background:
                Diagnostics.record("phase background")
                services.engine.persistNow()
            case .active:
                Diagnostics.record("phase active \(Diagnostics.battery)")
                services.engine.refreshState()
                services.tagger.enqueue()
                services.liveRecording.refreshNow()
                services.notifier.checkPeriodically()
                PlaceSummaries.shared.setNeedsRefresh()
                Task {
                    await services.activity.refreshToday()
                    await services.notifier.refreshAuthorization()
                    services.watch.scheduleUpdate(immediately: true)
                    await services.account.verifyCredential()
                    try? await ParallelSharing.shared.upload()
                }
            default:
                break
            }
        }
    }
}

@MainActor
final class AppServices {
    static let shared = AppServices()

    let container: ModelContainer
    let tagger: PlaceTagger
    let engine: LocationEngine
    let activity: ActivityProvider
    let account: AccountManager
    let watch: WatchBridge
    let liveRecording: LiveRecording
    let notifier: Notifier
    private let notificationPresenter = NotificationPresenter()

    private init() {
        // Before anything builds a string, so even background launches use the chosen language.
        _ = LanguageSettings.shared
        Diagnostics.launched()
        let began = Date()
        CrashReports.shared.start()
        let inMemory = ProcessInfo.processInfo.arguments.contains("-uiTesting")
        container = PersistenceController.makeContainer(inMemory: inMemory)
        tagger = PlaceTagger(context: container.mainContext)
        engine = LocationEngine(context: container.mainContext, tagger: tagger)
        activity = ActivityProvider()
        account = AccountManager()
        watch = WatchBridge(context: container.mainContext, engine: engine, activity: activity)
        watch.activate()
        liveRecording = LiveRecording(context: container.mainContext, engine: engine)
        liveRecording.activate()
        notifier = Notifier(context: container.mainContext, activity: activity)
        PlaceSummaries.shared.attach(container.mainContext)
        ParallelSharing.shared.attach(container)
        RouteAtlas.shared.attach(container)
        Nationality.observeOtherDevices()
        _ = CloudSync.shared
        tagger.onTagged = { [notifier] stay in
            notifier.placeTagged(stay)
            notifier.checkPeriodically()
        }
        tagger.onPhotosTagged = { [notifier] in notifier.checkMilestones() }
        PlaceSummaries.shared.onStamps = { [notifier] book in notifier.checkStamps(book) }
        #if DEBUG
        // Launched with -ceremonySamples: one of each ceremony, for trying them out.
        // Launched with -stressData on an empty store: thousands of places, for checking long lists.
        // -demoData does the same with the sample days alone, for screenshots.
        let empty = (try? container.mainContext.fetchCount(FetchDescriptor<Stay>())) == 0
        if empty, ProcessInfo.processInfo.arguments.contains("-stressData") || ProcessInfo.processInfo.arguments.contains("-demoData") {
            DemoData.generate(in: container.mainContext)
            if ProcessInfo.processInfo.arguments.contains("-stressData") { DemoData.photoStress(in: container.mainContext) }
            engine.restoreOpenStayAfterSampleData()
        }
        // Launched with -trackStress as well: half a year of everyday routes, and one put in by hand.
        if empty, ProcessInfo.processInfo.arguments.contains("-trackStress") { DemoData.trackStress(in: container.mainContext) }
        if ProcessInfo.processInfo.arguments.contains("-hitchLog") { HitchLog.shared.start(tour: ProcessInfo.processInfo.arguments.contains("-hitchTour")) }
        HitchPages.shared.openReplay(from: ProcessInfo.processInfo.arguments)
        // Launched with -demoWorld: travels to many countries and cities on top, to fill the rows on Places.
        if ProcessInfo.processInfo.arguments.contains("-demoWorld") { DemoData.worldTravels(in: container.mainContext) }
        // Launched with -demoYears: a year before this one in another city, for the stats page's stories of everyday life.
        if ProcessInfo.processInfo.arguments.contains("-demoYears") { DemoData.earlierYears(in: container.mainContext) }
        // Launched with -demoNames en, ja, zh-Hant (or zh): the sample data's names in that language.
        if let flag = ProcessInfo.processInfo.arguments.firstIndex(of: "-demoNames"), flag + 1 < ProcessInfo.processInfo.arguments.count {
            DemoData.rename(to: ProcessInfo.processInfo.arguments[flag + 1], in: container.mainContext)
        }
        // Launched with -photoSpreadSample: yesterday's places with one, two, three and six photos.
        if ProcessInfo.processInfo.arguments.contains("-photoSpreadSample") { DemoData.photoSpread(in: container.mainContext) }
        // And on the sample trip's days, for its album.
        if ProcessInfo.processInfo.arguments.contains("-photoSpreadSample") { DemoData.tripPhotoSpread(in: container.mainContext) }
        // Launched with -stampPhotoSample: a photo on the first day in each country abroad, for the stamp pages.
        if ProcessInfo.processInfo.arguments.contains("-stampPhotoSample") { DemoData.stampPhotos(in: container.mainContext) }
        // Launched with -sampleVisas: a passport and a few visas, for the wallet's screenshots.
        if ProcessInfo.processInfo.arguments.contains("-sampleVisas") { TravelDocuments.shared.loadSamples() }
        // Launched with -blindBoxSample: a kept ticket reached, to try the arrival.
        if ProcessInfo.processInfo.arguments.contains("-blindBoxSample") { BlindBoxStore.shared.addSample() }
        if ProcessInfo.processInfo.arguments.contains("-blindBoxReset") { BlindBoxStore.shared.resetToday() }
        // Launched with -reunionSample: the sample trip's 灵隐寺 becomes a return after two years.
        if ProcessInfo.processInfo.arguments.contains("-reunionSample") { DemoData.reunion(in: container.mainContext) }
        // Launched with -metroSample: yesterday morning has a ride on Singapore's MRT to lay on its line.
        if ProcessInfo.processInfo.arguments.contains("-metroSample") { DemoData.singaporeMetro(in: container.mainContext) }
        // Launched with -gapSample: yesterday's record breaks twice, to put the ways in by hand.
        if ProcessInfo.processInfo.arguments.contains("-gapSample") { DemoData.recordingGaps(in: container.mainContext) }
        // Launched with -yearAbroad: a year of journeys to eleven countries, for the year report's maps.
        if ProcessInfo.processInfo.arguments.contains("-yearAbroad") { DemoData.yearAbroad(in: container.mainContext) }
        // Launched with -everyWay: yesterday by every way of travelling, for the replay.
        if ProcessInfo.processInfo.arguments.contains("-everyWay") { DemoData.everyWay(in: container.mainContext) }
        // Launched with -splitStaySample: yesterday's time at home was recorded as two visits, to join.
        if ProcessInfo.processInfo.arguments.contains("-splitStaySample") { DemoData.splitStay(in: container.mainContext) }
        // Launched with -tripPromptSample start, moveOn or end: today set up for that trip card.
        if let flag = ProcessInfo.processInfo.arguments.firstIndex(of: "-tripPromptSample"), flag + 1 < ProcessInfo.processInfo.arguments.count {
            DemoData.tripPrompt(ProcessInfo.processInfo.arguments[flag + 1], in: container.mainContext)
        }
        // Launched with -openLastWeek: as if the weekly notification had just been tapped.
        if ProcessInfo.processInfo.arguments.contains("-openLastWeek") { NotificationJumps.shared.week = WeekRecap.lastWeek().start }
        // Followed by a kind ("province", "city", ...) for just that one.
        let arguments = ProcessInfo.processInfo.arguments
        if let flag = arguments.firstIndex(of: "-ceremonySamples") {
            Celebrations.shared.pending.forEach(Celebrations.shared.finish)
            Celebrations.shared.addSamples()
            if flag + 1 < arguments.count, let kind = Celebrations.Item.Kind(rawValue: arguments[flag + 1]) {
                Celebrations.shared.pending.filter { $0.kind != kind }.forEach(Celebrations.shared.finish)
            }
        }
        // Launched with -ceremonyWaiting as well: the samples as if their ceremony had been
        // closed at once, waiting in the passport behind its gold dot.
        if arguments.contains("-ceremonyWaiting") { Celebrations.shared.postponeAll() }
        #endif
        UNUserNotificationCenter.current().delegate = notificationPresenter
        Diagnostics.record(String(format: "launch ready in %.1fs", Date().timeIntervalSince(began)))
    }
}

private struct PlaceTaggerKey: EnvironmentKey {
    static let defaultValue: PlaceTagger? = nil
}

extension EnvironmentValues {
    var placeTagger: PlaceTagger? {
        get { self[PlaceTaggerKey.self] }
        set { self[PlaceTaggerKey.self] = newValue }
    }
}

/// Shows the app's notifications even while it's open, as a banner.
private final class NotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    /// A tapped notification opens what it was about.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        await MainActor.run { NotificationJumps.shared.open(response) }
    }
}

/// Hands invitations to 平行足迹 to the app: tapped in Messages or Mail, or opened from a link.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }
}

final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options connectionOptions: UIScene.ConnectionOptions) {
        if let metadata = connectionOptions.cloudKitShareMetadata {
            Task { @MainActor in await ParallelSharing.shared.accept(metadata) }
        }
        // The app was closed when an invitation link was tapped.
        let links = connectionOptions.urlContexts.map(\.url) + connectionOptions.userActivities.compactMap(\.webpageURL)
        if let link = links.first { open(link) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith cloudKitShareMetadata: CKShare.Metadata) {
        Task { @MainActor in await ParallelSharing.shared.accept(cloudKitShareMetadata) }
    }

    /// `waytrace://join`, from the button on the invite page.
    func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) {
        if let link = URLContexts.first?.url { open(link) }
    }

    /// The invite page's own address, tapped in Messages, WhatsApp or anywhere else that
    /// hands links to the system.
    func scene(_ scene: UIScene, continue userActivity: NSUserActivity) {
        if userActivity.activityType == NSUserActivityTypeBrowsingWeb, let link = userActivity.webpageURL { open(link) }
    }

    private func open(_ link: URL) {
        Task { @MainActor in await ParallelSharing.shared.open(invite: link) }
    }
}
