import SwiftUI
import SwiftData

struct RootView: View {
    @AppStorage("onboarding.completed") private var onboardingCompleted = false
    @State private var parallel = ParallelSharing.shared
    @State private var navigator = AppNavigator()
    @State private var showingSettings = false
    @State private var ceremony: [Celebrations.Item] = []
    @State private var showingCeremony = false
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.modelContext) private var context
    private var language = LanguageSettings.shared
    private var celebrations = Celebrations.shared
    private var jumps = NotificationJumps.shared

    var body: some View {
        ZStack {
            if onboardingCompleted {
                MainTabView(showingSettings: $showingSettings)
                    .transition(.opacity.combined(with: .scale(scale: 1.04)))
            } else {
                OnboardingView { onboardingCompleted = true }
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.5), value: onboardingCompleted)
        // One look throughout: dark, on black, like the night the globe and the roads are
        // drawn in. Maps, photos and flags read best on it; the passport and visas, being
        // objects, keep their own colours.
        .preferredColorScheme(.dark)
        // Rebuilding on a language change re-renders every string, including ones computed
        // in code; Settings stays open because it's presented from outside this subtree.
        .id(language.language)
        .sheet(isPresented: $showingSettings) {
            SettingsView()
                .id(language.language)
        }
        .fullScreenCover(isPresented: $showingCeremony) {
            CeremonyView(items: ceremony)
                .environment(\.locale, language.locale)
        }
        .overlay(alignment: .top) {
            if onboardingCompleted, !showingCeremony, !showingSettings, scenePhase == .active,
               celebrations.ceremonies.isEmpty, let sight = celebrations.nextSight {
                SightBanner(item: sight) { celebrations.finish(sight) }
                    .id(sight.id)
            }
        }
        .onChange(of: scenePhase, initial: true) { presentCeremonyIfDue() }
        .task(priority: .background) {
            // Once the first page has settled and the places are in: the roads travelled, the cards at the top of the
            // trip page and the passport's leather, before any of them is opened.
            try? await Task.sleep(for: .seconds(1.5))
            await PlaceSummaries.shared.untilTold()
            guard onboardingCompleted, !Task.isCancelled else { return }
            await RouteAtlas.shared.warm()
            await TripCards.warm(in: context)
            try? await Task.sleep(for: .seconds(2))
            await Task.detached(priority: .background) {
                LeatherGrain.prepare()
                PictureStore.trim()
            }.value
        }
        // Tickets kept from the blind box: photos and other devices can reach them too.
        .task(id: PlaceSummaries.shared.revision) {
            guard !BlindBoxStore.shared.waiting.isEmpty else { return }
            BlindBoxStore.shared.settle(visits: PlaceSummaries.shared.marks.filter { !$0.isAirport }
                .map { MustSee.Visit(latitude: $0.latitude, longitude: $0.longitude, arrival: $0.arrival, countryCode: $0.countryCode) })
        }
        .onChange(of: celebrations.ceremonies.count) { presentCeremonyIfDue() }
        .onChange(of: showingSettings) { presentCeremonyIfDue() }
        // Someone's invitation to 平行足迹 was just accepted: offer to share back.
        .sheet(item: Binding(get: { parallel.justAccepted }, set: { parallel.justAccepted = $0 })) { ShareBackSheet(friend: $0) }
        // Invitation links: the invite page's address, or waytrace://join from its button.
        // waytrace://year, from the Year in Footprints event on the App Store, opens the year's story.
        // waytrace://today and waytrace://footprints come from the Home and Lock Screen widgets.
        .onOpenURL { link in
            if link.isFileURL {
                // A backup, opened from Files or sent over with AirDrop.
                showingSettings = false
                BackupCenter.shared.open(link)
            } else if AppNavigator.isYearReportLink(link) {
                guard onboardingCompleted else { return }
                showingSettings = false
                navigator.showYearReport()
            } else if let section = AppNavigator.widgetSection(link) {
                guard onboardingCompleted else { return }
                showingSettings = false
                if section == .today { navigator.showToday() } else { navigator.section = section }
            } else {
                Task { await parallel.open(invite: link) }
            }
        }
        .overlay(alignment: .top) { RestoringCapsule() }
        .modifier(BackupAlerts(isInFront: !showingSettings))
        // The weekly notification, tapped: its week, in Stats.
        .onChange(of: jumps.week, initial: true) {
            guard let week = jumps.week, onboardingCompleted else { return }
            jumps.week = nil
            showingSettings = false
            navigator.showWeek(starting: week)
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            if let link = activity.webpageURL { Task { await parallel.open(invite: link) } }
        }
        .overlay(alignment: .top) {
            if parallel.isOpeningInvite {
                Label { Text("正在打开邀请…") } icon: { ProgressView() }
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16).padding(.vertical, 10)
                    .glassEffect(.regular, in: .capsule)
                    .padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(Theme.quick, value: parallel.isOpeningInvite)
        // Any other end to opening an invitation is said, so a tapped link never does nothing.
        .alert(parallel.acceptNotice?.title ?? "", isPresented: Binding(get: { parallel.acceptNotice != nil }, set: { if !$0 { parallel.acceptNotice = nil } })) {
            Button("好") { parallel.acceptNotice = nil }
        } message: {
            Text(parallel.acceptNotice?.message ?? "")
        }
        .environment(navigator)
        .environment(\.locale, language.locale)
    }

    /// Firsts play once, the next time the app is in front with nothing else on top.
    private func presentCeremonyIfDue() {
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            let items = celebrations.ceremonies
            guard onboardingCompleted, scenePhase == .active, !showingSettings, !showingCeremony, !items.isEmpty else { return }
            ceremony = items
            showingCeremony = true
        }
    }
}

struct MainTabView: View {
    @Binding var showingSettings: Bool
    @Environment(AppNavigator.self) private var navigator

    var body: some View {
        @Bindable var navigator = navigator
        TabView(selection: $navigator.section) {
            Tab("今天", systemImage: "point.topright.filled.arrow.triangle.backward.to.point.bottomleft.scurvepath", value: .today) {
                TodayView(showingSettings: $showingSettings)
            }
            Tab("足迹", systemImage: "globe.asia.australia.fill", value: .world) {
                WorldView(showingSettings: $showingSettings)
            }
            Tab("旅程", systemImage: "suitcase.rolling.fill", value: .trips) {
                TripsView(showingSettings: $showingSettings)
            }
            Tab("统计", systemImage: "chart.bar.xaxis", value: .stats) {
                StatsView(showingSettings: $showingSettings)
            }
        }
        .sensoryFeedback(.selection, trigger: navigator.section)
    }
}

/// The avatar button in every tab's toolbar that opens settings, like Apple's own apps.
struct ProfileToolbarButton: View {
    @Binding var showingSettings: Bool

    var body: some View {
        Button {
            showingSettings = true
        } label: {
            Avatar(size: 32)
        }
        .accessibilityLabel("设置")
    }
}

/// The user's photo, or their initial, or a placeholder.
struct Avatar: View {
    let size: CGFloat
    @Environment(AccountManager.self) private var account

    var body: some View {
        Group {
            if let image = account.avatar {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else if let initial = account.profile.displayName?.first {
                Text(String(initial))
                    .font(.system(size: size * 0.45, weight: .semibold, design: .rounded))
                    .foregroundStyle(.black.opacity(0.85))
                    .frame(width: size, height: size)
                    .background(Circle().fill(Theme.brand.gradient))
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(Theme.brand)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}
