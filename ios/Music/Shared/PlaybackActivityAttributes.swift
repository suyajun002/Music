// 用途：App 与 Live Activity 扩展共享的播放状态模型。
import ActivityKit
import Foundation

struct PlaybackActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var title: String
        var artist: String
        var isPlaying: Bool
        /// 已经压到 KB 级的封面 JPEG；ActivityKit 的 ContentState 预算很小，不能塞原图。
        var artworkData: Data?
    }
}
