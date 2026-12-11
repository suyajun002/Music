import Foundation
import UIKit

/// 把当前播放信息写入命名剪贴板，供骑行 App 生成文案时读取。
enum NowPlayingBridge {
    private static let pasteboardName = UIPasteboard.Name("com.suyajun.ridepost.now-playing")

    private struct Payload: Codable {
        let title: String
        let artist: String
        let elapsed: Double
        let duration: Double
        let isPlaying: Bool
        let updatedAt: TimeInterval
    }

    static func publish(title: String, artist: String, elapsed: Double, duration: Double, isPlaying: Bool) {
        let payload = Payload(
            title: title,
            artist: artist,
            elapsed: elapsed,
            duration: duration,
            isPlaying: isPlaying,
            updatedAt: Date().timeIntervalSince1970
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }
        let board = UIPasteboard(name: pasteboardName, create: true)
        board?.string = String(data: data, encoding: .utf8)
    }

    static func clear() {
        let board = UIPasteboard(name: pasteboardName, create: false)
        board?.string = nil
    }
}
