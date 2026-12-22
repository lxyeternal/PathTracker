import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Makes backups and restores them, one at a time. Shared, because a backup can also be opened
/// from outside: from Files, or sent over with AirDrop.
@MainActor
@Observable
final class BackupCenter {
    static let shared = BackupCenter()
    static let lastKey = "backup.last"

    enum Work: Equatable {
        case backingUp(Double), opening, restoring(Double)

        var progress: Double? {
            switch self {
            case .backingUp(let done), .restoring(let done): done
            case .opening: nil
            }
        }
    }

    /// A backup that has been checked, waiting for a yes.
    struct Offer {
        let file: BackupFile.Reader
        let url: URL
    }

    struct Notice {
        let title: LocalizedStringKey
        let message: String
    }

    private(set) var work: Work?
    var offer: Offer?
    var notice: Notice?

    private static var folder: URL { URL.temporaryDirectory.appending(path: "Backup", directoryHint: .isDirectory) }

    // MARK: Making one

    func backUp() {
        guard work == nil else { return }
        begin(.backingUp(0))
        Task {
            do {
                let url = try await make()
                finish()
                share(url)
            } catch {
                Diagnostics.record("backup failed: \(error)")
                finish()
                notice = Notice(title: "备份没有完成", message: error.localizedDescription)
            }
        }
    }

    private func make() async throws -> URL {
        let services = AppServices.shared, container = services.container
        // Read in the background from what is saved, so save first.
        services.engine.persistNow()
        let extras = try BackupFile.encoder.encode(BackupExtras.current(account: services.account))
        let app = Bundle.main.versionString, folder = Self.folder
        let name = "Waytrace-\(Date().formatted(Date.ISO8601FormatStyle(timeZone: .current).year().month().day())).\(BackupFile.fileExtension)"
        return try await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: folder)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: name)
            let header = try Backup.write(container, extras: extras, memories: MustSeeMemories.allPhotos(), to: url, app: app) { done in
                Task { @MainActor in BackupCenter.shared.move(to: .backingUp(done)) }
            }
            // Read back from end to end: a backup that can't be opened is worse than none.
            _ = try BackupFile.Reader(url: url)
            Diagnostics.record("backup stays=\(header.stays) tracks=\(header.tracks) trips=\(header.trips) photos=\(header.photos)")
            return url
        }.value
    }

    private func share(_ url: URL) {
        guard let top = InviteSharing.presenter() else { return }
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.excludedActivityTypes = [.copyToPasteboard]
        controller.completionWithItemsHandler = { activity, completed, _, _ in
            // Only once it has gone somewhere is there a backup; Waytrace offers itself as well.
            if completed, activity?.rawValue.contains(Bundle.main.bundleIdentifier ?? "-") != true { UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: BackupCenter.lastKey) }
        }
        controller.popoverPresentationController?.sourceView = top.view
        controller.popoverPresentationController?.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
        top.present(controller, animated: true)
    }

    // MARK: Restoring one

    /// Copies the file over, checks it, and asks.
    func open(_ url: URL) {
        guard work == nil else { return }
        begin(.opening)
        Task {
            do {
                let folder = Self.folder
                let opened = try await Task.detached(priority: .userInitiated) { () -> Offer in
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    try? FileManager.default.removeItem(at: folder)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let copy = folder.appending(path: "restore.\(BackupFile.fileExtension)")
                    // Through a coordinator, so a file still in iCloud Drive is fetched first.
                    var coordination: NSError?, failure: Error?
                    NSFileCoordinator().coordinate(readingItemAt: url, options: .withoutChanges, error: &coordination) { ready in
                        do { try FileManager.default.copyItem(at: ready, to: copy) } catch { failure = error }
                    }
                    if let error = coordination ?? failure { throw error }
                    // A file opened from another app is left in the inbox, which is ours to clear.
                    if url.deletingLastPathComponent().lastPathComponent == "Inbox" { try? FileManager.default.removeItem(at: url) }
                    return Offer(file: try BackupFile.Reader(url: copy), url: copy)
                }.value
                finish()
                offer = opened
            } catch {
                Diagnostics.record("backup open failed: \(error)")
                finish()
                notice = Notice(title: "无法打开备份", message: error.localizedDescription)
            }
        }
    }

    func decline() {
        if let offer { try? FileManager.default.removeItem(at: offer.url) }
        offer = nil
    }

    func restore() {
        guard let offer, work == nil else { return }
        self.offer = nil
        begin(.restoring(0))
        Task {
            let services = AppServices.shared, container = services.container, file = offer.file
            services.engine.persistNow()
            do {
                let result = try await Task.detached(priority: .userInitiated) { () -> Backup.Result in
                    var added: [PersistentIdentifier] = []
                    // Also when it stops halfway: what is in by then is in.
                    defer { RestoredRecords.remember(added) }
                    return try Backup.restore(file, into: container, added: { added += $0 }) { done in
                        Task { @MainActor in BackupCenter.shared.move(to: .restoring(done)) }
                    }
                }.value
                await Task.detached(priority: .userInitiated) {
                    for piece in file.pieces(.memory) {
                        guard let fields = try? file.fields(Backup.MemoryFields.self, of: piece), let image = file.blob(of: piece) else { continue }
                        _ = MustSeeMemories.restore(fields, image: image)
                    }
                }.value
                MustSeeMemories.shared.photosChanged()
                if let piece = file.pieces(.extras).first, let extras = try? file.fields(BackupExtras.self, of: piece) {
                    await extras.restore(account: services.account, tripIDs: result.tripIDs, context: container.mainContext)
                }
                Diagnostics.record("restore stays=\(result.stays) tracks=\(result.tracks) trips=\(result.trips) photos=\(result.photos)")
                notice = Notice(title: "恢复完成", message: Self.message(result))
            } catch {
                Diagnostics.record("restore failed: \(error)")
                notice = Notice(title: "恢复没有完成", message: error.localizedDescription + "\n" + String(localized: "可以再恢复一次，已经补回的不会重复。", bundle: .appLanguage))
            }
            try? FileManager.default.removeItem(at: offer.url)
            services.engine.reloadAfterDataChange(discardPending: false)
            services.tagger.enqueue()
            PlaceSummaries.shared.refresh()
            finish()
        }
    }

    static func message(_ result: Backup.Result) -> String {
        guard !result.isEmpty else { return String(localized: "备份里的记录这台设备上都有，没有需要补回的。", bundle: .appLanguage) }
        return String(localized: "补回了 \(result.stays) 次到访、\(result.tracks) 段轨迹、\(result.trips) 段旅程和 \(result.photos) 张照片。", bundle: .appLanguage)
    }

    static func summary(_ header: BackupFile.Header) -> String {
        let made = header.created.formatted(Date.FormatStyle(date: .long, time: .shortened, locale: appLocale))
        return String(localized: "备份于 \(made)，有 \(header.stays) 次到访、\(header.tracks) 段轨迹、\(header.trips) 段旅程和 \(header.photos) 张照片。", bundle: .appLanguage)
            + "\n\n" + String(localized: "只补上缺少的记录，现有的不会改动。", bundle: .appLanguage)
    }

    // MARK: Under way

    private func begin(_ work: Work) {
        self.work = work
        // A long one is cut off when the screen locks.
        UIApplication.shared.isIdleTimerDisabled = true
    }

    /// In whole hundredths, so the page isn't drawn again for every few records.
    private func move(to next: Work) {
        guard let now = work?.progress, let done = next.progress, done >= now + 0.01 || (done == 1 && now < 1) else { return }
        work = next
    }

    private func finish() {
        work = nil
        UIApplication.shared.isIdleTimerDisabled = false
    }
}

/// The two buttons on the data page.
struct BackupSection: View {
    private var center = BackupCenter.shared
    @AppStorage(BackupCenter.lastKey) private var last: Double = 0
    @State private var picking = false

    var body: some View {
        CardSection {
            Button { center.backUp() } label: {
                CardValueRow {
                    Label("备份全部数据", systemImage: "archivebox")
                } value: {
                    if case .backingUp(let done) = center.work {
                        percent(done)
                    } else if last > 0 {
                        Text(verbatim: Date(timeIntervalSince1970: last).formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: appLocale)))
                    }
                }
            }
            Button { picking = true } label: {
                CardValueRow {
                    Label("从备份恢复", systemImage: "arrow.counterclockwise")
                } value: {
                    switch center.work {
                    case .opening: ProgressView()
                    case .restoring(let done): percent(done)
                    default: EmptyView()
                    }
                }
            }
        } footer: {
            Text("轨迹、到访、旅程、照片、签证和护照都在一个文件里。里面有你的行踪和证件号码，请存放在只有你能看到的地方。")
        }
        .disabled(center.work != nil)
        .fileImporter(isPresented: $picking, allowedContentTypes: UTType.backupFiles) { result in
            if case .success(let url) = result { center.open(url) }
        }
    }

    private func percent(_ done: Double) -> some View {
        Text(verbatim: done.formatted(.percent.precision(.fractionLength(0)))).monospacedDigit()
    }
}

/// Over the pages while a backup opened from outside is checked and restored.
struct RestoringCapsule: View {
    private var center = BackupCenter.shared

    var body: some View {
        Group {
            switch center.work {
            case .opening: capsule(Text("正在打开备份…"))
            case .restoring(let done): capsule(Text("正在恢复… \(done.formatted(.percent.precision(.fractionLength(0))))"))
            default: EmptyView()
            }
        }
        .animation(Theme.quick, value: center.work == nil)
    }

    private func capsule(_ text: Text) -> some View {
        Label { text.monospacedDigit() } icon: { ProgressView() }
            .font(.subheadline.weight(.medium))
            .padding(.horizontal, 16).padding(.vertical, 10)
            .glassEffect(.regular, in: .capsule)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
    }
}

/// What a backup asks and tells, on whichever page is in front.
struct BackupAlerts: ViewModifier {
    var isInFront = true
    @State private var center = BackupCenter.shared

    func body(content: Content) -> some View {
        content
            .alert("从备份恢复？", isPresented: Binding(get: { isInFront && center.offer != nil }, set: { _ in })) {
                Button("开始恢复") { center.restore() }
                Button("取消", role: .cancel) { center.decline() }
            } message: {
                if let offer = center.offer { Text(BackupCenter.summary(offer.file.header)) }
            }
            .background {
                // An alert of its own needs a view of its own.
                Color.clear
                    .alert(center.notice?.title ?? "", isPresented: Binding(get: { isInFront && center.notice != nil },
                                                                           set: { if !$0 { center.notice = nil } })) {
                        Button("好", role: .cancel) {}
                    } message: {
                        Text(center.notice?.message ?? "")
                    }
            }
    }
}
