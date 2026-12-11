// 用途：资料库首页的汽水式外框：继续播放卡、深色背景、底部三栏导航。
// 只负责渲染和点击回调；播放/下载/排序状态仍由 LibraryView 传入。
import SwiftUI

struct LibraryBackdrop: View {
    let artworkURL: URL?

    var body: some View {
        ZStack {
            Color(red: 0.07, green: 0.08, blue: 0.09)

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
                colors: [Color(red: 0.35, green: 0.20, blue: 0.45).opacity(0.22), .clear],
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
    let isPlaying: Bool
    let progress: Double
    let elapsedText: String
    let remainingText: String
    let onOpen: () -> Void
    let onPlay: () -> Void
    let onNext: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            artwork

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.32), location: 0),
                    .init(color: .black.opacity(0.06), location: 0.34),
                    .init(color: .black.opacity(0.72), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            Button(action: onOpen) {
                Color.clear
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isCurrent ? "打开正在播放" : "播放这首并打开播放页")

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(isCurrent ? "继续播放" : "开始播放")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.68))
                    Spacer()
                    Text(isCurrent ? player.mode.label : item.durationText)
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.48))
                }

                Spacer(minLength: 14)

                Text(item.title)
                    .font(.system(size: 26, weight: .bold))
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                Text(subtitle)
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.66))
                    .lineLimit(1)
                    .padding(.top, 4)

                if isCurrent {
                    ProgressView(value: min(1, max(0, progress)))
                        .tint(.white)
                        .padding(.top, 14)

                    HStack {
                        Text(elapsedText)
                        Spacer()
                        Text(remainingText)
                    }
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.42))
                    .padding(.top, 3)
                }

                HStack(spacing: 10) {
                    Button(action: onPlay) {
                        Image(systemName: isCurrent && isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 42, height: 42)
                            .background(.white, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isCurrent && isPlaying ? "暂停" : "播放")

                    if isCurrent {
                        Button(action: onNext) {
                            Image(systemName: "forward.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.86))
                                .frame(width: 38, height: 38)
                                .background(.white.opacity(0.13), in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!player.hasNext)
                        .opacity(player.hasNext ? 1 : 0.36)
                        .accessibilityLabel("下一首")
                    }

                    Spacer()

                    Text(isCurrent ? "正在播放" : "\(service.library.items.count) 首")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.white.opacity(0.42))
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
        .shadow(color: .black.opacity(0.28), radius: 24, y: 12)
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
        let artist = (item.artist?.isEmpty == false ? item.artist! : "未知歌手")
        return "\(artist) · \(service.library.subtitle(for: item))"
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
                            .strokeBorder(.white, lineWidth: 2)
                            .frame(width: 58, height: 58)
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .offset(x: isPlaying ? 0 : 2)
                    }
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .offset(y: -14)
                .accessibilityLabel(isPlaying ? "暂停" : "播放")

                tab("设置", icon: "gearshape", action: onSettings)
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 2)
        }
        .background(.ultraThinMaterial)
        .background(Color(red: 0.05, green: 0.06, blue: 0.07).opacity(0.94))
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
            .foregroundStyle(active ? .white : .white.opacity(0.42))
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }
}
