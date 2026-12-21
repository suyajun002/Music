// 用途：资料库首页的汽水式外框：继续播放卡、深色背景、底部三栏导航。
// 只负责渲染和点击回调；播放/下载/排序状态仍由 LibraryView 传入。
import SwiftUI

struct LibraryBackdrop: View {
    let artworkURL: URL?
    var theme: LibraryTheme = .fallback

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [theme.baseTop, theme.baseBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            if let url = artworkURL, let image = ArtworkCache.image(at: url) {
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 70)
                            .saturation(0.72)
                            .opacity(0.20)
                    }
                    .clipped()
            }

            RadialGradient(
                colors: [theme.glow.opacity(0.20), .clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 520
            )

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.10), location: 0),
                    .init(color: .black.opacity(0.52), location: 0.58),
                    .init(color: .black.opacity(0.94), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

struct LibraryHeroCard: View {
    @EnvironmentObject private var service: ConversionService

    let item: MediaItem
    let isCurrent: Bool
    let theme: LibraryTheme
    let progress: Double
    let elapsedText: String
    let remainingText: String
    let onOpen: () -> Void

    var body: some View {
        Button(action: onOpen) {
            ZStack(alignment: .bottomLeading) {
                artwork

                LinearGradient(
                    stops: [
                        .init(color: .black.opacity(0.46), location: 0),
                        .init(color: .black.opacity(0.14), location: 0.28),
                        .init(color: .black.opacity(0.58), location: 0.60),
                        .init(color: .black.opacity(0.88), location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 0) {
                    Spacer(minLength: 14)

                    Text(item.displayTitle)
                        .font(.system(size: 26, weight: .bold))
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                        .shadow(color: .black.opacity(0.50), radius: 12, y: 2)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.white.opacity(0.84))
                        .lineLimit(1)
                        .padding(.top, 4)
                        .shadow(color: .black.opacity(0.45), radius: 8, y: 1)

                    if isCurrent {
                        ProgressView(value: min(1, max(0, progress)))
                            .tint(theme.accent)
                            .padding(.top, 14)

                        HStack {
                            Text(elapsedText)
                            Spacer()
                            Text(remainingText)
                        }
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(.top, 3)
                        .shadow(color: .black.opacity(0.45), radius: 6, y: 1)
                    }
                }
                .padding(18)
            }
            .frame(height: 218)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
            }
        }
        .buttonStyle(.plain)
        .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
        .accessibilityLabel(isCurrent ? "打开正在播放" : "播放这首并打开播放页")
    }

    @ViewBuilder
    private var artwork: some View {
        if let url = service.library.artworkURL(for: item), let image = ArtworkCache.image(at: url) {
            Color.clear
                .overlay {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
        } else {
            LinearGradient(
                colors: [Color(red: 0.26, green: 0.22, blue: 0.34), Color(red: 0.08, green: 0.08, blue: 0.11)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var subtitle: String {
        // 没有识别出歌手就只留时长/分段，不拿「未知歌手」占位，也不重复歌名。
        let detail = service.library.subtitle(for: item)
        guard let artist = item.displayArtist else { return detail }
        return "\(artist) · \(detail)"
    }
}

