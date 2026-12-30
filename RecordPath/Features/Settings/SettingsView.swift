import SwiftUI
import UniformTypeIdentifiers
import SwiftData
import AuthenticationServices
import CoreLocation

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.placeTagger) private var tagger
    @Environment(LocationEngine.self) private var engine
    @Environment(ActivityProvider.self) private var activity
    @Environment(AccountManager.self) private var account
    @Environment(Notifier.self) private var notifier
    @AppStorage(Notifier.Setting.arrivals.rawValue) private var notifyArrivals = true
    @AppStorage(Notifier.Setting.milestones.rawValue) private var notifyMilestones = true
    @AppStorage(Notifier.Setting.weekly.rawValue) private var notifyWeekly = true
    @AppStorage(RecordingWatch.settingKey) private var notifyInterruptions = false

    @State private var syncStatus: SyncStatus = .checking
    private var cloud = CloudSync.shared
    @State private var confirmingDeleteAll = false
    @State private var stats: (chunks: Int, stays: Int, trips: Int) = (0, 0, 0)
    @State private var retagged = false
    @State private var importing = false
    @AppStorage(VisitRule.key) private var visitMinutes = 0
    @State private var importingPhotos = false
    @State private var addingVisit = false
    @AppStorage("photoImport.lastRun") private var photoImportRun: Double = 0
    @AppStorage(DayPhotos.locatedOnlyKey) private var photosLocatedOnly = false
    @State private var importMessage: String?
    /// Workouts read so far and in all, while past workouts come in from Health.
    @State private var workoutProgress: (done: Int, total: Int)?
    /// Tracks gone over so far and in all, while they are being tidied.
    @State private var tidyProgress: (done: Int, total: Int)?
    @State private var messageTitle: LocalizedStringKey = "导入完成"
    private var zones = PrivacyZones.shared

    var body: some View {
        NavigationStack {
            CardForm(iconRows: true, isLazy: true) {
                // What most people come here for stays on this page; what is set once or
                // looked at rarely is a page further in.
                accountSection
                trackingSection
                permissionsSection
                notificationsSection
                languageSection
                NationalitySection()
                passportSection
                moreSection
                addSection
                aboutSection
                #if DEBUG
                developerSection
                #endif
            }
            .navigationTitle("设置")
            .solidSheetBarWhenScrolled()
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成", systemImage: "checkmark") { dismiss() }
                }
            }
            .task {
                syncStatus = await SyncStatus.current()
                refreshCounts()
            }
            .sheet(isPresented: $importingPhotos) { PhotoImportSheet() }
            .sheet(isPresented: $addingVisit) { AddVisitSheet() }
            .fileImporter(isPresented: $importing, allowedContentTypes: UTType.gpxFiles, allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                var tracks = 0, places = 0, duplicates = 0, drift = 0
                var failures: [String] = []
                for url in urls {
                    do {
                        let r = try GPXImporter.importFile(at: url, into: context)
                        tracks += r.tracks; places += r.places; duplicates += r.skippedDuplicates + r.skippedPlaces
                        drift += r.removedPoints
                    } catch {
                        failures.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                    }
                }
                tagger?.enqueue()
                refreshCounts()
                var message = String(localized: "导入了 \(tracks) 段轨迹、\(places) 个地点。", bundle: .appLanguage)
                if duplicates > 0 {
                    message = Self.joined(message, String(localized: "跳过了 \(duplicates) 条已经存在的记录。", bundle: .appLanguage))
                }
                if drift > 0 { message = Self.joined(message, String(localized: "去掉了 \(drift) 个偏移点。", bundle: .appLanguage)) }
                if !failures.isEmpty { message += "\n" + failures.joined(separator: "\n") }
                messageTitle = "导入完成"
                importMessage = message
            }
        }
        // On the stack, not on its first page: a page further in covers that one, and what the
        // covered page is asked to show never comes up.
        .alert(messageTitle, isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
            Button("好", role: .cancel) {}
        } message: {
            Text(importMessage ?? "")
        }
        .modifier(BackupAlerts())
        .confirmationDialog("删除所有数据？", isPresented: $confirmingDeleteAll, titleVisibility: .visible) {
            Button("删除所有数据", role: .destructive, action: deleteEverything)
        } message: {
            Text("所有轨迹、地点、旅程和照片都会从这台设备和你的 iCloud 中永久删除，且无法恢复。")
        }
    }

    // MARK: Sections

    private var accountSection: some View {
        CardSection {
            CardLinkRow {
                ProfileEditView()
            } label: {
                HStack(spacing: 14) {
                    Avatar(size: 60)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(account.displayName).font(.title3.weight(.semibold))
                        Text(account.profile.bio ?? account.profile.email
                             ?? String(localized: "设置头像、名字和个人信息", bundle: .appLanguage))
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(2)
                        if account.isSignedIn {
                            Label("已通过 Apple 登录", systemImage: "apple.logo")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var languageSection: some View {
        CardSection {
            CardPickerRow(selection: Binding(get: { LanguageSettings.shared.language },
                                             set: { newValue in withAnimation(Theme.quick) { LanguageSettings.shared.set(newValue) } })) {
                ForEach(AppLanguage.allCases) { language in
                    Text(verbatim: language.nativeName).tag(language)
                }
            } label: {
                Label("语言", systemImage: "globe")
            }
        }
    }

    /// The passport's cover and pages, chosen the first time it's opened.
    private var passportSection: some View {
        CardSection(header: "护照样式") {
            PassportThemePicker(selection: Binding(get: { PassportStyle.shared.theme },
                                                   set: { PassportStyle.shared.theme = $0; PassportStyle.shared.hasChosen = true }))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
    }

    private var trackingSection: some View {
        @Bindable var engine = engine
        return CardSection(header: "记录") {
            CardPickerRow(selection: $engine.isEnabled) {
                Text("全天自动").tag(true)
                Text("仅手动").tag(false)
            } label: {
                Label("记录方式", systemImage: "location.fill")
            }
            CardValueRow {
                Label("当前状态", systemImage: "waveform.path.ecg")
            } value: {
                Text(statusText)
            }
            if engine.isEnabled {
                CardPickerRow(selection: $engine.precision) {
                    Text("省电").tag(LocationEngine.Precision.battery)
                    Text("均衡").tag(LocationEngine.Precision.balanced)
                    Text("精细").tag(LocationEngine.Precision.precise)
                } label: {
                    Label("记录精度", systemImage: "scope")
                }
            }
            if engine.isPaused, let until = engine.pausedUntil {
                if engine.isPausedIndefinitely {
                    Button("继续记录", systemImage: "play.circle") { engine.resume() }
                } else {
                    Button("恢复记录（原定 \(Format.time(until))）", systemImage: "play.circle") { engine.resume() }
                }
            }
            if engine.activeTripID != nil {
                Label("手动记录进行中，使用高精度定位", systemImage: "record.circle").foregroundStyle(Theme.recording)
            }
        } footer: {
            Text(precisionFooter)
        }
    }

    /// How long a stop has to last to count, on the data page beside the tidying it governs.
    private var visitSection: some View {
        CardSection {
            CardPickerRow(selection: $visitMinutes) {
                ForEach(VisitRule.choices, id: \.self) { minutes in
                    if minutes == 0 { Text("自动").tag(minutes) } else { Text("\(minutes) 分钟").tag(minutes) }
                }
            } label: {
                Label("多久算一次到访", systemImage: "hourglass")
            }
        } footer: {
            if visitMinutes == 0 {
                Text("到访：自动时，自己记录的停留满 5 分钟、导入轨迹里的停留满 10 分钟算一次到访。")
            } else {
                Text("到访：停留满 \(visitMinutes) 分钟才算一次到访，从现在起的记录和导入都按这个时间。已经导入的轨迹，在下面点“整理轨迹”按新的时间重新整理；自己记录下来的到访不会被改动。")
            }
        }
    }

    @ViewBuilder
    private var notificationsSection: some View {
        CardSection(header: "通知") {
            switch notifier.authorization {
            case .authorized, .provisional, .ephemeral:
                Toggle(isOn: $notifyArrivals) { Label("第一次到达新地方", systemImage: "mappin.and.ellipse") }
                Toggle(isOn: $notifyMilestones) { Label("达成里程碑", systemImage: "flag.checkered") }
                Toggle(isOn: $notifyWeekly) { Label("每周一回顾上周", systemImage: "calendar") }
                Toggle(isOn: $notifyInterruptions) { Label("记录中断或暂停太久", systemImage: "exclamationmark.triangle") }
                    .onChange(of: notifyInterruptions) { engine.refreshWatch() }
            case .denied:
                Button("在“设置”中打开通知", systemImage: "bell.slash") { openSettings() }
            default:
                Button("打开通知", systemImage: "bell.badge") { Task { await notifier.requestAuthorization() } }
            }
        } footer: {
            Text("通知在手机上生成，不经过任何服务器。“记录中断或暂停太久”需要定位权限为“始终”。")
        }
    }

    private var photosSection: some View {
        CardSection {
            Toggle(isOn: $photosLocatedOnly) { Label("只显示带位置信息的照片", systemImage: "mappin.circle.fill") }
        } footer: {
            Text("打开后，没有位置信息的图片（比如下载或保存的图片）不会出现在时间线、地点和旅程里。如果相机关闭了定位，拍的照片也没有位置，同样不会显示。")
        }
    }

    private var permissionsSection: some View {
        CardSection(header: "权限与同步") {
            permissionRow(title: "位置", symbol: "location.circle.fill", tint: .blue,
                          value: locationText,
                          needsAction: !engine.hasAnyPermission || (engine.isEnabled && !engine.hasAlwaysPermission) || !engine.isPreciseLocation) {
                switch engine.authorization {
                case .notDetermined: engine.requestWhenInUse()
                case .authorizedWhenInUse: engine.requestAlways()
                default: openSettings()
                }
            }
            permissionRow(title: "健康（步数）", symbol: "heart.circle.fill", tint: .pink,
                          value: activity.isAuthorizationRequested ? String(localized: "已请求", bundle: .appLanguage) : String(localized: "未开启", bundle: .appLanguage),
                          needsAction: !activity.isAuthorizationRequested) {
                if activity.isAuthorizationRequested {
                    // Health permissions can only be changed in the Health app afterwards.
                    if let url = URL(string: "x-apple-health://") { UIApplication.shared.open(url) }
                } else {
                    Task { await activity.requestAuthorization() }
                }
            }
            permissionRow(title: "照片（时间线）", symbol: "photo.circle.fill", tint: .orange,
                          value: photosText, needsAction: false) {
                if DayPhotos.status == .notDetermined {
                    Task { _ = await DayPhotos.requestAccess() }
                } else {
                    openSettings()
                }
            }
            CardValueRow {
                Label("iCloud 同步", systemImage: "icloud.fill")
            } value: {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(syncStatus == .available ? String(localized: "自动同步", bundle: .appLanguage) : syncStatus.title)
                        .foregroundStyle(syncStatus == .available ? Theme.brand : .secondary)
                    if syncStatus == .available, let last = cloud.lastSync {
                        Text("上次 \(last.formatted(.relative(presentation: .named).locale(appLocale)))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            if syncStatus == .available {
                Button {
                    cloud.syncNow { try context.save() }
                } label: {
                    HStack {
                        Label("立即同步", systemImage: "arrow.triangle.2.circlepath.icloud")
                        Spacer()
                        if cloud.isSyncing { ProgressView() }
                    }
                }
                .disabled(cloud.isSyncing)
            }
        }
    }

    private var photosText: String {
        switch DayPhotos.status {
        case .authorized: String(localized: "全部照片", bundle: .appLanguage)
        case .limited: String(localized: "部分照片", bundle: .appLanguage)
        case .denied, .restricted: String(localized: "未允许", bundle: .appLanguage)
        default: String(localized: "未开启", bundle: .appLanguage)
        }
    }

    /// The ways footprints come in from elsewhere: a place by hand, the photo library, Health, a file.
    private var addSection: some View {
        CardSection(header: "添加足迹") {
            Button("添加去过的地方", systemImage: "mappin.and.ellipse") { addingVisit = true }
            Button(photoImportRun > 0 ? LocalizedStringKey("重新从相册导入") : "从相册导入足迹", systemImage: "photo.stack") { importingPhotos = true }
            if WorkoutImporter.isAvailable {
                Button { importWorkouts() } label: {
                    CardValueRow {
                        Label("从“健康”导入运动路线", systemImage: "figure.outdoor.cycle")
                    } value: {
                        progressValue(workoutProgress)
                    }
                }
                .disabled(workoutProgress != nil)
            }
            Button("导入 GPX 或 CSV 文件", systemImage: "square.and.arrow.down") { importing = true }
        } footer: {
            VStack(alignment: .leading, spacing: 6) {
                if photoImportRun > 0 {
                    Text("上次从相册导入：\(Date(timeIntervalSince1970: photoImportRun).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: appLocale)))。重新导入只会补上新的地方，不会重复。")
                }
                if PhotoFootprints.authorization == .limited {
                    Text("漫迹目前只能访问部分照片，导入可能不完整。可在系统设置里改为“完全访问”后重新导入。")
                        .foregroundStyle(Theme.attention)
                }
                Text("支持 AllTrails、Strava、Google Earth 等应用导出的 GPX，以及灵敢足迹等应用导出的 CSV。")
            }
        }
    }

    @ViewBuilder
    private func progressValue(_ progress: (done: Int, total: Int)?) -> some View {
        if let progress {
            if progress.total > 0 {
                Text(verbatim: "\(progress.done)/\(progress.total)").monospacedDigit()
            } else {
                ProgressView()
            }
        }
    }

    /// Set once or looked at rarely: each a page further in.
    private var moreSection: some View {
        CardSection {
            CardLinkRow {
                ParallelView()
            } label: {
                Label("平行足迹", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
            }
            CardLinkRow {
                CardForm(iconRows: true) {
                    privacySection
                    photosSection
                }
                .navigationTitle("隐私")
                .solidSheetBarWhenScrolled()
                .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("隐私", systemImage: "eye.slash")
            }
            CardLinkRow {
                CardForm(iconRows: true) { dataSection }
                    .onChange(of: BackupCenter.shared.work == nil) { refreshCounts() }
                    .navigationTitle("数据管理")
                    .solidSheetBarWhenScrolled()
                    .navigationBarTitleDisplayMode(.inline)
            } label: {
                Label("数据管理", systemImage: "externaldrive")
            }
        }
    }

    @ViewBuilder
    private var dataSection: some View {
        BackupSection()
        CardSection {
            ShareLink(item: AllTracksExport(container: context.container), preview: SharePreview(AppInfo.exportFileName)) {
                Label("导出全部轨迹（GPX）", systemImage: "square.and.arrow.up")
            }
            .disabled(stats.chunks == 0)
        }
        visitSection
        CardSection {
            Button { tidyTracks() } label: {
                CardValueRow {
                    Label("整理轨迹", systemImage: "wand.and.sparkles")
                } value: {
                    progressValue(tidyProgress)
                }
            }
            .disabled(tidyProgress != nil || stats.chunks == 0)
            Button(retagged ? "已开始重新识别" : "重新识别未命名的地点", systemImage: "arrow.clockwise") {
                tagger?.retryFailed()
                withAnimation { retagged = true }
            }
            .disabled(retagged)
            Button("重新显示引导", systemImage: "arrow.uturn.backward") {
                UserDefaults.standard.set(false, forKey: "onboarding.completed")
                dismiss()
            }
        } footer: {
            Text("整理轨迹：去掉已有轨迹里定位漂移留下的偏移点，并把导入轨迹里停留过的地方变成到访记录。")
        }
        CardSection(inset: 16) {
            CardValueRow("轨迹片段", value: "\(stats.chunks)")
            CardValueRow("到访记录", value: "\(stats.stays)")
            CardValueRow("旅程与记录", value: "\(stats.trips)")
        }
        CardSection {
            Button(role: .destructive) { confirmingDeleteAll = true } label: {
                Label { Text("删除所有数据") } icon: { Image(systemName: "trash").foregroundStyle(Theme.destructive) }
            }
        }
    }

    /// Past workouts' routes from Health as tracks; what is already recorded is left alone.
    private func importWorkouts() {
        workoutProgress = (0, 0)
        Task {
            let result = await WorkoutImporter.importAll(into: context) { done, total in workoutProgress = (done, total) }
            workoutProgress = nil
            tagger?.enqueue()
            refreshCounts()
            messageTitle = "导入完成"
            importMessage = Self.workoutMessage(result)
        }
    }

    /// Drift out of the tracks already kept, and the places in ones imported earlier.
    private func tidyTracks() {
        tidyProgress = (0, 0)
        Task {
            let result = await TrackTidy.run(in: context) { done, total in tidyProgress = (done, total) }
            tidyProgress = nil
            tagger?.enqueue()
            refreshCounts()
            messageTitle = "整理完成"
            importMessage = Self.tidyMessage(result)
        }
    }

    static func tidyMessage(_ result: TrackTidy.Result) -> String {
        guard !result.isEmpty else { return String(localized: "轨迹很干净，没有需要整理的。", bundle: .appLanguage) }
        var lines: [String] = []
        if result.removedPoints > 0 { lines.append(String(localized: "去掉了 \(result.removedPoints) 个偏移点。", bundle: .appLanguage)) }
        if result.cuts > 0 { lines.append(String(localized: "断开了 \(result.cuts) 处不该连上的直线。", bundle: .appLanguage)) }
        if result.removedPlaces > 0 { lines.append(String(localized: "去掉了 \(result.removedPlaces) 条停留太短的导入到访记录。", bundle: .appLanguage)) }
        if result.places > 0 { lines.append(String(localized: "从导入的轨迹里找到 \(result.places) 个停留过的地方，正在识别它们的城市。", bundle: .appLanguage)) }
        return lines.joined(separator: "\n")
    }

    /// Two sentences as one line: Chinese ones sit together, others want a space between.
    static func joined(_ first: String, _ second: String) -> String {
        first + (first.last.map { "。！？".contains($0) } == true ? "" : " ") + second
    }

    static func workoutMessage(_ result: WorkoutImporter.Result) -> String {
        guard result.total > 0 else {
            return String(localized: "没有读到体能训练。如果“健康”里有记录，请在 设置 › 健康 › 数据访问与设备 › 漫迹 里打开“体能训练”和“体能训练路线”。", bundle: .appLanguage)
        }
        var lines = [result.imported > 0
            ? String(localized: "导入了 \(result.imported) 次运动的路线，共 \(Format.distance(result.distance))。", bundle: .appLanguage)
            : String(localized: "没有新的路线可以导入。", bundle: .appLanguage)]
        if result.filed > 0 {
            lines.append(String(localized: "\(result.filed) 次已有轨迹的运动收进了“运动”。", bundle: .appLanguage))
        }
        if result.alreadyRecorded > 0 {
            lines.append(String(localized: "\(result.alreadyRecorded) 次已经有记录，跳过了。", bundle: .appLanguage))
        }
        if result.withoutRoute > 0 {
            lines.append(String(localized: "\(result.withoutRoute) 次没有路线（室内训练，或记录它的应用没有把路线存进“健康”）。", bundle: .appLanguage))
        }
        return lines.joined(separator: "\n")
    }

    private var privacySection: some View {
        CardSection(header: "隐私区域") {
            if zones.zones.isEmpty {
                Text("还没有隐私区域").foregroundStyle(.secondary)
            }
            ForEach(zones.zones) { zone in
                HStack(spacing: 12) {
                    Label(zone.name, systemImage: "eye.slash")
                    Spacer(minLength: 8)
                    Button { withAnimation(Theme.quick) { zones.remove(zone) } } label: {
                        Image(systemName: "minus.circle.fill").font(.title3).foregroundStyle(Theme.destructive)
                            .frame(width: 44, height: 30, alignment: .trailing)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("移除"))
                }
            }
        } footer: {
            Text("在地点详情里打开“分享和导出时隐藏这里”即可添加，点右边的按钮可以移除。隐私区域内的轨迹不会出现在分享图片和 GPX 文件里。")
        }
    }

    private var aboutSection: some View {
        CardSection(header: "关于") {
            ShareLink(item: Diagnostics.fileURL, preview: SharePreview("Waytrace-diagnostics.log")) {
                Label("导出诊断日志", systemImage: "doc.text.magnifyingglass")
            }
            CardLinkRow {
                PrivacyPolicyView()
            } label: {
                Label("隐私政策", systemImage: "hand.raised.fill")
            }
            Link(destination: AppInfo.supportURL) {
                Label("联系我们", systemImage: "envelope.fill")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
            }
            CardValueRow {
                Label("版本", systemImage: "info.circle")
            } value: {
                Text(verbatim: Bundle.main.versionString)
            }
        } footer: {
            // Chinese law asks for the filing number somewhere plain to see, linked to the registry.
            Link(destination: AppInfo.filingRegistry) {
                Text(verbatim: AppInfo.filingNumber)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .padding(.top, 8)
        }
    }

    #if DEBUG
    private var developerSection: some View {
        CardSection(header: "开发者") {
            Button("生成演示数据", systemImage: "wand.and.stars") {
                DemoData.generate(in: context)
                engine.reloadAfterDataChange(discardPending: true)
                refreshCounts()
            }
            Button("生成 6000 个照片地点", systemImage: "photo.stack") {
                DemoData.photoStress(in: context)
                refreshCounts()
            }
            Button(String("写入示例体能训练"), systemImage: "figure.outdoor.cycle") {
                Task { await WorkoutImporter.seedSamples() }
            }
            Button("预览庆祝动画", systemImage: "sparkles") {
                Celebrations.shared.addSamples()
                dismiss()
            }
        }
    }
    #endif

    // MARK: Helpers

    private func permissionRow(title: LocalizedStringKey, symbol: String, tint: Color, value: String,
                               needsAction: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Label { Text(title).foregroundStyle(.primary) } icon: { Image(systemName: symbol).foregroundStyle(tint) }
                Spacer(minLength: 8)
                Text(value).foregroundStyle(needsAction ? Theme.attention : .secondary)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
        .buttonStyle(CardRowButtonStyle(tinted: false))
    }

    private var precisionFooter: String {
        guard engine.isEnabled else {
            return String(localized: "仅手动：只在你从“今天”页开始记录时使用位置，结束后完全不定位。不需要“始终允许”位置权限。", bundle: .appLanguage)
        }
        let mode: String
        switch engine.precision {
        case .battery: mode = String(localized: "省电：只记录到过的地点和大致路线，几乎不耗电。", bundle: .appLanguage)
        case .balanced: mode = String(localized: "均衡：移动时记录完整路线，静止时自动暂停定位。适合大多数人。", bundle: .appLanguage)
        case .precise: mode = String(localized: "精细：路线最贴合街道，耗电更多，适合徒步和骑行爱好者。", bundle: .appLanguage)
        }
        let manual = String(localized: "也可以随时在“旅程”页点右上角的加号，手动记录一段。", bundle: .appLanguage)
        // Chinese sentences sit side by side; languages with spaces need one between them.
        let separator = mode.last.map { "。！？".contains($0) } == true ? "" : " "
        return mode + separator + manual
    }

    private var locationText: String {
        switch engine.authorization {
        case .authorizedAlways: engine.isPreciseLocation ? String(localized: "始终允许", bundle: .appLanguage) : String(localized: "精确位置已关闭", bundle: .appLanguage)
        case .authorizedWhenInUse: String(localized: "使用期间", bundle: .appLanguage)
        case .denied: String(localized: "已拒绝", bundle: .appLanguage)
        case .restricted: String(localized: "受限制", bundle: .appLanguage)
        default: String(localized: "未设置", bundle: .appLanguage)
        }
    }

    private var statusText: String {
        if engine.isPaused, engine.activeTripID == nil { return String(localized: "已暂停", bundle: .appLanguage) }
        guard engine.isRecording else { return String(localized: "未在记录", bundle: .appLanguage) }
        switch engine.activity {
        case .moving: return String(localized: "移动中", bundle: .appLanguage)
        case .stationary: return String(localized: "静止", bundle: .appLanguage)
        case .starting: return String(localized: "启动中", bundle: .appLanguage)
        case .unavailable: return String(localized: "无法定位", bundle: .appLanguage)
        case .off: return String(localized: "等待权限", bundle: .appLanguage)
        }
    }

    private func refreshCounts() {
        stats = ((try? context.fetchCount(FetchDescriptor<TrackChunk>())) ?? 0,
                 (try? context.fetchCount(FetchDescriptor<Stay>())) ?? 0,
                 (try? context.fetchCount(FetchDescriptor<Trip>())) ?? 0)
    }

    private func deleteEverything() {
        if engine.activeTripID != nil,
           let trip = (try? context.fetch(FetchDescriptor<Trip>()))?.first(where: \.isActive) {
            engine.endTrip(trip)
        }
        // Nothing on screen should reach for a place that's about to go.
        PlaceSummaries.shared.forget(Set(PlaceSummaries.shared.stays.map(\.persistentModelID)))
        try? context.delete(model: TrackChunk.self)
        try? context.delete(model: Stay.self)
        try? context.delete(model: TripPhoto.self)
        try? context.delete(model: Trip.self)
        try? context.save()
        PlaceSummaries.shared.refresh()
        engine.reloadAfterDataChange(discardPending: true)
        // What was worked out from the old data goes with it.
        Celebrations.shared.removeAll()
        BlindBoxStore.shared.removeAll()
        WishPlaces.shared.removeAll()
        Homes.shared.removeAll()
        notifier.forgetHistory()
        photoImportRun = 0
        DeletedPhotoVisits.clear()
        RestoredRecords.forget()
        TripCards.forgetAll()
        WorkoutCards.forgetAll()
        Travelled.shared.forget()
        RoadsHere.forgetAll()
        WeeksView.forget()
        PictureStore.removeAll()
        for key in ["echo.current", "echo.shownAt", "echo.seen"] { UserDefaults.standard.removeObject(forKey: key) }
        #if DEBUG
        UserDefaults.standard.removeObject(forKey: "debug.demoSteps")
        #endif
        account.reset()
        refreshCounts()
    }

    private func openSettings() {
        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
    }
}

/// The app's public name and contact details.
enum AppInfo {
    /// "漫迹" in Chinese, "Waytrace" in English.
    static var name: String { String(localized: "漫迹", bundle: .appLanguage) }
    static var exportFileName: String { "Waytrace.gpx" }
    static let supportEmail = "honywendev@gmail.com"
    /// The app's ICP filing in mainland China.
    static let filingNumber = "陇ICP备2026010974号-1A"
    static let filingRegistry = URL(string: "https://beian.miit.gov.cn/")!
    static var supportURL: URL {
        URL(string: "mailto:\(supportEmail)?subject=Waytrace%20\(Bundle.main.versionString.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")")!
    }
}

extension Bundle {
    var versionString: String {
        let version = infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = infoDictionary?["CFBundleVersion"] as? String ?? "1"
        return "\(version) (\(build))"
    }
}
