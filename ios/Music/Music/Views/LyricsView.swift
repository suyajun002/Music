// 用途：播放页的歌词列表 —— 当前行高亮、自动居中，点一行跳到那句。
import SwiftUI

struct LyricsView: View {
    let lyrics: Lyrics
    let elapsed: Double
    let delay: TimeInterval
    let onSeek: (TimeInterval) -> Void

    @EnvironmentObject private var player: MediaPlayer
    @State private var liveIndex: Int?
    private var currentIndex: Int? {
        if lyrics.isSynced {
            return player.isPlaying ? liveIndex : lyrics.index(at: player.lyricClock, delay: delay)
        }
        return lyrics.index(at: elapsed, delay: delay)
    }

    private struct ClockInput: Equatable {
        let lyrics: Lyrics
        let delay: Double
        let running: Bool
    }

    var body: some View {
        scroll
            .task(id: ClockInput(lyrics: lyrics, delay: delay, running: player.isPlaying)) {
                guard player.isPlaying, lyrics.isSynced else { return }
                while !Task.isCancelled {
                    let next = lyrics.index(at: player.lyricClock, delay: delay)
                    if next != liveIndex { liveIndex = next }
                    try? await Task.sleep(nanoseconds: 50_000_000)
                }
            }
    }

    private var scroll: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 14) {
                    ForEach(Array(lyrics.lines.enumerated()), id: \.element.id) { index, line in
                        Group {
                            if index == currentIndex {
                                TimedLyricText(line: lyrics.displayLine(at: index), delay: delay, size: 26)
                            } else {
                                Text(line.text.isEmpty ? " " : line.text)
                            }
                        }
                            .font(.system(size: index == currentIndex ? 26 : 23,
                                          weight: index == currentIndex ? .semibold : .regular))
                            .foregroundStyle(index == currentIndex ? Color.white : Color.white.opacity(0.46))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity)
                            .id(line.id)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                guard lyrics.isSynced else { return }
                                // 歌词时间轴是「原版」的，本机音频前面多出来的那段也要算上，
                                // 否则点一句会跳到比这句话早 offset 的位置。
                                onSeek(line.time + delay)
                            }
                    }
                }
                .padding(.vertical, 60)
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            // 上下淡出，避免第一行/最后一行被硬切在边缘。
            .mask(
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black, location: 0.12),
                        .init(color: .black, location: 0.88),
                        .init(color: .clear, location: 1),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
            )
            .onAppear {
                guard let currentIndex else { return }
                proxy.scrollTo(lyrics.lines[currentIndex].id, anchor: .center)
            }
            .onChange(of: currentIndex) { index in
                guard let index else { return }
                withAnimation(.easeInOut(duration: 0.35)) {
                    proxy.scrollTo(lyrics.lines[index].id, anchor: .center)
                }
            }
        }
    }

}

struct CoverLyric: View {
    @ObservedObject var store: LyricsStore
    @EnvironmentObject private var player: MediaPlayer
    let elapsed: Double

    var body: some View {
        if let lyrics = store.lyrics {
            TimelineView(.animation(minimumInterval: 0.05, paused: !player.isPlaying || !lyrics.isSynced)) { _ in
                let time = lyrics.isSynced ? player.lyricClock : elapsed
                if let index = lyrics.index(at: time, delay: store.delay), !lyrics.lines[index].text.isEmpty {
                    TimedLyricText(line: lyrics.displayLine(at: index), delay: store.delay, size: 18, cover: true)
                }
            }
        }
    }
}
