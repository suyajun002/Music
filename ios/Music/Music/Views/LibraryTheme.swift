// 用途：资料库首页的歌曲主题色。取当前曲目（播放中或暂停中）封面的主色/副色，
// 生成深色背景和强调色；没有当前曲目或封面取不到颜色时回退默认粉色主题。
import SwiftUI
import UIKit

struct LibraryTheme: Equatable {
    let accent: Color
    let glow: Color
    let baseTop: Color
    let baseBottom: Color

    static let fallback = LibraryTheme(
        accent: .musicRose,
        glow: .musicRose,
        baseTop: .musicInk,
        baseBottom: .musicInk
    )

    init(accent: Color, glow: Color, baseTop: Color, baseBottom: Color) {
        self.accent = accent
        self.glow = glow
        self.baseTop = baseTop
        self.baseBottom = baseBottom
    }

    init(palette: ArtworkPalette) {
        guard !palette.isFallback,
              let primary = Self.hsb(palette.primary),
              let secondary = Self.hsb(palette.secondary) else {
            self = .fallback
            return
        }
        accent = Color(
            hue: primary.hue,
            saturation: min(0.88, max(0.38, primary.saturation)),
            brightness: min(0.96, max(0.78, primary.brightness))
        )
        glow = Color(
            hue: secondary.hue,
            saturation: min(0.85, max(0.35, secondary.saturation)),
            brightness: min(0.68, max(0.42, secondary.brightness))
        )
        baseTop = Color(
            hue: primary.hue,
            saturation: min(0.35, max(0.12, primary.saturation * 0.55)),
            brightness: 0.15
        )
        baseBottom = Color(
            hue: secondary.hue,
            saturation: min(0.30, max(0.10, secondary.saturation * 0.45)),
            brightness: 0.075
        )
    }

    private static func hsb(_ color: UIColor) -> (hue: Double, saturation: Double, brightness: Double)? {
        var hue: CGFloat = 0
        var saturation: CGFloat = 0
        var brightness: CGFloat = 0
        var alpha: CGFloat = 0
        guard color.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha) else {
            return nil
        }
        return (Double(hue), Double(saturation), Double(brightness))
    }
}

enum LibraryThemeCache {
    private final class Box {
        let theme: LibraryTheme
        init(_ theme: LibraryTheme) { self.theme = theme }
    }

    private static let cache = NSCache<NSString, Box>()

    static func theme(for artworkURL: URL?) -> LibraryTheme {
        guard let artworkURL else { return .fallback }
        let key = artworkURL.path as NSString
        if let cached = cache.object(forKey: key) { return cached.theme }
        guard let image = ArtworkCache.image(at: artworkURL) else { return .fallback }
        let palette = ArtworkPalette.from(image)
        let theme = palette.isFallback ? LibraryTheme.fallback : LibraryTheme(palette: palette)
        cache.setObject(Box(theme), forKey: key)
        return theme
    }
}
