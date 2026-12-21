// 用途：资料库首页的汽水式外框：继续播放卡、深色背景、底部三栏导航。
// 只负责渲染和点击回调；播放/下载/排序状态仍由 LibraryView 传入。
import SwiftUI

struct LibraryBackdrop: View {
    let artworkURL: URL?

    var body: some View {
        ZStack {
            Color.musicInk

            if let url = artworkURL, let image = ArtworkCache.image(at: url) {
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 70)
                            .saturation(0.72)
                            .opacity(0.24)
                    }
                    .clipped()
            }

            RadialGradient(
                colors: [Color.musicRose.opacity(0.14), .clear],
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
    @EnvironmentObject private var player: MediaPlayer

    let item: MediaItem
    let isCurrent: Bool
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
                    HStack {
                        Text(isCurrent ? "继续播放" : "开始播放")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                        Spacer()
                        Text(isCurrent ? player.mode.label : item.durationText)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.88))
                    }
                    .shadow(color: .black.opacity(0.50), radius: 6, y: 1)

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
                            .tint(.musicRose)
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

                    HStack {
                        Spacer()

                        Text(isCurrent ? "正在播放" : "\(service.library.items.count) 首")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .padding(.top, 12)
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

struct LibraryBottomBar: View {
    let isPlaying: Bool
    let onPlay: () -> Void
    let onSettings: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(.white.opacity(0.10))
                .frame(height: 0.5)

            HStack(alignment: .top, spacing: 0) {
                tab("播放列表", icon: "music.note.list", active: true, action: {})

                Button(action: onPlay) {
                    ZStack {
                        Circle()
                            .fill(Color.musicRose)
                            .frame(width: 58, height: 58)
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .offset(x: isPlaying ? 0 : 2)
                    }
                    .foregroundStyle(Color.musicInk)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .offset(y: -6)
                .accessibilityLabel(isPlaying ? "暂停" : "播放")

                tab("设置", icon: "gearshape", action: onSettings)
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 2)
        }
        .background(.ultraThinMaterial)
        .background(Color.musicInk.opacity(0.92))
    }

    private func tab(
        _ title: String,
        icon: String,
        active: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 24)
                Text(title)
                    .font(.system(size: 10, weight: .medium))
            }
            .foregroundStyle(active ? Color.musicRose : .white.opacity(0.68))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}
