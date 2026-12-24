// 用途：整体音量 preamp 的实时增益盒。
// 拖动「整体音量」滑杆时只改这里，不重建 audioMix / MTAudioProcessingTap，
// 否则播放中替换 tap 会让 AVPlayer 卡顿甚至暂停。
import Foundation
import os

final class LivePreamp {
    static let shared = LivePreamp()

    private let state = OSAllocatedUnfairLock(initialState: Float(1))

    /// 线性增益，1.0 = 0 dB。
    var linear: Float {
        get { state.withLock { $0 } }
        set { state.withLock { $0 = newValue } }
    }

    func setDB(_ db: Float) {
        linear = powf(10, db / 20)
    }
}
