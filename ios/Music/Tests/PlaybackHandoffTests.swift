// 用途：无缝切歌纯判定的单测，不依赖播放器、文件或网络。
// 运行：cd ios/Music && swiftc -parse-as-library Music/Services/PlaybackHandoff.swift Tests/PlaybackHandoffTests.swift -o /tmp/playback_handoff_tests && /tmp/playback_handoff_tests
import Foundation

@main
struct PlaybackHandoffTests {
    static func main() {
        var failures = 0

        func expect(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("FAIL: \(message)")
            }
        }

        // 试听永远优先：即使下一首已就绪，也不能被切走。
        expect(
            PlaybackHandoff.actionForItemEnd(
                previewing: true, hasNext: true,
                preparedIsCurrent: true, preparedIsQueued: true
            ) == .endPreview,
            "试听到点只能收掉试听"
        )

        // 最后一首停在结尾。
        expect(
            PlaybackHandoff.actionForItemEnd(
                previewing: false, hasNext: false,
                preparedIsCurrent: false, preparedIsQueued: false
            ) == .stopAtEnd,
            "最后一首应该停在结尾"
        )

        // 队列已自动切到预载的下一首：只接续状态，不重建 item。
        expect(
            PlaybackHandoff.actionForItemEnd(
                previewing: false, hasNext: true,
                preparedIsCurrent: true, preparedIsQueued: true
            ) == .adoptPreloaded,
            "AVQueuePlayer 自动切歌后应该走 adoptPreloaded"
        )

        // 下一首已在队列里但没自动顶上：用 advanceToNextItem 兜底。
        expect(
            PlaybackHandoff.actionForItemEnd(
                previewing: false, hasNext: true,
                preparedIsCurrent: false, preparedIsQueued: true
            ) == .advanceThenAdopt,
            "已入队但未自动切换应该走 advanceThenAdopt"
        )

        // 下一首没准备好：退回手动重建队列的旧路径。
        expect(
            PlaybackHandoff.actionForItemEnd(
                previewing: false, hasNext: true,
                preparedIsCurrent: false, preparedIsQueued: false
            ) == .manualNext,
            "没预载下一首时应退回手动切歌"
        )

        // 跳过结尾的播放终点。
        expect(PlaybackHandoff.forwardEndSeconds(duration: 230, endTrim: 0) == nil, "没设跳过结尾不设终点")
        expect(PlaybackHandoff.forwardEndSeconds(duration: 230, endTrim: 10) == 220, "跳过结尾 10s → 终点 220s")
        expect(PlaybackHandoff.forwardEndSeconds(duration: 230, endTrim: 229.5) == nil, "跳过结尾吃掉整首当没设")
        expect(PlaybackHandoff.forwardEndSeconds(duration: 0, endTrim: 10) == nil, "时长未知不设终点")
        expect(PlaybackHandoff.forwardEndSeconds(duration: .infinity, endTrim: 10) == nil, "时长非有限不设终点")
        expect(PlaybackHandoff.forwardEndSeconds(duration: 230, endTrim: -5) == nil, "负的跳过结尾当没设")

        if failures == 0 {
            print("PASS: PlaybackHandoffTests 全部通过")
        } else {
            print("FAILED: \(failures) 项失败")
            exit(1)
        }
    }
}
