// 用途：把当前播放状态同步到灵动岛 / 锁屏的 Live Activity。
import ActivityKit
import UIKit

@MainActor
final class PlaybackLiveActivityController {
    static let shared = PlaybackLiveActivityController()

    private var activity: Activity<PlaybackActivityAttributes>?
    private var lastSignature: String?

    private init() {}

    func sync(title: String, artist: String, isPlaying: Bool, artwork: UIImage?) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            MusicDebug.log("灵动岛：系统未启用实时活动")
            return
        }

        let artworkData = artwork.flatMap(Self.compressedArtwork)
        let state = PlaybackActivityAttributes.ContentState(
            title: title,
            artist: artist,
            isPlaying: isPlaying,
            artworkData: artworkData
        )
        // 只在「歌、播放态、封面」真的变了时更新；进度条不在这里刷，省 ActivityKit 预算。
        let signature = "\(title)|\(artist)|\(isPlaying)|\(artworkData?.count ?? 0)|\(artworkData?.hashValue ?? 0)"
        // 没有活动时即使签名没变也要重试：重装 / 锁屏期间 request 失败后不能永久卡住。
        if signature == lastSignature, activity != nil { return }

        // App 重启或重装后接管已有活动，避免再 request 一条新的。
        if activity == nil {
            activity = Activity<PlaybackActivityAttributes>.activities.first
        }

        if let activity {
            lastSignature = signature
            Task { await activity.update(using: state) }
            return
        }
        do {
            activity = try Activity.request(
                attributes: PlaybackActivityAttributes(),
                contentState: state,
                pushType: nil
            )
            lastSignature = signature
            MusicDebug.log("灵动岛：已创建 \(activity?.id ?? "nil")")
        } catch {
            lastSignature = nil
            MusicDebug.log("灵动岛：启动失败 \(error.localizedDescription)")
        }
    }

    func end() {
        lastSignature = nil
        let activities = Activity<PlaybackActivityAttributes>.activities
        self.activity = nil
        guard !activities.isEmpty else { return }
        MusicDebug.log("灵动岛：结束 \(activities.count) 条活动")
        Task {
            for activity in activities {
                await activity.end(dismissalPolicy: .immediate)
            }
        }
    }

    /// 封面只留 72pt 的 JPEG，并压到 1.5KB 以内：ContentState 里的 Data 会按 Base64
    /// 膨胀约 4/3，超过 4KB 时 `update()` 不报错但不会生效（表现就是切歌后卡片还是旧歌）。
    private static func compressedArtwork(_ image: UIImage) -> Data? {
        let side: CGFloat = 72
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        let square = renderer.image { _ in
            let scale = max(side / image.size.width, side / image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(
                x: (side - size.width) / 2,
                y: (side - size.height) / 2,
                width: size.width,
                height: size.height
            ))
        }
        for quality in [0.55, 0.4, 0.3, 0.2] as [CGFloat] {
            if let data = square.jpegData(compressionQuality: quality), data.count <= 1_500 {
                return data
            }
        }
        return square.jpegData(compressionQuality: 0.15)
    }
}
