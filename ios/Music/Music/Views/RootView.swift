// 用途：根视图。进汽水式资料库首页，播放页全屏覆盖；进后台摘画面保证声音继续。
import SwiftUI

struct RootView: View {
    @EnvironmentObject private var service: ConversionService
    @EnvironmentObject private var player: MediaPlayer
    @ObservedObject private var apifyKeys = ApifyKeyStore.shared
    @ObservedObject private var bilibiliAuth = BilibiliAuthStore.shared
    @Environment(\.scenePhase) private var scenePhase

    @AppStorage(WordLyrics.enabledKey) private var autoWords = false

    /// 设置面板挂在根上：资料库齿轮和确认框里的「去设置」都开同一个。
    @State private var showsSettings = false
    /// 仅用于命令行截图：直接打开「设置 → 转视频」。
    @State private var settingsInitialRoute: SettingsRoute?

    var body: some View {
        LibraryView(showsSettings: $showsSettings)
            .sheet(item: seasonPickerBinding) { season in
                EpisodePickerView(season: season)
                    .environmentObject(service)
            }
        .fullScreenCover(isPresented: Binding(
            get: { player.isExpanded },
            set: { player.isExpanded = $0 }
        )) {
            PlayerView().environmentObject(service)
                .environmentObject(player)
        }
        .sheet(isPresented: $showsSettings, onDismiss: { settingsInitialRoute = nil }) {
            SettingsView(initialRoute: settingsInitialRoute)
                .environmentObject(service)
                .environmentObject(player)
        }
        .overlay { clipboardConfirm }
        .task(id: autoWords) {
            let items = service.library.items
            if let playing = items.first(where: { $0.id == player.currentID }) {
                await player.lyrics.upgrade(playing)
            }
            await WordLyrics.shared.backfill(items)
        }
        .task {
            // 统一修复已有歌曲的歌词：缺的补、纯文本升级、旧时间轴重取。
            await LyricsSync.repairAll(items: service.library.items)
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                // 音频只出封面；视频回前台恢复画面
                player.showsVideo = player.currentHasPicture
                Task {
                    await service.adoptExternalMedia()
                    await service.backfillLoudnessIfNeeded()
                }
                // 从抖音复制完链接切回来，正是「识别剪贴板」最自然的时机。
                // 剪贴板没换过内容就不会读、也不会弹系统授权框（见 ClipboardReader）。
                if !clipboardCheckDisabled {
                    Task { await service.checkClipboard() }
                }
            case .background:
                // 摘掉视频图层，改为纯音频播放，避免被系统挂起
                player.showsVideo = false
                // 进后台是最后的存档机会：被系统回收时不会再有别的回调
                player.savePosition()
            default:
                break
            }
        }
        // 启动时先把外部塞进来的媒体收进资料库（「文件」App 或 Mac 推过来的 MP3），
        // 再续播上次那首 —— 顺序不能反，不然刚收进来的文件还不在 `items` 里，续播会找不到。
        // 只在这里调（`.task` 一个视图生命周期只跑一次 = 冷启动）；切回前台不续播，
        // 否则暂停着切走再回来会被强行放起来，正在放的那首也会被打断。
        .task {
            let startScreen = ProcessInfo.processInfo.environment["D2M_START_SCREEN"]
            if startScreen == "settings" || startScreen == "convert" {
                settingsInitialRoute = startScreen == "convert" ? .convert : nil
                showsSettings = true
            }
            await service.adoptExternalMedia()
            Task { await service.backfillLoudnessIfNeeded() }
            player.startPlayback(from: service.library.items)
            playRequestedItemIfAny()
            // 老 YouTube 条目没有内嵌封面：后台补，不挡续播。
            Task { await service.backfillArtworkIfNeeded() }
            await player.runJumpDemoIfRequested()
            await player.runModeDemoIfRequested()
            await player.runPreviewDemoIfRequested()
            await player.runGaplessDemoIfRequested()
            await player.runPreampDemoIfRequested()
            await service.submitDemoLinkIfRequested()
        }
        // 启动时识别一次剪贴板：确认框挂在根上，设置页之外也能看到。
        .task {
            if !clipboardCheckDisabled {
                await service.checkClipboard()
            }
        }
    }

    /// 真机截图/自动化时跳过剪贴板读取，避免 iOS 的“粘贴自…”系统框挡住页面。
    /// 只在 Debug 包生效，正常运行仍然会识别剪贴板里的链接。
    private var clipboardCheckDisabled: Bool {
#if DEBUG
        ProcessInfo.processInfo.environment["D2M_SKIP_CLIPBOARD"] == "1"
#else
        false
#endif
    }

    /// 从剪贴板确认框进入的合集选集：设置页没开时由根视图弹；
    /// 设置页开着时交给 ConvertView 自己弹，避免两层 sheet 抢。
    private var seasonPickerBinding: Binding<BangumiSeason?> {
        Binding(
            get: { showsSettings ? nil : service.pendingSeason },
            set: { if $0 == nil { service.dismissSeason() } }
        )
    }

    /// 真机验证用：`D2M_PLAY=<标题片段>` 时直接开播并打开播放页。
    /// 走的是和用户点列表完全一样的 `service.play(item)`，队列是整库，能验证上一首/下一首。
    private func playRequestedItemIfAny() {
#if DEBUG
        guard let needle = ProcessInfo.processInfo.environment["D2M_PLAY"], !needle.isEmpty,
              let item = service.library.items.first(where: { $0.title.contains(needle) }) else { return }
        MusicDebug.log("调试：按 D2M_PLAY 开播《\(item.title.prefix(24))》")
        service.play(item)
        player.isExpanded = true
#endif
    }

    /// 剪贴板确认框：挂成 overlay 而不是 `.alert`——
    /// 系统弹窗只能横排按钮、按钮标题也不会实时刷新，撑不住「外圈倒计时环 + 圈里一个按钮」。
    @ViewBuilder
    private var clipboardConfirm: some View {
        if let prompt = service.clipboardPrompt {
            ClipboardConfirmView(
                prompt: prompt,
                onIgnore: { service.dismissClipboardPrompt() },
                // 点下载和倒计时到点都走这里，提交的是传进来的这份 prompt 本身，
                // 不读 service.clipboardPrompt——confirm 会先把它置空，读当前状态等于把这次提交丢掉。
                onConfirm: { Task { await service.confirm(prompt) } },
                blockedReason: blockedReason(for: prompt),
                // 和入队走同一套去重键：框上预告的数字，跟点下去之后的结论必然一致
                status: service.status(for: prompt),
                // 「去设置」：先收起这个框，再开设置面板 —— 两个 sheet/overlay 叠着会打架
                onFix: {
                    service.dismissClipboardPrompt()
                    settingsInitialRoute = nil
                    showsSettings = true
                }
            )
            // 换了 prompt（又复制了新链接）就重新开一轮倒计时，别沿用上一轮的剩余秒数
            .id(prompt.id)
        }
    }

    /// 这批链接现在下不了的原因。
    /// YouTube 走 Apify 是要花钱的、而且没 token 就一定失败，所以不该让它跟着倒计时自动入队：
    /// 5 秒后自动失败一次，用户还得自己猜到是缺 token。改成当场说明白、把人送去填。
    private func blockedReason(for prompt: ClipboardPrompt) -> String? {
        if prompt.sources.contains(.bilibili), !bilibiliAuth.hasCookies {
            return "这批里有 B 站链接，需要先登录 —— 去设置里登录 B 站。"
        }
        guard prompt.isPaid, !apifyKeys.hasUsableKey else { return nil }
        if apifyKeys.hasAnyKey {
            return "这批里有 YouTube 链接，但所有 Apify key 都不可用 —— 去设置里充值或换一个。"
        }
        return "这批里有 YouTube 链接，还没填 Apify token —— 去右上角设置里加一个。"
    }
}
