import SwiftUI
import AuthenticationServices
import CoreLocation

/// Six short steps: what the app does, how to record (all day or only when asked), location
/// (When In Use, then Always for all-day recording), steps, the places in your photos stamped
/// into a passport, and an optional Sign in with Apple.
/// Every permission can be skipped and granted later.
struct OnboardingView: View {
    var onFinish: () -> Void

    @Environment(LocationEngine.self) private var engine
    @Environment(ActivityProvider.self) private var activity
    @Environment(AccountManager.self) private var account

    enum Step: Int, CaseIterable { case welcome, mode, location, activity, photos, account }
    @State private var step: Step = .welcome
    @State private var recordsAllDay = true

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                switch step {
                case .welcome: welcome
                case .mode: mode
                case .location: location
                case .activity: activityStep
                case .photos: PhotosStep(onDone: advance)
                case .account: accountStep
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                                    removal: .move(edge: .leading).combined(with: .opacity)))
            .id(step)

            pageDots.padding(.top, 20).padding(.bottom, 8)
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
        .background(alignment: .top) {
            LinearGradient(colors: [Theme.brand.opacity(0.18), .clear], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        }
        .sensoryFeedback(.impact(weight: .light), trigger: step)
        .onAppear {
            // Shown again from Settings: start from how recording is set now, rather than
            // quietly switching all-day recording on. A new install still starts on all day.
            if UserDefaults.standard.object(forKey: "tracking.enabled") != nil { recordsAllDay = engine.isEnabled }
        }
    }

    private func advance() {
        guard let next = Step(rawValue: step.rawValue + 1) else { finish(); return }
        withAnimation(Theme.quick) { step = next }
    }

    private func finish() {
        engine.isEnabled = recordsAllDay && engine.hasAnyPermission
        onFinish()
    }

    private var languageMenu: some View {
        Menu {
            ForEach(AppLanguage.allCases) { language in
                Button {
                    withAnimation(Theme.quick) { LanguageSettings.shared.set(language) }
                } label: {
                    if language == LanguageSettings.shared.language {
                        Label(language.nativeName, systemImage: "checkmark")
                    } else {
                        Text(verbatim: language.nativeName)
                    }
                }
            }
        } label: {
            Label("语言", systemImage: "globe")
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
        }
    }

    private var pageDots: some View {
        HStack(spacing: 8) {
            ForEach(Step.allCases, id: \.self) { item in
                Capsule()
                    .fill(item == step ? Color.primary : Color.secondary.opacity(0.3))
                    .frame(width: item == step ? 20 : 7, height: 7)
            }
        }
        .animation(Theme.quick, value: step)
        .accessibilityHidden(true)
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(spacing: 24) {
            HStack {
                Spacer()
                languageMenu
            }
            Spacer(minLength: 0)
            HeroSymbol(systemName: "point.topright.filled.arrow.triangle.backward.to.point.bottomleft.scurvepath", tint: Theme.brand)
            VStack(spacing: 10) {
                Text("走过的路，都会被记住")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                Text("漫迹在后台安静地记录你每天的轨迹，自动整理去过的地方、城市和国家。")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 20) {
                FeatureRow(symbol: "map.fill", tint: Theme.brand, title: "每一条路都在地图上",
                           detail: "全天自动记录，或只在你想记录时记录。放大地图就能看到走过的每条街。")
                FeatureRow(symbol: "flag.2.crossed.fill", tint: Theme.brand, title: "足迹自动标注",
                           detail: "国家、城市和知名景点会被自动识别。")
                FeatureRow(symbol: "lock.icloud.fill", tint: Theme.brand, title: "只属于你",
                           detail: "数据只保存在你的设备和你自己的 iCloud 中。")
            }
            Spacer(minLength: 0)
            PrimaryButton(title: "开始使用", action: advance)
        }
    }

    private var mode: some View {
        VStack(spacing: 28) {
            Spacer()
            VStack(spacing: 10) {
                Text("你想怎么记录？")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text("随时可以在“设置”里更改。")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            VStack(spacing: 12) {
                ModeChoice(symbol: "infinity", tint: Theme.brand, title: "全天自动记录", badge: "推荐",
                           detail: "出门就有轨迹，不用操心。手机不动时定位自动休眠，在一个地方待久了会完全关闭 GPS。",
                           isSelected: recordsAllDay) { recordsAllDay = true }
                ModeChoice(symbol: "record.circle", tint: Theme.brand, title: "想记录时再记录", badge: nil,
                           detail: "只在你点“开始记录”时记录，适合旅行、徒步和骑行。其他时间完全不使用位置。",
                           isSelected: !recordsAllDay) { recordsAllDay = false }
            }
            .sensoryFeedback(.selection, trigger: recordsAllDay)
            Spacer()
            PrimaryButton(title: "继续", action: advance)
        }
    }

    /// Manual recording only needs When In Use: a recording started in the app keeps going in
    /// the background. Only all-day recording asks for Always.
    private var needsAlways: Bool { recordsAllDay }

    private var location: some View {
        VStack(spacing: 28) {
            Spacer()
            HeroSymbol(systemName: engine.hasAlwaysPermission ? "location.fill.viewfinder" : "location.fill", tint: Theme.brand)
            VStack(spacing: 10) {
                Text(needsAlways && engine.hasAnyPermission && !engine.hasAlwaysPermission ? "再多一步：始终允许" : "允许访问你的位置")
                    .font(.title.bold())
                    .multilineTextAlignment(.center)
                Text(locationExplanation)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if needsAlways && engine.hasAnyPermission && !engine.hasAlwaysPermission {
                PermissionHint(text: "在弹出的对话框里选择“更改为始终允许”。")
            }
            Spacer()
            VStack(spacing: 12) {
                switch engine.authorization {
                case .notDetermined:
                    PrimaryButton(title: "允许访问位置") { engine.requestWhenInUse() }
                case .authorizedWhenInUse where needsAlways:
                    PrimaryButton(title: "改为始终允许") { engine.requestAlways() }
                    SecondaryButton(title: "以后再说", action: advance)
                case .authorizedWhenInUse, .authorizedAlways:
                    PrimaryButton(title: "继续", action: advance)
                default:
                    PrimaryButton(title: "打开设置") { openSettings() }
                    SecondaryButton(title: "跳过", action: advance)
                }
            }
        }
        .onChange(of: engine.authorization) { _, status in
            if status == .authorizedAlways || (!needsAlways && status == .authorizedWhenInUse) {
                Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    // "继续" may have been tapped meanwhile; don't skip the step after.
                    if step == .location { advance() }
                }
            }
        }
    }

    private var locationExplanation: LocalizedStringKey {
        switch engine.authorization {
        case .authorizedWhenInUse where !needsAlways:
            "可以开始了。在“今天”页右上角点“开始记录”，锁屏后也会继续记录，直到你结束。"
        case .authorizedWhenInUse:
            "选择“始终允许”后，即使你没有打开 App，轨迹也会被记录下来，记录更完整，灵动岛上也不会一直显示定位图标。手机静止时会自动暂停定位，尽量省电。"
        case .denied, .restricted:
            "定位权限已关闭。你可以在“设置”里打开，漫迹才能记录轨迹。"
        default:
            "漫迹用你的位置来画出走过的路线、识别停留的地点。位置数据不会离开你的设备和 iCloud。"
        }
    }

    private var activityStep: some View {
        VStack(spacing: 28) {
            Spacer()
            HeroSymbol(systemName: "figure.walk.motion", tint: Theme.brand)
            VStack(spacing: 10) {
                Text("步数与运动方式")
                    .font(.title.bold())
                Text("读取“健康”里的步数和步行距离，并识别你是在步行、骑行还是乘车，让每天的记录更完整。")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: 12) {
                PrimaryButton(title: "允许读取") {
                    Task {
                        await activity.requestAuthorization()
                        _ = await activity.activity(from: Date(), days: 1)
                        advance()
                    }
                }
                SecondaryButton(title: "以后再说", action: advance)
            }
        }
    }

    private var accountStep: some View {
        VStack(spacing: 28) {
            Spacer()
            HeroSymbol(systemName: "person.crop.circle.badge.checkmark", tint: Theme.brand)
            VStack(spacing: 10) {
                Text("登录以同步资料")
                    .font(.title.bold())
                Text("使用 Apple 登录来保存你的名字，并在你的所有设备上保持一致。不登录也能使用全部功能。")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            Spacer()
            VStack(spacing: 12) {
                if account.isSignedIn {
                    Label("已登录为 \(account.greetingName)", systemImage: "checkmark.circle.fill")
                        .font(.headline)
                        .foregroundStyle(Theme.brand)
                        .frame(height: 52)
                    PrimaryButton(title: "完成", action: finish)
                } else {
                    SignInWithAppleButton(.signIn, onRequest: account.configure) { result in
                        account.handle(result)
                        if account.isSignedIn { finish() }
                    }
                    .signInWithAppleButtonStyle(.black)
                    .frame(height: 52)
                    .clipShape(.capsule)
                    if let error = account.lastError {
                        Text(error).font(.footnote).foregroundStyle(.red).multilineTextAlignment(.center)
                    }
                    SecondaryButton(title: "暂不登录", action: finish)
                }
            }
        }
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

// MARK: - Building blocks

private struct HeroSymbol: View {
    let systemName: String
    let tint: Color
    @State private var appeared = false

    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 64, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 120, height: 120)
            .background(RoundedRectangle.card.fill(tint.opacity(0.14)))
            .overlay(RoundedRectangle.card.strokeBorder(tint.opacity(0.3), lineWidth: 1))
            .shadow(color: tint.opacity(0.25), radius: 24, y: 8)
            .scaleEffect(appeared ? 1 : 0.6)
            .opacity(appeared ? 1 : 0)
            .symbolEffect(.bounce, value: appeared)
            .onAppear {
                withAnimation(Theme.celebration.delay(0.1)) { appeared = true }
            }
            .accessibilityHidden(true)
    }
}

private struct FeatureRow: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: symbol)
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

private struct ModeChoice: View {
    let symbol: String
    let tint: Color
    let title: LocalizedStringKey
    let badge: LocalizedStringKey?
    let detail: LocalizedStringKey
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: symbol)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(tint)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(tint.opacity(0.15)))
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(title).font(.headline)
                        if let badge {
                            Text(badge)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(tint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tint.opacity(0.15), in: .capsule)
                        }
                    }
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(isSelected ? AnyShapeStyle(tint) : AnyShapeStyle(.tertiary))
            }
            .padding(16)
            .background(.background.secondary, in: .tile)
            .overlay {
                RoundedRectangle.tile
                    .strokeBorder(isSelected ? tint : .clear, lineWidth: 2)
            }
            .contentShape(.tile)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct PermissionHint: View {
    let text: LocalizedStringKey

    var body: some View {
        Label(text, systemImage: "hand.tap.fill")
            .font(.footnote)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(.white.opacity(0.08), in: .capsule)
    }
}

struct PrimaryButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(.black.opacity(0.85))
                .frame(maxWidth: .infinity)
                .frame(height: 52)
        }
        .buttonStyle(.glassProminent)
        .buttonBorderShape(.capsule)
        .tint(Theme.brand)
    }
}

struct SecondaryButton: View {
    let title: LocalizedStringKey
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .font(.body.weight(.medium))
            .frame(height: 44)
    }
}
