// 用途：无缝切歌的纯判定（不碰 AVPlayer，可命令行单测）。
// 播放器操作在 MediaPlayer；这里只回答「这首结束时该怎么走」和「提前到哪结束」。
import Foundation

enum PlaybackHandoff {
    /// 当前 AVPlayerItem 播到结尾时该做什么。
    enum EndAction: Equatable {
        /// 试听区间到头：只收掉试听，绝不切歌。
        case endPreview
        /// AVQueuePlayer 已经自动切到提前入队的下一首：只接续状态，不重建 item。
        case adoptPreloaded
        /// 下一首已经在队列里但没自动顶上：用 advanceToNextItem 兜底后再接续。
        case advanceThenAdopt
        /// 下一首没准备好：退回重建队列的手动切歌。
        case manualNext
        /// 最后一首：停在结尾。
        case stopAtEnd
    }

    static func actionForItemEnd(
        previewing: Bool,
        hasNext: Bool,
        preparedIsCurrent: Bool,
        preparedIsQueued: Bool
    ) -> EndAction {
        if previewing { return .endPreview }
        guard hasNext else { return .stopAtEnd }
        if preparedIsCurrent { return .adoptPreloaded }
        if preparedIsQueued { return .advanceThenAdopt }
        return .manualNext
    }

    /// 「跳过结尾」时该给 `AVPlayerItem.forwardPlaybackEndTime` 设到第几秒；nil = 不设（放到自然结尾）。
    static func forwardEndSeconds(duration: Double, endTrim: Double) -> Double? {
        guard duration.isFinite, duration > 0,
              endTrim.isFinite, endTrim > 0, endTrim < duration - 1 else { return nil }
        return duration - endTrim
    }
}
