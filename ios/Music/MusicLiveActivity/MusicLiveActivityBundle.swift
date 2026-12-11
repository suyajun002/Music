// 用途：Live Activity 扩展入口。
import SwiftUI
import WidgetKit

@main
struct MusicLiveActivityBundle: WidgetBundle {
    var body: some Widget {
        PlaybackLiveActivity()
    }
}
