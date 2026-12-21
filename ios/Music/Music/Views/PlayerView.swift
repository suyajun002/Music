// 用途：全屏播放页。布局参考汽水音乐：沉浸式封面卡 + 当前歌词 + 歌曲信息/动作 + 底部播放导航。
// 只改渲染层：播放、歌词、灵动岛、音效仍由 MediaPlayer / LyricsStore / AudioEffectPresets 负责。
import SwiftUI

struct PlayerView: View {
    @EnvironmentObject private var service: ConversionService
    @EnvironmentObject private var player: MediaPlayer
    @Environment(\.dismiss) private var dismiss

    @State private var showsLyrics = false
    @State private var showsEffects = false
    @State private var showsSettings = false
    @State private var showsMenu = false
    @State private var showsVideo = false
    @State private var dragOffset: CGFloat = 0

    private var item: MediaItem? {
        guard let id = player.currentID else { return nil }
        return service.library.items.first { $0.id == id }
    }

    private var artworkURL: URL? {
        item.flatMap { service.library.artworkURL(for: $0) }
    }

    private var title: String {
        item?.trackTitle ?? player.currentTitle
    }

    private var artist: String {
        guard let artist = item?.artist, !artist.isEmpty else { return "未知歌手" }
        return artist
    }

    private var effect: EffectPresetConfig? {
        AudioEffectPresets.preset(id: player.audioEffectID)
    }

    private var lyricLine: String? {
        player.lyrics.line(at: player.elapsed)
    }

    var body: some View {
        ZStack {
            backdrop

            VStack(spacing: 0) {
                header
                playerContent
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            bottomBar
        }
        .tint(.musicRose)
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showsLyrics) {
            lyricsSheet
        }
        .sheet(isPresented: $showsEffects) {
            effectsSheet
                .presentationDetents([.height(510), .large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsSettings) {
            SettingsView()
                .environmentObject(service)
                .environmentObject(player)
        }
        .confirmationDialog("播放页", isPresented: $showsMenu, titleVisibility: .hidden) {
            Button("音效") { showsEffects = true }
            if player.currentHasPicture {
                Button(showsVideo ? "显示封面" : "显示视频") { showsVideo.toggle() }
            }
            Button("返回资料库") { closePlayer() }
            Button("取消", role: .cancel) {}
        }
        .onChange(of: player.currentID) { _ in
            showsVideo = false
        }
        .task {
#if DEBUG
            await runSwipeDemoIfRequested()
#endif
        }
    }

#if DEBUG
    @MainActor
    private func runSwipeDemoIfRequested() async {
        guard ProcessInfo.processInfo.environment["D2M_SWIPE_DEMO"] == "1" else { return }
        try? await Task.sleep(for: .seconds(2))
        MusicDebug.log("滑动演示：下一首")
        goToNextTrack()
        try? await Task.sleep(for: .seconds(2))
        MusicDebug.log("滑动演示：下一首（队尾绕回队首）")
        goToNextTrack()
        try? await Task.sleep(for: .seconds(2))
        MusicDebug.log("滑动演示：上一首")
        goToPreviousTrack()
        try? await Task.sleep(for: .seconds(2))
        MusicDebug.log("滑动演示：上一首（队首绕回队尾）")
        goToPreviousTrack()
    }
#endif

    // MARK: - 上下滑切歌

    private var playerContent: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                heroCard(height: heroHeight(in: geo.size.height))
                    .padding(.horizontal, 18)
                    .padding(.top, 10)

                creditsBlock
                songBlock
                actionRow
                progressBlock

                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .offset(y: dragOffset)
            .gesture(swipeGesture)
        }
    }

    private func heroHeight(in availableHeight: CGFloat) -> CGFloat {
        min(380, max(244, availableHeight - 286))
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let vertical = abs(value.translation.height) > abs(value.translation.width)
                guard vertical else { return }
                dragOffset = value.translation.height * 0.18
            }
            .onEnded { value in
                let vertical = abs(value.translation.height) > abs(value.translation.width)
                let distance = value.translation.height
                let projected = value.predictedEndTranslation.height
                MusicDebug.log("播放页手势结束：dy=\(Int(distance)) dx=\(Int(value.translation.width)) projected=\(Int(projected))")

                withAnimation(.spring(response: 0.32, dampingFraction: 0.82)) {
                    dragOffset = 0
                }

                guard vertical, abs(distance) > 60 || abs(projected) > 180 else { return }
                if distance < 0 {
                    goToNextTrack()
                } else {
                    goToPreviousTrack()
                }
            }
    }

    private func goToNextTrack() {
        player.nextLooping()
    }

    private func goToPreviousTrack() {
        player.previousLooping()
    }

    // MARK: - 背景 / 头部

    private var backdrop: some View {
        ZStack {
            Color.musicInk
            if let url = artworkURL, let image = ArtworkCache.image(at: url) {
                Color.clear
                    .overlay {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .blur(radius: 58)
                            .saturation(0.75)
                            .opacity(0.52)
                    }
                    .clipped()
            }
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.18), location: 0),
                    .init(color: .black.opacity(0.48), location: 0.46),
                    .init(color: .black.opacity(0.92), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

    private var header: some View {
        HStack(spacing: 14) {
            Button {
                showsMenu = true
            } label: {
                Image(systemName: "line.3.horizontal")
                    .font(.system(size: 20, weight: .semibold))
                    .frame(width: 34, height: 34)
            }

            Spacer(minLength: 8)

            Button {
                showsEffects = true
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: 18, weight: .medium))
                    .frame(width: 32, height: 32)
            }

            Button {
                closePlayer()
            } label: {
                ArtworkView(url: artworkURL, size: 30, corner: 15)
            }
            .accessibilityLabel("返回资料库")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    // MARK: - 封面卡

    private func heroCard(height: CGFloat) -> some View {
        ZStack(alignment: .bottom) {
            artworkLayer

            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.34), location: 0),
                    .init(color: .black.opacity(0.04), location: 0.34),
                    .init(color: .black.opacity(0.54), location: 1),
                ],
                startPoint: .top,
                endPoint: .bottom
            )

            VStack(spacing: 0) {
                heroTop

                Spacer(minLength: 18)

                if let lyricLine {
                    Text(lyricLine)
                        .font(.system(size: 18, weight: .semibold))
                        .lineSpacing(7)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .minimumScaleFactor(0.72)
                        .shadow(color: .black.opacity(0.34), radius: 14, y: 2)
                        .padding(.horizontal, 18)
                        .frame(maxWidth: .infinity)
                }

                Spacer(minLength: 18)

                heroBottom
            }
            .padding(18)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.10), lineWidth: 0.5)
        }
        .shadow(color: .black.opacity(0.32), radius: 28, y: 16)
        .overlay {
            Button {
                showsLyrics = true
            } label: {
                Color.clear
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.bottom, player.currentHasPicture ? 56 : 0)
            .accessibilityLabel("查看歌词")
        }
    }

    @ViewBuilder
    private var artworkLayer: some View {
        if showsVideo, player.currentHasPicture {
            Color.black
                .overlay {
                    VideoSurface(player: player.player)
                }
                .clipped()
        } else if let url = artworkURL, let image = ArtworkCache.image(at: url) {
            Color.clear
                .overlay {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
                .clipped()
        } else {
            LinearGradient(
                colors: [Color(red: 0.25, green: 0.23, blue: 0.30), Color(red: 0.09, green: 0.09, blue: 0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var heroTop: some View {
        HStack(spacing: 11) {
            ArtworkView(url: artworkURL, size: 38, corner: 19)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(artist)
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.62))
            }

            Spacer(minLength: 8)

            Label(effect?.name ?? "原声", systemImage: "waveform")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.78))
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var heroBottom: some View {
        if player.currentHasPicture {
            HStack(spacing: 16) {
                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.22)) {
                        showsVideo.toggle()
                    }
                } label: {
                    Label(showsVideo ? "封面" : "视频", systemImage: showsVideo ? "photo" : "play.rectangle")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: - 歌曲信息

    @ViewBuilder
    private var creditsBlock: some View {
        if !credits.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(credits.enumerated()), id: \.offset) { _, credit in
                    HStack(spacing: 6) {
                        Text("\(credit.0)：")
                            .foregroundStyle(.white.opacity(0.56))
                        Text(credit.1)
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .font(.system(size: 13))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 26)
            .padding(.top, 14)
        }
    }

    private var songBlock: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 29, weight: .bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                if player.currentHasPicture { tag("视频") }
            }
            .foregroundStyle(.white)

            HStack(spacing: 10) {
                Text(artist)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.white.opacity(0.68))
                Text(item?.durationText ?? player.durationText)
                    .font(.system(size: 12))
                    .foregroundStyle(.white.opacity(0.36))
            }
            .padding(.top, 8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 26)
        .padding(.top, 12)
    }

    private func tag(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.68))
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }

    private var actionRow: some View {
        HStack(spacing: 30) {
            action("歌词", icon: "quote.bubble") { showsLyrics = true }
            action("音效", icon: "waveform") { showsEffects = true }
            ShareLink(item: shareText) {
                actionLabel("分享", icon: "square.and.arrow.up")
            }
            if player.currentHasPicture {
                action(showsVideo ? "封面" : "视频", icon: showsVideo ? "photo" : "play.rectangle") {
                    withAnimation(.easeInOut(duration: 0.22)) { showsVideo.toggle() }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .padding(.top, 16)
    }

    private func action(_ title: String, icon: String, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
            actionLabel(title, icon: icon)
        }
        .buttonStyle(.plain)
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .regular))
            Text(title)
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.58))
        }
        .foregroundStyle(.white.opacity(0.92))
        .frame(minWidth: 38)
    }

    // MARK: - 进度

    private var progressBlock: some View {
        VStack(spacing: 0) {
            Slider(
                value: Binding(get: { player.progress }, set: { player.scrub(to: $0) }),
                in: 0...1,
                onEditingChanged: { editing in
                    if editing { player.beginScrubbing() } else { player.endScrubbing() }
                }
            )

            HStack {
                Text(player.elapsedText)
                Spacer()
                Text(player.remainingText)
            }
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(.white.opacity(0.38))
            .padding(.top, 2)

            HStack(spacing: 10) {
                Button {
                    player.toggleMode()
                } label: {
                    Label(player.mode.label, systemImage: player.mode == .shuffle ? "shuffle" : "list.bullet")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58))
                }
                .buttonStyle(.plain)

                Spacer()

                if let effect {
                    Text("音效：\(effect.name)")
                        .font(.system(size: 11))
                        .foregroundStyle(.white.opacity(0.46))
                }
            }
            .padding(.top, 9)
        }
        .tint(.musicRose)
        .padding(.horizontal, 26)
        .padding(.top, 6)
    }

    // MARK: - 底部导航

    private var bottomBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(.white.opacity(0.10))
                .frame(height: 0.5)

            HStack(alignment: .top, spacing: 0) {
                tab("资料库", icon: "square.stack") { closePlayer() }

                Button {
                    player.toggle()
                } label: {
                    ZStack {
                        Circle()
                            .fill(Color.musicRose)
                            .frame(width: 58, height: 58)
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                    .foregroundStyle(Color.musicInk)
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity)
                .offset(y: -6)

                tab("设置", icon: "gearshape") { showsSettings = true }
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
            .padding(.bottom, 2)
        }
        .background(.ultraThinMaterial)
        .background(Color.musicInk.opacity(0.92))
    }

    private func tab(_ title: String, icon: String, active: Bool = false, perform: @escaping () -> Void) -> some View {
        Button(action: perform) {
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

    // MARK: - 歌词 / 音效面板

    private var lyricsSheet: some View {
        NavigationStack {
            ZStack {
                LibraryBackdrop(artworkURL: artworkURL)
                    .ignoresSafeArea()
                LyricsStage(store: player.lyrics, elapsed: player.elapsed) { time in
                    player.seek(toSeconds: time)
                }
                .padding(.horizontal, 12)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showsLyrics = false }
                }
            }
        }
        .tint(.musicRose)
        .preferredColorScheme(.dark)
    }

    private var effectsSheet: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 3), spacing: 12) {
                    ForEach(AudioEffectPresets.all) { preset in
                        effectTile(preset)
                    }
                }
                .padding(18)
                Button(player.audioEffectID == nil ? "原声 ✓" : "恢复原声") {
                    player.setAudioEffect(id: nil)
                }
                .padding(.bottom)
            }
            .background(Color.musicInk)
            .navigationTitle("音效")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showsEffects = false }
                }
            }
        }
        .tint(.musicRose)
        .preferredColorScheme(.dark)
    }

    private func effectTile(_ preset: EffectPresetConfig) -> some View {
        let selected = player.audioEffectID == preset.id
        return Button {
            player.setAudioEffect(id: preset.id)
        } label: {
            VStack(spacing: 12) {
                Image(systemName: selected ? "waveform.circle.fill" : "waveform")
                    .font(.title)
                Text(preset.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .frame(maxWidth: .infinity, minHeight: 102)
            .foregroundStyle(selected ? Color.musicInk : .white)
            .background(selected ? Color.musicRose : .white.opacity(0.07),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityHint(Text(preset.subtitle))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - 辅助

    private var credits: [(String, String)] {
        guard let lyrics = player.lyrics.lyrics else { return [] }
        let keys = ["作词", "作曲", "编曲", "制作人"]
        var result: [(String, String)] = []
        for line in lyrics.lines.prefix(16) {
            let text = line.text.trimmingCharacters(in: .whitespaces)
            guard let separator = text.firstIndex(where: { $0 == ":" || $0 == "：" }) else { continue }
            let key = String(text[..<separator]).trimmingCharacters(in: .whitespaces)
            guard keys.contains(key) else { continue }
            let value = String(text[text.index(after: separator)...]).trimmingCharacters(in: .whitespaces)
            guard !value.isEmpty, !result.contains(where: { $0.0 == key }) else { continue }
            result.append((key, value))
        }
        return result
    }

    private var shareText: String {
        "\(artist) - \(title)"
    }

    private func closePlayer() {
        player.isExpanded = false
        dismiss()
    }

    /// 单独一层是为了用 `@ObservedObject` 盯住 `player.lyrics`。`LyricsStore` 是
    /// `MediaPlayer` 的嵌套对象，外层 `player` 发通知不会带上它，直接在 `PlayerView`
    /// 里读状态会停在「加载中」直到下一次 `elapsed` 变化。
    private struct LyricsStage: View {
        @ObservedObject var store: LyricsStore
        let elapsed: TimeInterval
        let seek: (TimeInterval) -> Void

        var body: some View {
            Group {
                switch store.state {
                case .idle, .loading:
                    ProgressView()
                        .tint(.musicRose)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                case .ready(let value):
                    LyricsView(
                        lyrics: value,
                        elapsed: elapsed,
                        delay: store.delay,
                        onSeek: seek
                    )
                case .unavailable:
                    VStack(spacing: 10) {
                        Image(systemName: "quote.bubble")
                            .font(.largeTitle)
                            .foregroundStyle(.tertiary)
                        Text("没有找到这首歌的歌词")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
