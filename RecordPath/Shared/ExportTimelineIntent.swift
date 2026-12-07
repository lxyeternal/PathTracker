import AppIntents
import Foundation
import UniformTypeIdentifiers

/// Shortcuts can save the returned file to a folder chosen by the user.
struct ExportTimelineIntent: AppIntent {
    static let title: LocalizedStringResource = "导出日时间线"
    static let description = IntentDescription("将指定日期的停留与移动时间导出为 JSON，不包含精确坐标。")
    static var supportedModes: IntentModes { .background }

    @Parameter(title: "日期", description: "不指定时导出今天。")
    var date: Date?

    @Parameter(title: "包括自定义地点名称", default: false)
    var includePlaceLabels: Bool

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let now = Date()
        let snapshot = try TimelineExport.snapshot(
            day: date ?? now, timeZone: .current, generatedAt: now,
            includePlaceLabels: includePlaceLabels,
            zones: PrivacyZones.shared.zones, context: AppServices.shared.container.mainContext
        )
        return .result(value: IntentFile(data: try snapshot.json(), filename: snapshot.fileName, type: .json))
    }
}
