// 用途：全局播放器（音乐 App 的「正在播放」内核）。队列、锁屏信息、封面、后台播放都在这里。
import AVFoundation
import MediaPlayer
import UIKit

/// 播放顺序。只做两态，对齐音乐 App 的随机开关（高亮=随机、灰=顺序）。
///
/// 不做「列表循环 / 单曲循环」：那两种是**循环**语义，跟「怎么排下一首」是两件事，
/// 掺进来会让按钮变成四态循环、按几下才知道自己在哪一档。等真需要了再加一排键，
/// 而不是塞进这一个开关里。
enum PlaybackMode: String, CaseIterable {
    /// 按资料库的顺序往下走，走到最后一首就停。
    case sequence
    /// 随机。洗完一轮之前**不会重复**同一首（见 `makeOrder(startingAt:)`）。
    case shuffle

    var label: String {
        switch self {
        case .sequence: return "顺序播放"
        case .shuffle: return "随机播放"
        }
    }
}

@MainActor
final class MediaPlayer: ObservableObject {
    @Published private(set) var currentID: String?
    @Published private(set) var currentTitle: String = ""
    @Published private(set) var isPlaying = false
    /// 播放顺序偏好。**存 UserDefaults**：这是播放器状态、跟资料库无关，
    /// 关掉 App 再回来还该是用户上次选的那一档。
    @Published private(set) var mode: PlaybackMode = .sequence
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var duration: Double = 0
    @Published private(set) var artwork: UIImage?
    /// 当前条目的媒体类型：决定播放页显示画面还是封面。
    @Published private(set) var currentKind: MediaKind = .video
    /// 后台播放时摘掉画面，避免 iOS 挂起视频渲染导致声音中断。
    @Published var showsVideo = true
    /// 是否展开全屏「正在播放」。
    @Published var isExpanded = false
    /// 当前音效预设 id（nil = 关）。预设本身是数据（Resources/effectPresets.json），
    /// 引擎按 id 组装模块链 —— 加一套音效只改 JSON，不动代码、不发版。
    @Published private(set) var audioEffectID: String?

    /// 用队列播放器而不是单条 AVPlayer：提前入队的下一首由它自己无缝接上，
    /// 这是「无缝连播」和单一 item 结尾前临时 replace 的根本区别。
    let player = AVQueuePlayer()
    /// 歌词：播放页要全量，锁屏/灵动岛的「正在播放」只能借副标题位显示当前这一句。
    let lyrics = LyricsStore()
    private var timeObserver: Any?
    /// 盯住 AVPlayer 的真实播放状态：暂停/播完/被系统中断都由它纠正按钮，避免图标和实际不符。
    private var statusObservation: NSKeyValueObservation?
    private var audioSessionObservers: [NSObjectProtocol] = []
    private var artworkLoader: @MainActor (MediaItem) -> URL? = { _ in nil }
    private var fileResolver: @MainActor (MediaItem) -> URL = { _ in URL(fileURLWithPath: "/dev/null") }
    /// 正在放的那条 AVPlayerItem；队列自动切到下一首时它也跟着换。
    private var currentPlayerItem: AVPlayerItem?
    /// 已提前建好、挂好音效/响度并插入队列的下一首。
    private struct PreparedNext {
        let media: MediaItem
        let asset: AVURLAsset
        let playerItem: AVPlayerItem
        let fileURL: URL
    }
    private var preparedNext: PreparedNext?
    /// 异步挂 audioMix 时用来挡过期任务：按 AVPlayerItem 记 token。
    private var mixTokens: [ObjectIdentifier: LyricRhythm] = [:]
    private var itemEndObserver: NSObjectProtocol?
    private var currentItemObservation: NSKeyValueObservation?
    /// 最近一次自动换歌是不是走的队列无缝衔接（真机自检用）。
    private var lastHandoffWasSeamless = false
    /// App 当前是否在前台。暂停后切到别的 App / 桌面时，用它决定要不要收掉自建灵动岛。
    /// 播放中切走仍要保留，所以不能只看 scenePhase 就一律 end。
    private var isAppForeground = true

    /// 队列的**原始顺序**（就是资料库给的那份，不随随机播放变动）。
    private var queue: [MediaItem] = []
    /// 实际播放的顺序，是 `queue` 的下标排列。顺序播放时它就是 `0,1,2...`；
    /// 随机播放时是一份洗好的排列。`index` 是**它**的下标，不是 `queue` 的。
    private var order: [Int] = []
    /// 在 `order` 里的位置。
    private var index = 0
    /// 当前这首在 `queue` 里的下标。
    private var currentQueueIndex: Int? { order.indices.contains(index) ? order[index] : nil }

    init() {
        // ⚠️ `mode` 必须在 `registerRemoteCommands()` **之前**读出来：
        // 那里最后一句会 `syncSystemShuffle()`，把模式报给系统。
        // 反过来的话，报出去的是默认的 `.sequence`，而用户存的可能是随机 ——
        // 现象就是「关了 App 再开，锁屏上的随机是高亮的，但 App 里是顺序」，
        // 或者更糟：用户点了随机、锁屏却还显示顺序，看起来像「随机没生效」。
        mode = Self.loadMode()
        // `D2M_AUDIO_FX=1`（或 `=预设id`）让命令行启动时直接带音效，省得真机上手动点。
        // 手机没法从命令行点 UI，这个 App 里其他验证（跳转/模式/试听演示）也是这个套路。
        let env = ProcessInfo.processInfo.environment["D2M_AUDIO_FX"]
        audioEffectID = (env == "1" ? "bassBoost" : env) ?? UserDefaults.standard.string(forKey: Self.audioEffectKey)
        configureSession()
        // 整体音量先按存的 preamp 同步进实时增益盒，之后滑杆只改它、不重建 tap。
        syncLivePreamp()
        observeAudioSession()
        addTimeObserver()
        observePlaybackStatus()
        observeQueueHandoff()
        registerRemoteCommands()
        migrateLegacySavePoint()
    }

    /// 顺序模式下「还有下一首」就是队列没见底；随机模式下由洗好的排列末尾决定。
    var hasNext: Bool { index + 1 < order.count }
    var hasPrevious: Bool { index > 0 }
    /// 当前这首有没有画面可看（音频只显示封面，切画面的按钮也不出现）。
    var currentHasPicture: Bool { currentKind.hasPicture }

    var progress: Double {
        // 用 `activeEnd`：设了跳过结尾时进度条该在「该结束的地方」就到底，
        // 而不是拖到真实末尾 —— 否则用户看到条还剩一截，歌却已经切走了。
        let end = activeEnd
        guard end > 0 else { return 0 }
        return min(1, max(0, elapsed / end))
    }

    var elapsedText: String { Self.format(elapsed) }
    var durationText: String { Self.format(duration) }

    /// 这首**实际会播到**的第几秒（设了跳过结尾就是这个提前量）。
    /// 没设过、或时长还不知道，就等于真实时长。
    ///
    /// 这是「跳过结尾」的唯一口径来源 —— 「放完了吗」「进度条拖到哪算尾」
    /// 「剩余时间显示多少」三处都必须用它，否则界面会自相矛盾：
    /// 比如进度条到底了但歌还在放，或者停在 0:00 却说「还剩 12 秒」。
    var effectiveEnd: Double {
        guard duration > 0 else { return duration }
        let trim = IntroSkip.shared.endTrim(for: currentID)
        // 跳过结尾比整首还长 → 当没设（不然这首直接没得放）
        return PlaybackHandoff.forwardEndSeconds(duration: duration, endTrim: trim) ?? duration
    }

    /// 试听用：临时盖在这首头上的「从哪到哪」，放完这一段就恢复原设置。
    /// 只影响这一遍播放，**不写盘**（写盘的是 `IntroSkip`）。
    ///
    /// 为什么试听不新增一个播放器、直接把这段塞给 `MediaPlayer` 最省事：
    /// 1. 它就有一个 AVPlayer，音量、锁屏、动画封面全都已经挂在上面了 ——
    ///    再开一路 AVPlayer 就等于再养一套这些，还多一层「两路声音谁说了算」。
    /// 2. 用户要的是「改完立马切到这首歌听」：让它跳到这首、按试听区间放，
    ///    跟「点这首歌来听」走的是同一条路，手感一致。
    private struct PreviewRange {
        let from: Double
        let to: Double
        /// **同一首**上试听时，记下试听前播到哪、在不在放 ——
        /// 试听结束要还回去，用户只是"借这首听一下开头/结尾"，不该把播放头丢在别处。
        /// 换了一首来试听时是 nil：那种情况本来就没有"原位"可回（见 `endPreview`）。
        let origin: Double?
        let wasPlaying: Bool
    }

    private var previewRange: PreviewRange?

    /// 这首**现在实际会播到**的第几秒。试听区间优先于存档设置 ——
    /// 试听放的就是还没保存的数字，不该被存档里的旧值顶掉。
    private var activeEnd: Double {
        if let p = previewRange { return p.to }
        return effectiveEnd
    }

    /// 音乐 App 右端显示的是剩余时间。用 `activeEnd` —— 设了跳过结尾时
    /// 剩余时间该倒数到那个点为止，不然会显示成「还剩 12 秒」却永远到不了 0。
    /// 试听时也一样：倒数的终点就是试听那一段的结尾点。
    var remainingText: String { "-" + Self.format(max(0, activeEnd - elapsed)) }

    /// 正在试听（「跳过开头/结尾」编辑框里按了试听）。
    var isPreviewing: Bool { previewRange != nil }

    // MARK: - 播放控制

    /// 由上层注入「文件在哪、封面在哪」，播放器只负责播放本身。
    func configure(
        files: @escaping @MainActor (MediaItem) -> URL,
        artwork: @escaping @MainActor (MediaItem) -> URL?
    ) {
        fileResolver = files
        artworkLoader = artwork
    }

    /// 封面是后补的（YouTube 老条目从缩略图补）时，让正在播放的锁屏/迷你条立刻刷新。
    func refreshArtwork() {
        guard let item = currentItem else { return }
        artwork = artworkLoader(item).flatMap { UIImage(contentsOfFile: $0.path) }
        updateNowPlaying()
        syncLiveActivity()
    }

    /// 从资料库点某一首进来（以及冷启动续播）：这一首听过一半的话，接着上次的地方放。
    func play(items: [MediaItem], startIndex: Int) {
        queue = items
        let plan = makeOrder(startingAt: startIndex)
        order = plan.order
        index = plan.index
        startCurrent(restoringPosition: true)
    }

    /// 试听专用入口：链路和 `play(items:startIndex:)` 完全一样，只是**不计入**
    /// 「被随机到过」的次数 —— 用户是在调跳过开头/结尾，不是真的在听这首。
    /// 计进去的话，反复试听同一首会把它自己推到队尾，反而更难轮到。
    private func playForPreview(items: [MediaItem], startIndex: Int) {
        queue = items
        let plan = makeOrder(startingAt: startIndex)
        order = plan.order
        index = plan.index
        // 试听绝不能自动切下一首：不预入队下一首，到点由周期观察者收掉试听。
        startCurrent(restoringPosition: true, countAsPlay: false, preparesNext: false)
    }

    /// 当前这首（`index` 指的是 `order`，真正的内容在 `queue`）。
    private var currentItem: MediaItem? {
        guard let qi = currentQueueIndex, queue.indices.contains(qi) else { return nil }
        return queue[qi]
    }

    /// 按当前模式排出一份播放顺序，外加「从哪一格开始放」。
    ///
    /// ⚠️ 返回值是 `(排列, 起点)` 而不是只给排列 —— 顺序模式下 `order` 就是
    /// `0,1,2...` 原样，起点靠 `index` 指，**不能**也把起点挪到队首。
    /// 早先的版本只返回排列、调用方一律 `index = 0`，结果在顺序模式下
    /// 「点第 5 首」会从第 1 首开始放（起点被 `0` 顶掉了）。
    ///
    /// 随机不是每次取下一首时现掷骰子，而是**先把整条排列洗好**。两个理由：
    /// 1. 掷骰子会重复 —— 同一首歌可能连着来三遍，那不是用户要的随机。
    /// 2. `hasNext` / 「下一首」按钮要知道后面还有没有，得有一份确定的序列。
    /// 洗完一轮之前不会重复；但**不是均匀洗**：按每首被听过几次分桶轮转，
    /// 让欠播的先轮到（见 `CoverageOrder`）。纯随机在有限次数里必然漏歌 ——
    /// 库里 N 首听 N 次，某一首一次都抽不到的概率还有约 37%。
    private func makeOrder(startingAt start: Int) -> (order: [Int], index: Int) {
        let all = Array(queue.indices)
        // 空队列 / 越界起点：返回空排列、起点 0，后面 `currentItem` 自然取不到东西。
        guard all.contains(start) else { return ([], 0) }
        guard mode == .shuffle, all.count > 1 else {
            // 顺序播放：原样排，起点用 index 指过去。点第 5 首就从第 5 首放，
            // 往后接着第 6、第 7……（跟音乐 App 点列表里某一首的手感一致）
            return (all, start)
        }
        // 随机：点播的那首**先响**，其余按「欠播优先」排。否则「点了 A 却在放 B」。
        // 计数按条目 id 存、跟队列下标无关，所以中途增删歌、重排库都不影响。
        let rest = all.filter { $0 != start }
        return ([start] + shuffledOrder(of: rest), 0)
    }

    /// 把给定的若干队列位置按「欠播优先」排成一个序列（不含 `queue` 里没给的）。
    /// 点播时排「除了起点之外的全部」；冷启动随机起播时排整库 —— 两处共用这一份规则。
    private func shuffledOrder(of positions: [Int]) -> [Int] {
        guard !positions.isEmpty else { return [] }
        let counts = PlaybackStatsStore.shared.counts(for: positions.map { queue[$0].id })
        let ordered = CoverageOrder.plan(playCounts: positions.map { counts[queue[$0].id] ?? 0 })
            .map { positions[$0] }
        let head = ordered.prefix(5).map { counts[queue[$0].id] ?? 0 }
        MusicDebug.log("随机排序：\(positions.count) 首，队首次数 \(head.map(String.init).joined(separator: ","))")
        return ordered
    }

    /// 切换顺序 / 随机。**不打断当前这首**：正在放的继续放，只改「下一首是谁」。
    func setMode(_ new: PlaybackMode) {
        guard new != mode else { return }
        mode = new
        Self.saveMode(new)
        syncSystemShuffle()
        guard let qi = currentQueueIndex else { return }
        let plan = makeOrder(startingAt: qi)
        order = plan.order
        index = plan.index
        // 下一首是谁已经变了：换掉提前预载的条目。
        refreshUpcomingItem()
        MusicDebug.log("播放模式：\(new.label)（当前《\(currentTitle)》不变，只重排后续）")
    }

    func toggleMode() {
        setMode(mode == .sequence ? .shuffle : .sequence)
    }

    private static let modeKey = "playback.mode"
    private static func loadMode() -> PlaybackMode {
        UserDefaults.standard.string(forKey: modeKey).flatMap(PlaybackMode.init(rawValue:)) ?? .sequence
    }
    private static func saveMode(_ mode: PlaybackMode) {
        UserDefaults.standard.set(mode.rawValue, forKey: modeKey)
    }

    /// 告诉系统「本 App 现在是不是随机」。
    ///
    /// 只设 `currentShuffleType` 不够 —— 这个命令**不注册 target，系统就不给按钮**，
    /// 锁屏/控制中心上那颗随机键根本不会出现。反过来，注册了却不更新类型，
    /// 系统显示的高亮状态就跟 App 里的对不上。
    private func syncSystemShuffle() {
        let command = MPRemoteCommandCenter.shared().changeShuffleModeCommand
        command.currentShuffleType = mode == .shuffle ? .items : .off
    }

    func play(item: MediaItem) {
        play(items: [item], startIndex: 0)
    }

    // MARK: - 音效

    private static let audioEffectKey = "audioEffect.presetID"

    /// 切音效。立刻对**当前这首**生效，不用重放：挂/摘 audioMix 都允许在播放中做。
    func setAudioEffect(id: String?) {
        guard id != audioEffectID else { return }
        audioEffectID = id
        UserDefaults.standard.set(id, forKey: Self.audioEffectKey)
        if id == nil {
            MusicDebug.log("音效：已关掉（恢复原声）")
        }
        refreshLoudness()
    }

    /// 用户改「音量均衡」开关后立刻对当前这首生效，不用重放。
    func refreshLoudness() {
        syncLivePreamp()
        if let item = currentPlayerItem ?? player.currentItem,
           let media = currentItem,
           let asset = item.asset as? AVURLAsset {
            refreshAudioMix(on: item, asset: asset, media: media, fileURL: fileResolver(media))
        }
        // 下一首的 mix 也要立刻跟着改，否则切音效后下一首还按旧配置放。
        if let next = preparedNext {
            refreshAudioMix(on: next.playerItem, asset: next.asset, media: next.media, fileURL: next.fileURL)
        }
    }

    /// 拖动「整体音量」滑杆时调用：只更新实时增益，**不重建 audioMix / tap**。
    /// 播放中替换 MTAudioProcessingTap 会让 AVPlayer 卡顿甚至暂停，滑杆必须走这条路。
    func refreshPreamp() {
        syncLivePreamp()
    }

    private func syncLivePreamp() {
        let db: Float = LoudnessStore.shared.isEnabled ? LoudnessStore.shared.preampDB : 0
        LivePreamp.shared.setDB(db)
    }

    /// 给这一条挂上音效和/或响度增益。
    ///
    /// 两处必须异步/二次校验：
    /// 1. **取音轨是 async**：iOS 16 起 `tracks(withMediaType:)` 是弃用接口，会阻塞主线程。
    /// 2. **加载完要确认还是同一首**：取音轨这几十毫秒里用户可能已经切歌，
    ///    把 mix 挂到旧 item 上等于白做，还会让日志说"挂上了"但耳朵没变。
    private func refreshAudioMix(
        on playerItem: AVPlayerItem,
        asset: AVURLAsset,
        media: MediaItem,
        fileURL: URL
    ) {
        let tokenKey = ObjectIdentifier(playerItem)
        let token = LyricRhythm()
        mixTokens[tokenKey] = token

        let preset = AudioEffectPresets.preset(id: audioEffectID)
        let baseGainDB = LoudnessStore.shared.baseGainDB(for: media, fileURL: fileURL)

        Task { [weak self] in
            guard let self else { return }
            do {
                let tracks = try await asset.loadTracks(withMediaType: .audio)
                guard let track = tracks.first else {
                    MusicDebug.log("音频混合：这首没有音轨，跳过")
                    return
                }
                // 只要求「还是当前的、或者是已经排好的下一首」；不能只认 player.currentItem，
                // 否则提前挂到下一首的 mix 会在它还没顶上时被丢掉。
                guard self.mixTokens[tokenKey] === token, self.isTrackedForMix(playerItem) else {
                    MusicDebug.log("音频混合：音轨加载完时这条已经不在队列里，丢掉这次的 mix")
                    return
                }

                let params = AVMutableAudioMixInputParameters(track: track)
                if let preset {
                    let tap = AudioEffectTap.make(preset: preset, extraGainDB: baseGainDB ?? 0, rhythm: token)
                    params.audioTapProcessor = tap
                    let preamp = LoudnessStore.shared.isEnabled ? LoudnessStore.shared.preampDB : 0
                    MusicDebug.log("音效：\(preset.name)已挂上《\(media.displayTitle)》，"
                                    + "基础 \(String(format: "%+.1f", baseGainDB ?? 0)) dB，"
                                    + "整体 \(String(format: "%+.1f", preamp)) dB（实时）")
                } else {
                    guard let tap = NormalizationTap.make(gainDB: baseGainDB, rhythm: token) else {
                        MusicDebug.log("响度：提升 tap 没装上，这首按原声放")
                        return
                    }
                    params.audioTapProcessor = tap
                    if let baseGainDB {
                        let preamp = LoudnessStore.shared.preampDB
                        MusicDebug.log("响度：《\(media.displayTitle)》基础 \(String(format: "%+.1f", baseGainDB)) dB，"
                                        + "整体 \(String(format: "%+.1f", preamp)) dB（实时）")
                    }
                }

                let mix = AVMutableAudioMix()
                mix.inputParameters = [params]
                playerItem.audioMix = mix
            } catch {
                MusicDebug.log("音频混合：取音轨失败 \(error.localizedDescription)，这首按原声放")
            }
        }
    }

    /// 要挂 mix 的条目必须还在「当前」或「已排好的下一首」里，否则异步回来时已经过期。
    private func isTrackedForMix(_ playerItem: AVPlayerItem) -> Bool {
        if currentPlayerItem === playerItem { return true }
        if preparedNext?.playerItem === playerItem { return true }
        return false
    }

    // MARK: - 收听位置存档

    /// 上次放的是哪首。放在 UserDefaults 而不是资料库里：这是「播放器状态」，跟媒体文件本身无关。
    private static let lastIDKey = "playback.lastItemID"
    /// 每一首各自听到哪（条目 id → 秒数）。**按条目分开存**，不是只存一个位置：
    /// 切走再切回来要接着听，只存「最后一首」的话回来就从头了。
    private static let positionsKey = "playback.positions"
    /// 旧版本的单条存档键，只为了让升级那一刻不白丢位置，见 `migrateLegacySavePoint()`。
    private static let lastElapsedKey = "playback.lastElapsed"

    private var savedPositions: [String: Double] {
        get { UserDefaults.standard.dictionary(forKey: Self.positionsKey) as? [String: Double] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: Self.positionsKey) }
    }

    /// 这一首听到哪了（没听过返回 nil）。
    func savedPosition(for id: String) -> Double? { savedPositions[id] }

    /// 旧版本只存「单独一个位置」，升级后并进按条目存的表里，免得上次听到的地方白丢一次。
    /// 迁完立刻删掉旧键，所以只可能跑一次。
    private func migrateLegacySavePoint() {
        let defaults = UserDefaults.standard
        guard let legacyID = defaults.string(forKey: Self.lastIDKey),
              defaults.object(forKey: Self.lastElapsedKey) != nil else { return }
        let legacy = defaults.double(forKey: Self.lastElapsedKey)
        if legacy > 1 {
            var map = savedPositions
            map[legacyID] = legacy
            savedPositions = map
        }
        defaults.removeObject(forKey: Self.lastElapsedKey)
    }

    // MARK: - 冷启动续播

    /// 「当前没在放，直接开始」的唯一入口：冷启动（`RootView` 的 `.task`）、
    /// Siri「播放音乐」、主屏「随机播放」都走这里。
    ///
    /// 两种模式口径不同（用户明确选的）：
    /// - 随机：按「欠播优先」抽一首**从头放**，不接上次那首 —— 打开就有新鲜感。
    /// - 顺序：接着上次那首，并接上它听到的位置。
    ///
    /// 队列口径 = 整个资料库，这样起播之后「上一首/下一首」和手动点播一致。
    func startPlayback(from items: [MediaItem]) {
        // 已经有东西在播就别抢（比如后台恢复场景），空库也没什么可放的
        guard currentID == nil, !items.isEmpty else { return }
        if mode == .shuffle {
            playFreshShuffled(from: items)
        } else {
            resumeSavedTrack(from: items)
        }
    }

    /// 随机模式下的起播：整库按欠播优先排，第一首就是这次抽到的那首，**不接上次位置**。
    /// 上次那首的播放位置仍在存档里，之后手动点它照样接上（见 `restorePosition`）。
    private func playFreshShuffled(from items: [MediaItem]) {
        queue = items
        order = shuffledOrder(of: Array(items.indices))
        index = 0
        guard let first = currentItem else { return }
        MusicDebug.log("随机起播：《\(first.title)》从头开始（不接上次那首）")
        startCurrent(restoringPosition: false)
    }

    /// 顺序模式下的起播：接着上次那首。**只在冷启动/无在播时调**，切回前台不要调 ——
    /// 从后台回来时音频本来就在放，再调一次会把正在听的那首打断。
    private func resumeSavedTrack(from items: [MediaItem]) {
        // 这里只读「上次放的是哪首」；「听到哪」由 `startCurrent` 里的 `restorePosition` 统一负责。
        // 不在这里自己 seek —— 两处都 seek 会互相打架，而且那时候 `duration` 还没加载出来。
        let savedID = UserDefaults.standard.string(forKey: Self.lastIDKey)
        // 上次那首被删了就退回第一首：用户要的是「打开就有声」，不是「精确回到某首」
        let start = savedID.flatMap { id in items.firstIndex { $0.id == id } } ?? 0

        MusicDebug.log(savedID != nil && items[start].id == savedID
            ? "冷启动续播：接上次那首《\(items[start].title)》"
            : "冷启动续播：没有存档（或那首已被删），从第一首《\(items[start].title)》开始")
        play(items: items, startIndex: start)
    }

    /// 记下当前这首听到哪了。不逐帧写盘：切歌、暂停、进后台，以及播放中每 5 秒兜底一次。
    func savePosition() {
        guard let id = currentID, !isScrubbing else { return }
        // 试听期间不存档：试听是「借这首放一小段」，用户并没有真的听到这儿。
        // 存了的话下次续播会接到试听的那 3 秒上（试听结尾时就是那个结尾点），
        // 而试听结束本来就会把位置还原回 `origin`。
        guard previewRange == nil else { return }
        var map = savedPositions
        // 停在片尾就记 0：否则下次切回来一进去就是「已经放完」，直接跳下一首。
        // ⚠️ 「片尾」的判据是 `effectiveEnd`，不是 `duration` —— 设了跳过结尾的曲子
        // 会停在 `duration - 结尾秒数`，那一刻离真实末尾还差好几秒，
        // 用 `duration` 判的话会把「已播完」的位置原样存下来。
        let end = effectiveEnd > 0 ? effectiveEnd : duration
        let position = (end > 0 && elapsed >= end - 1) ? 0 : max(0, elapsed)
        map[id] = position
        savedPositions = map
        UserDefaults.standard.set(id, forKey: Self.lastIDKey)
        MusicDebug.log("存档《\(currentTitle)》：\(Int(position))s / \(Int(duration))s")
    }

    func next() {
        guard hasNext else { return }
        index += 1
        startCurrent(restoringPosition: true)
    }

    func previous() {
        // 音乐 App 的习惯：播放 3 秒内按上一首才真的切歌，否则回到开头
        if elapsed > 3, currentID != nil {
            seek(toSeconds: 0)
            return
        }
        guard hasPrevious else {
            seek(toSeconds: 0)
            return
        }
        index -= 1
        startCurrent(restoringPosition: true)
    }

    /// 播放页上滑手势：队尾继续上滑时绕回队首。
    func nextLooping() {
        guard !order.isEmpty else { return }
        index = hasNext ? index + 1 : 0
        startCurrent(restoringPosition: true)
    }

    /// 播放页下滑手势：不做 3 秒回开头，队首继续下滑时绕回队尾。
    func previousLooping() {
        guard !order.isEmpty else { return }
        index = hasPrevious ? index - 1 : order.count - 1
        startCurrent(restoringPosition: true)
    }

    /// - Parameter restoringPosition: 换成这一首后要不要接上它上次听到的地方。
    ///   手动切歌要接（「切走再切回来不用重听」）；**放完自动跳下一首要传 false** ——
    ///   一首歌唱完了自然想听下一首的开头，这时候把下一首拉到二十分钟处是惊吓不是贴心。
    /// - Parameter countAsPlay: 要不要记进「被随机到过」的账本。只有试听传 false。
    private func startCurrent(restoringPosition: Bool, countAsPlay: Bool = true, preparesNext: Bool = true) {
        guard let item = currentItem else { return }

        // 存档「正要离开的那首」，必须在 `currentID` 被改写**之前**：
        // 位置是挂在 currentID 上的，换掉之后就再也取不到了。
        savePosition()

        // 换歌就丢掉试听状态 —— 这里是「当前这首"变成别的"」的唯一入口，
        // 放在这儿就不必在 next/previous/自动切歌/手动点歌各处各防一次。
        // 不清的话 `activeEnd` 还锁在上一段的区间结尾上，新这首会被那个数字管着
        // （进度条画错、到头就切歌），`finishAtTrim` 也会把它的自然结束当成试听收尾。
        // `preview()` 是在 `play()` **之后**才挂上区间的，所以这里清不会误伤它。
        previewRange = nil

        // 手动切歌走重建队列的路：清掉上一轮预载的下一首，AVQueuePlayer 只留当前这一条。
        clearPreparedNext()
        if let old = currentPlayerItem {
            mixTokens.removeValue(forKey: ObjectIdentifier(old))
        }
        player.removeAllItems()
        lastHandoffWasSeamless = false

        let fileURL = fileResolver(item)
        let asset = AVURLAsset(url: fileURL)
        let playerItem = AVPlayerItem(asset: asset)
        player.insert(playerItem, after: nil)
        currentPlayerItem = playerItem
        refreshAudioMix(on: playerItem, asset: asset, media: item, fileURL: fileURL)
        // 老条目还没测过就后台补测；下一次播放就会带上增益。
        Task { await LoudnessStore.shared.analyzeIfNeeded(id: item.id, url: fileURL) }
        currentID = item.id
        // 「被随机到过」的唯一记账点：点播、下一首、上一首、自动续播都走这里，
        // 所以跳过也算（口径见 `PlaybackStatsStore`）。
        if countAsPlay { PlaybackStatsStore.shared.recordStart(for: item.id) }
        currentTitle = item.displayTitle
        elapsed = 0
        duration = item.durationSec ?? 0
        Task {
            guard currentID == item.id else { return }
            await lyrics.load(item)
        }
        artwork = artworkLoader(item).flatMap { UIImage(contentsOfFile: $0.path) }
        currentKind = item.kind
        showsVideo = item.kind.hasPicture
        player.play()
        isPlaying = true
        updateNowPlaying()
        syncLiveActivity()
        PlayIntentLog.write("start playing \(item.displayTitle)")
        MediaIntentDonation.donatePlayback(of: item)
        if restoringPosition { restorePosition(for: item) } else { applyIntroSkip(for: item) }
        updateForwardPlaybackEndTime()
        // 提前把下一首建好、挂好音效/响度并插入队列，结尾处由 AVQueuePlayer 无缝接上。
        if preparesNext { prepareNextAndEnqueue() }
    }

    /// 跳到这首设好的起点（「跳过前奏」）。没设过就什么都不做。
    ///
    /// ⚠️ 只在**从头放**的时候调（`restoringPosition == false`）。两个机制会打架：
    /// 「续播」是「上次听到哪」，「跳过前奏」是「这首该从哪起」——
    /// 如果续播点（比如 1:30）比前奏起点（比如 0:12）更靠后，再跳回 0:12 是把用户往回拽；
    /// 反过来续播点还在前奏里（0:05）就该跳到 0:12。所以**取两者更靠后的那个**
    /// （这条路径由 `restorePosition` 负责，见那里）。
    ///
    /// 真机上「自动跳下一首」走的就是 `restoringPosition == false` 这条，
    /// 所以放完一首接下一首时前奏照样会被跳过 —— 这正是用户要的。
    private func applyIntroSkip(for item: MediaItem) {
        let skip = IntroSkip.shared.start(for: item.id)
        guard skip > 0 else { return }
        // 起点比整首还长当没设（`IntroSkip` 里已经挡了 6 小时以上的脏值，
        // 这里防的是「时长很短的歌设了一个较大的起点」这种合理但会跳过头的组合）
        if duration > 0, skip >= duration - 1 { return }
        // ⚠️ `duration` 是 `item.durationSec`（索引里记的），**可能为 nil/0**：
        // 那就落到一个「还没落到」的位置 —— 跟 `restorePosition` 同一个坑。
        // `seekDirectly` 用的正是「AVPlayer 会挂起这个 seek、等条目就绪后自己执行」，
        // 所以这里不需要等时长加载完，直接落即可。
        seekDirectly(toSeconds: skip)
        MusicDebug.log("跳过前奏：《\(item.title)》从 \(Int(skip))s 起（省掉开头 \(Int(skip))s）")
    }

    /// 接上这一首上次听到的地方。门槛 1 秒：比这更短说明上次基本没听，从头放更符合直觉。
    private func restorePosition(for item: MediaItem) {
        // ⚠️ 起点要跟「跳过前奏」**取更靠后的那个**：续播点可能落在前奏里
        // （上次听了 5 秒就退出，而前奏起点是 12 秒），那时该往前跳到 12 秒，
        // 而不是从 5 秒接着听前奏。反过来续播点已经过了前奏（1:30）就别往回拽。
        let skip = IntroSkip.shared.start(for: item.id)
        var saved = savedPositions[item.id] ?? 0
        // 存档时停在片尾本来就记 0（见 `savePosition`），这里是防旧数据的第二道闸
        let total = item.durationSec ?? 0
        if total > 0, saved >= total - 1 { saved = 0 }

        let target = max(saved, skip)
        guard target > 1 else { return }
        // 夹到 `endTrim`：设了跳过结尾的曲子，存档点有可能落在剪掉的那一段里
        // （用户上一次拖到过末尾）。不夹的话这次会先落在那里，再被自动切歌。
        let end = IntroSkip.shared.endTrim(for: item.id)
        let ceiling = total > 0 && end > 0 && end < total - 1 ? total - end : target
        seekDirectly(toSeconds: min(target, max(ceiling, target)))
        if skip > saved {
            MusicDebug.log("跳过前奏：《\(item.title)》从 \(Int(skip))s 起（续播点 \(Int(saved))s 还在前奏里）")
        } else {
            MusicDebug.log("切歌续播：《\(item.title)》从 \(Int(saved))s 接上")
        }
    }

    /// 当前这首设的跳过起点（没设过返回 0）。
    var currentIntroSkip: Double {
        IntroSkip.shared.start(for: currentID)
    }

    /// 把「当前位置」设成这首的跳过起点 —— 这就是「听到开唱了，点一下」那个动作。
    /// 立刻生效（当前这首正在放，不重放），下次再放这首就从这里起。
    func markIntroEndHere() {
        guard let id = currentID, elapsed > 0 else { return }
        IntroSkip.shared.setStart(elapsed, for: id)
        MusicDebug.log("设跳过前奏：《\(currentTitle)》起点 \(Int(elapsed))s")
    }

    /// 把这位置设成「跳过结尾」的提前量 —— 即「从这里开始就不要了」。
    /// 用时长减去当前位置得到提前量，存的是提前量而不是绝对秒数：
    /// 同一个文件重下、或时长有微小差异时，从末尾倒数的口径仍然成立。
    func markEndTrimHere() {
        guard let id = currentID, duration > 0, elapsed > 0 else { return }
        IntroSkip.shared.setEndTrim(duration - elapsed, for: id)
        updateForwardPlaybackEndTime()
        MusicDebug.log("设跳过结尾：《\(currentTitle)》从 \(Int(elapsed))s 起不要（末尾省 \(Int(duration - elapsed))s）")
    }

    /// 取消这首的跳过开头。
    func clearIntroSkip() {
        guard let id = currentID else { return }
        IntroSkip.shared.setStart(0, for: id)
        MusicDebug.log("取消跳过前奏：《\(currentTitle)》")
    }

    /// 到了 `activeEnd` 之后的收尾。**三种情形全在这里判**（试听 / 有下一首 / 最后一首）——
/// 判据只有一处，别在调用点再分叉一次。
///
/// 为什么需要它：`elapsed` 会一路涨到 `activeEnd`，到了之后这个条件每 0.5 秒都成立。
/// 不在这里收掉就变成空转（而且每次都打日志）。
private func finishAtTrim() {
        // ⚠️ 试听结束**绝不能当成「这首放完了」**：那会切到下一首。
        // 用户点的是「试听一下开头/结尾这几秒」，不是「这首听完了，下一首吧」——
        // 试听一结束就被扔到别的歌上，比不放还糟。这里只收掉试听、回原位。
        // ⚠️ 这条必须排在 `hasNext` **前面**，而且调用点不能提前判 `hasNext`
        // （踩过：`hasNext` 为真时直接切歌，这条保护根本走不到）。
        if previewRange != nil {
            endPreview()
            return
        }
        if hasNext {
            index += 1
            startCurrent(restoringPosition: false)
            return
        }
        // 最后一首：停在 activeEnd，标记为「放完了」
        MusicDebug.log("跳过结尾：《\(currentTitle)》在第 \(Int(effectiveEnd))s 结束（末尾省掉 \(Int(IntroSkip.shared.endTrim(for: currentID)))s）")
        player.pause()
    }

    // MARK: - 无缝连歌（AVQueuePlayer 提前预载下一首）

    /// 下一首（按当前顺序），没有就是 nil。
    private var upcomingItem: MediaItem? {
        let nextIndex = index + 1
        guard order.indices.contains(nextIndex) else { return nil }
        let qi = order[nextIndex]
        guard queue.indices.contains(qi) else { return nil }
        return queue[qi]
    }

    /// 提前建好下一首的 AVPlayerItem、挂好音效/响度，插到当前条目之后。
    /// AVQueuePlayer 会在当前条目结束（自然结尾或 forwardPlaybackEndTime）时自己接上。
    private func prepareNextAndEnqueue() {
        guard previewRange == nil, let next = upcomingItem else {
            clearPreparedNext()
            return
        }
        let fileURL = fileResolver(next)
        if let existing = preparedNext,
           existing.media.id == next.id,
           existing.fileURL == fileURL,
           player.items().contains(where: { $0 === existing.playerItem }) {
            return
        }

        clearPreparedNext()
        let asset = AVURLAsset(url: fileURL)
        let playerItem = AVPlayerItem(asset: asset)
        let prepared = PreparedNext(media: next, asset: asset, playerItem: playerItem, fileURL: fileURL)
        preparedNext = prepared
        refreshAudioMix(on: playerItem, asset: asset, media: next, fileURL: fileURL)
        // 没测过响度的老条目：测完立刻补一次 mix，尽量赶在它真正开始前带上增益。
        Task { [weak self] in
            await LoudnessStore.shared.analyzeIfNeeded(id: next.id, url: fileURL)
            guard let self, self.preparedNext?.playerItem === playerItem else { return }
            self.refreshAudioMix(on: playerItem, asset: asset, media: next, fileURL: fileURL)
        }

        guard let current = currentPlayerItem, player.currentItem === current else { return }
        // 有下一首时不要在分界点等缓冲，否则又会多出一段停顿。
        player.automaticallyWaitsToMinimizeStalling = false
        if player.canInsert(playerItem, after: current) {
            player.insert(playerItem, after: current)
            MusicDebug.log("无缝预载：下一首《\(next.displayTitle)》已入队")
        } else {
            MusicDebug.log("无缝预载：队列暂时不接受《\(next.displayTitle)》")
        }
        updateForwardPlaybackEndTime(for: playerItem, media: next, duration: next.durationSec ?? 0)
    }

    private func clearPreparedNext() {
        guard let old = preparedNext else { return }
        preparedNext = nil
        mixTokens.removeValue(forKey: ObjectIdentifier(old.playerItem))
        if player.items().contains(where: { $0 === old.playerItem }) {
            player.remove(old.playerItem)
        }
    }

    /// 重排队列（切随机/顺序等）后，下一首变了：把预载的条目换掉。
    private func refreshUpcomingItem() {
        guard currentID != nil else { return }
        clearPreparedNext()
        if previewRange == nil { prepareNextAndEnqueue() }
    }

    /// 把「跳过结尾」落成 `AVPlayerItem.forwardPlaybackEndTime`：
    /// 到该结束的地方 AVQueuePlayer 会发 DidPlayToEnd 并自动接下一首，才是无缝的。
    private func updateForwardPlaybackEndTime(
        for playerItem: AVPlayerItem? = nil,
        media: MediaItem? = nil,
        duration knownDuration: Double? = nil
    ) {
        guard previewRange == nil else { return }
        let targetItem = playerItem ?? currentPlayerItem
        let targetMedia = media ?? currentItem
        guard let targetItem, let targetMedia else { return }
        let loaded = targetItem.duration.seconds
        let total = (loaded.isFinite && loaded > 0) ? loaded : (knownDuration ?? targetMedia.durationSec ?? 0)
        let trim = IntroSkip.shared.endTrim(for: targetMedia.id)
        let desired: CMTime
        if let seconds = PlaybackHandoff.forwardEndSeconds(duration: total, endTrim: trim) {
            desired = CMTime(seconds: seconds, preferredTimescale: 600)
        } else {
            desired = .invalid
        }
        if CMTimeCompare(targetItem.forwardPlaybackEndTime, desired) != 0 {
            targetItem.forwardPlaybackEndTime = desired
            if desired.isNumeric {
                MusicDebug.log("跳过结尾：《\(targetMedia.displayTitle)》在 \(Int(desired.seconds))s 结束")
            }
        }
    }

    /// 监听条目结束 + 队列自动切歌（KVO currentItem 兜住通知时序差异）。
    private func observeQueueHandoff() {
        itemEndObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let ended = note.object as? AVPlayerItem else { return }
            Task { @MainActor [weak self] in
                self?.handleItemDidPlayToEnd(ended)
            }
        }
        currentItemObservation = player.observe(\.currentItem, options: [.new]) { [weak self] player, _ in
            guard let item = player.currentItem else { return }
            Task { @MainActor [weak self] in
                guard let self,
                      let next = self.preparedNext,
                      item === next.playerItem,
                      item !== self.currentPlayerItem else { return }
                self.adoptPreloadedNext(next)
            }
        }
    }

    private func handleItemDidPlayToEnd(_ ended: AVPlayerItem) {
        guard ended === currentPlayerItem else { return }
        // 周期观察者是 0.5 秒一轮，最后这一格可能还没更新；到结尾就把 elapsed 对齐到终点，
        // 否则 savePosition 会把这首记成「快听完」而不是片尾（片尾按约定存 0）。
        let end = activeEnd
        if end > 0 { elapsed = end }
        let preloaded = preparedNext
        let preparedIsCurrent = preloaded.map { player.currentItem === $0.playerItem } ?? false
        let preparedIsQueued: Bool = {
            guard let preloaded else { return false }
            return player.items().contains(where: { $0 === preloaded.playerItem })
        }()
        let action = PlaybackHandoff.actionForItemEnd(
            previewing: previewRange != nil,
            hasNext: hasNext,
            preparedIsCurrent: preparedIsCurrent,
            preparedIsQueued: preparedIsQueued
        )
        switch action {
        case .endPreview:
            endPreview()
        case .adoptPreloaded:
            if let preloaded { adoptPreloadedNext(preloaded) }
        case .advanceThenAdopt:
            MusicDebug.log("无缝接歌：自动切歌没顶上，用 advanceToNextItem 兜底")
            player.advanceToNextItem()
            if let preloaded, player.currentItem === preloaded.playerItem {
                adoptPreloadedNext(preloaded)
            } else {
                lastHandoffWasSeamless = false
                index += 1
                startCurrent(restoringPosition: false)
            }
        case .manualNext:
            MusicDebug.log("无缝接歌：下一首没提前入队，退回手动切歌")
            lastHandoffWasSeamless = false
            index += 1
            startCurrent(restoringPosition: false)
        case .stopAtEnd:
            savePosition()
            MusicDebug.log("播放结束：《\(currentTitle)》")
            player.pause()
        }
    }

    /// AVQueuePlayer 已经自动切到预载的下一首：只接续状态，不重建 item（无缝的关键）。
    private func adoptPreloadedNext(_ next: PreparedNext) {
        // 预载之后队列如果被重排过，宁可退回手动切歌，也别把对不上的歌当成下一首。
        guard upcomingItem?.id == next.media.id else {
            MusicDebug.log("无缝接歌：预载的下一首跟当前队列对不上，退回手动切歌")
            lastHandoffWasSeamless = false
            index += 1
            startCurrent(restoringPosition: false)
            return
        }
        let finished = currentPlayerItem
        let oldEnd = effectiveEnd
        if oldEnd > 0 { elapsed = max(elapsed, oldEnd) }
        savePosition()
        if let finished { mixTokens.removeValue(forKey: ObjectIdentifier(finished)) }
        preparedNext = nil
        previewRange = nil
        lastHandoffWasSeamless = true

        index += 1
        currentPlayerItem = next.playerItem
        let item = next.media
        currentID = item.id
        PlaybackStatsStore.shared.recordStart(for: item.id)
        currentTitle = item.displayTitle
        elapsed = 0
        duration = item.durationSec ?? 0
        Task {
            guard currentID == item.id else { return }
            await lyrics.load(item)
        }
        artwork = artworkLoader(item).flatMap { UIImage(contentsOfFile: $0.path) }
        currentKind = item.kind
        showsVideo = item.kind.hasPicture
        isPlaying = true
        player.play()
        updateNowPlaying()
        syncLiveActivity()
        PlayIntentLog.write("start playing \(item.displayTitle)")
        MediaIntentDonation.donatePlayback(of: item)
        applyIntroSkip(for: item)
        updateForwardPlaybackEndTime()
        prepareNextAndEnqueue()
        MusicDebug.log("无缝接歌：《\(item.displayTitle)》（队列自动接上）")
    }

    // MARK: - 试听（「跳过开头/结尾」编辑框里用）

    /// 按**还没保存**的数字试听 `[from, to]`：跳到这首、放这一段、到点自己停。
    ///
    /// 能直接把区间盖在主播放器上，是因为它本来就有一条完整的播放链路
    /// （AVPlayer、锁屏、动画封面都在上面），试听要的正是「跟真放一样，只是区间不同」。
    /// 另开一路 AVPlayer 反而要再养一套这些东西，还要处理「两路声音谁说了算」。
    ///
    /// ⚠️ 换一首试听时**不还原回原来那首**。用户是从编辑框里点进来的，
    /// 意图就是「听这首改完什么样」—— 试听一结束把他扔回上一首，
    /// 那他想接着听这首还得再点一次，比不放还烦。这里就停在这首上。
    /// 同一首上试听则相反：要还回原位，因为那次点击完全没打算换歌。
    func preview(item: MediaItem, from: Double, to: Double, using items: [MediaItem]) {
        guard to > from else { return }
        let sameTrack = currentID == item.id

        // 已经在这首上试听：只换区间，**不要重头再来**，也别把 `origin` 覆盖成
        // 当前（已经被前一次试听拖走的）位置。否则连点几次试听，`origin` 会一路
        // 漂到试听区间里去，结束时「回到原位」就回不去了。
        if var existing = previewRange, sameTrack {
            existing = PreviewRange(from: from, to: to,
                                    origin: existing.origin,
                                    wasPlaying: existing.wasPlaying)
            previewRange = existing
            // 试听区间由 `activeEnd` + 周期观察者收尾；先摘掉存盘的「跳过结尾」终点。
            player.currentItem?.forwardPlaybackEndTime = .invalid
            seekDirectly(toSeconds: from)
            if !isPlaying { play() }
            MusicDebug.log("试听（改区间）：《\(item.title)》\(Self.format(from)) → \(Self.format(to))")
            return
        }

        // 同一首：记下原位。换一首：没有原位可回。
        let origin: Double? = sameTrack ? elapsed : nil
        let wasPlaying = sameTrack && isPlaying
        endPreview()

        let queueIndex = items.firstIndex { $0.id == item.id } ?? 0
        playForPreview(items: items, startIndex: queueIndex)
        // ⚠️ 顺序在播放**之后**：`playForPreview` 会走 `startCurrent`，那里按存档设置 seek
        // （跳过开头/结尾、续播位置）。先设试听区间的话那一步还得再判一次；
        // 放在后面，接着自己的 seek 就一步到位、也不会闪一下旧的位置。
        previewRange = PreviewRange(from: from, to: to, origin: origin, wasPlaying: wasPlaying)
        // 试听区间可能落在存盘的「跳过结尾」之后，先把那个终点摘掉，
        // 否则 AVQueuePlayer 会在旧终点处提前结束。
        player.currentItem?.forwardPlaybackEndTime = .invalid
        seekDirectly(toSeconds: from)
        // 起播失败（比如这首正好被删了）也别把试听状态留在那儿
        guard currentID == item.id else {
            previewRange = nil
            updateForwardPlaybackEndTime()
            return
        }
        MusicDebug.log("试听：《\(item.title)》\(Self.format(from)) → \(Self.format(to))"
                        + "（\(sameTrack ? "同一首，原位 \(Int(origin ?? 0))s" : "换了首歌，不还原")）")
    }

    /// 结束试听。同一首上试听就回到原位；换了一首就停在这首上（理由见 `preview`）。
    func endPreview() {
        guard let p = previewRange else { return }
        previewRange = nil
        defer {
            // 试听时摘掉的「跳过结尾」终点要恢复；必须在 seek 回原位之后，
            // 不然播放头还在试听区间里时设终点会被立刻判定为结束。
            updateForwardPlaybackEndTime()
            prepareNextAndEnqueue()
        }
        guard let origin = p.origin else {
            // 换歌试听：不换回原曲，但**回到这首的开头**再停。
            // 不能把播放头留在试听区间的结尾点上 —— 用户再点一次试听时，
            // 那时的「原位」就取成这个结尾点，试听结束会被丢在曲子末尾，
            // 看着像"跳到这里就停了"，很怪。回到 0:00 是唯一稳定的落点。
            seekDirectly(toSeconds: 0)
            pause()
            MusicDebug.log("试听结束：《\(currentTitle)》停在这首开头（未换回原曲）")
            return
        }
        seekDirectly(toSeconds: origin)
        if p.wasPlaying {
            // 自然到点时可能已经停在结尾；恢复原位后要接着放。
            if player.timeControlStatus != .playing { player.play() }
        } else {
            pause()
        }
        MusicDebug.log("试听结束：《\(currentTitle)》回到 \(Int(origin))s")
    }

    // MARK: - 真机自检（`D2M_*` 环境变量触发）

    /// 调试用：`D2M_JUMP_DEMO=1` 时自动「听 6 秒 → 下一首 → 再 6 秒 → 切回来」。
    /// 手机没法从命令行点按钮，「切走再切回来接上位置」这条路径在真机上就没法验，
    /// 只能让代码自己走一遍、把结论打进日志。链路（存档 → 切歌 → 接位置）全走真实实现，不造假数据。
    func runJumpDemoIfRequested() async {
        guard ProcessInfo.processInfo.environment["D2M_JUMP_DEMO"] == "1" else { return }
        guard currentID != nil else {
            MusicDebug.log("跳转演示：没有在放的东西，跳过")
            return
        }
        try? await Task.sleep(for: .seconds(6))
        MusicDebug.log("跳转演示：切下一首")
        next()
        try? await Task.sleep(for: .seconds(6))
        MusicDebug.log("跳转演示：切回上一首（应该接上刚才离开的位置）")
        // 不走 `previous()`：那里有「播放 3 秒内按上一首才真切歌」的规矩，
        // 而这里已经听了 6 秒，会被它当成「回到本首开头」而不是切回去。
        guard hasPrevious else { return }
        index -= 1
        startCurrent(restoringPosition: true)
    }

    /// 调试用：`D2M_MODE_DEMO=1` 时把两种播放模式各走一遍，把「下一首到底跳到哪」
    /// 打进日志。真机上点不了那枚按钮（没法从命令行敲 UI），所以让代码自己走真实链路
    /// （`setMode` → `next`），不造假数据。
    ///
    /// 判据：顺序模式下第 N 首的下一首必须是第 N+1 首；随机模式下连切若干首
    /// 不该出现重复（洗完一轮才重复），而且**起点那首必须真的在放**。
    func runModeDemoIfRequested() async {
        guard ProcessInfo.processInfo.environment["D2M_MODE_DEMO"] == "1" else { return }
        guard !queue.isEmpty else {
            MusicDebug.log("模式演示：队列为空，跳过")
            return
        }
        func report(_ tag: String) {
            // 只打**顺序号**不打歌名：名字里带括号和中文，读日志时反而看不清是不是同一首。
            let seq = order.enumerated().map { $0.offset == index ? "[\($0.element)]" : "\($0.element)" }
            MusicDebug.log("模式演示 \(tag)：模式=\(mode.label) 位置=\(index)/\(order.count) 排列=\(seq.joined(separator: ",")) 在放《\(currentTitle)》")
        }
        report("起点")

        setMode(.sequence)
        report("切到顺序")

        // 顺序模式连切 3 首，应当规规矩矩往后走
        for i in 1...3 {
            guard hasNext else { MusicDebug.log("模式演示：顺序模式已到队尾，停"); break }
            next()
            MusicDebug.log("模式演示 顺序第\(i)次下一首 → 《\(currentTitle)》")
        }

        setMode(.shuffle)
        report("切到随机")

        // 随机模式连切，检查一轮内不重复
        var seen: [String] = [currentID ?? "?"]
        for _ in 1...min(8, max(1, order.count - 1)) {
            guard hasNext else { break }
            next()
            let id = currentID ?? "?"
            if seen.contains(id) {
                MusicDebug.log("模式演示 ⚠️ 随机一轮内出现重复：\(seen.count) 次后撞上同一首")
            }
            seen.append(id)
        }
        MusicDebug.log("模式演示 随机连切 \(seen.count - 1) 首，去重后 \(Set(seen).count) 首（相等=没重复）")

        setMode(.sequence)
        report("切回顺序")
    }

    /// 调试用：`D2M_PREVIEW_DEMO=1` 时走一遍「试听」这条真实链路。
    ///
    /// 这条链路最要紧的两条不变量，恰恰是命令行点不到 UI 就验不了的：
    /// 1. **试听区间压过存档设置** —— 编辑框里填的还没保存，试听必须先认填的那个；
    /// 2. **试听到点不能当成「这首放完了」** —— 那会切下一首，用户点的是试听，
    ///    结果被扔到别的歌上。收尾必须是「停在这首」。
    func runPreviewDemoIfRequested() async {
        guard ProcessInfo.processInfo.environment["D2M_PREVIEW_DEMO"] == "1" else { return }
        guard queue.count >= 2 else {
            MusicDebug.log("试听演示：队列不足 2 首，跳过")
            return
        }
        // 拿第二首试听：它会顺带验「试听会把播放切到这首」。
        let target = queue[1]

        setMode(.sequence)
        play(items: queue, startIndex: 0)
        try? await Task.sleep(for: .seconds(2))
        let beforeID = currentID
        let beforeElapsed = elapsed

        // 区间取开头 4 秒 → 第 7 秒。够短，能等到它自然收尾。
        let from = min(4.0, max(0, duration - 1))
        let to = max(from + 3, from + 1)
        preview(item: target, from: from, to: to, using: queue)
        MusicDebug.log("试听演示 起播：《\(currentTitle)》elapsed=\(Int(elapsed))s 区间=\(Int(from))→\(Int(to))s"
                        + " activeEnd=\(Int(activeEnd))s 在放=\(isPlaying) 试听中=\(isPreviewing)")

        // 等这一段放完 + 2 秒余量（周期观察者是 0.5 秒一轮）
        try? await Task.sleep(for: .seconds(max(1, to - from) + 3))

        // 判据给成**明白的是/否**，别只打事实让读日志的人自己比对 ——
        // 这条正是最容易错的地方，错了要一眼看出来。
        let stayed = currentID == target.id
        let ended = !isPreviewing
        MusicDebug.log("试听演示 收尾：还在《\(currentTitle)》上=\(stayed)"
                        + " 试听已结束=\(ended) elapsed=\(Int(elapsed))s")
        if stayed, ended {
            MusicDebug.log("试听演示 ✅ 通过：到点自己停了，没被切到下一首")
        } else if !stayed {
            MusicDebug.log("试听演示 ❌ 失败：试听到点被切到了《\(currentTitle)》（应当停在试听那首）")
        } else {
            MusicDebug.log("试听演示 ❌ 失败：试听状态没在到点时收掉（isPreviewing 仍为 true）")
        }
        MusicDebug.log("试听演示 比对：试听前在《\(beforeID ?? "nil")》第 \(Int(beforeElapsed))s；"
                        + "现在 currentID=\(currentID ?? "nil")")
    }

    /// 调试用：`D2M_GAPLESS_DEMO=1` 把当前这首跳到快结束，等 AVQueuePlayer 自动接下一首。
    /// 验的是「下一首提前入队 → 自然结尾自动接上 → 状态跟着换」这条真实链路。
    func runGaplessDemoIfRequested() async {
        guard ProcessInfo.processInfo.environment["D2M_GAPLESS_DEMO"] == "1" else { return }
        guard queue.count >= 2 else {
            MusicDebug.log("无缝演示：队列不足 2 首，跳过")
            return
        }
        if currentID == nil { play(items: queue, startIndex: 0) }
        try? await Task.sleep(for: .seconds(2))
        guard let beforeID = currentID, hasNext else {
            MusicDebug.log("无缝演示：没有下一首，跳过")
            return
        }
        let total = activeEnd > 0 ? activeEnd : (duration > 0 ? duration : (currentItem?.durationSec ?? 0))
        guard total > 2 else {
            MusicDebug.log("无缝演示：当前时长不足 2 秒，跳过")
            return
        }
        let target = max(0, total - 2.0)
        MusicDebug.log("无缝演示：在《\(currentTitle)》跳到 \(String(format: "%.1f", target))s"
                        + "（total≈\(String(format: "%.1f", total))s），下一首预载=\(preparedNext != nil ? "有" : "无")")
        seekDirectly(toSeconds: target)
        try? await Task.sleep(for: .seconds(6))
        let changed = currentID != beforeID
        let seamless = lastHandoffWasSeamless
        MusicDebug.log("无缝演示 收尾：换歌=\(changed ? "是" : "否") 无缝接上=\(seamless ? "是" : "否")"
                        + " 现在=《\(currentTitle)》")
        if changed, seamless {
            MusicDebug.log("无缝演示 ✅ 通过：结尾自动接下一首，没重建 item")
        } else {
            MusicDebug.log("无缝演示 ❌ 失败：\(changed ? "切歌走了手动重建路径" : "到结尾没有自动切下一首")")
        }
    }

    /// 调试用：`D2M_PREAMP_DEMO=1` 在播放中实时改 preamp，验证不会暂停播放。
    /// 走的就是滑杆的同一条实时增益路径（`LivePreamp`），不重建 audioMix/tap。
    func runPreampDemoIfRequested() async {
        guard ProcessInfo.processInfo.environment["D2M_PREAMP_DEMO"] == "1" else { return }
        guard currentID != nil else {
            MusicDebug.log("整体音量演示：没有在放的东西，跳过")
            return
        }
        try? await Task.sleep(for: .seconds(2))
        let before = player.timeControlStatus == .playing
        LivePreamp.shared.setDB(3.0)
        try? await Task.sleep(for: .seconds(1.5))
        let after = player.timeControlStatus == .playing
        LivePreamp.shared.setDB(LoudnessStore.shared.isEnabled ? LoudnessStore.shared.preampDB : 0)
        MusicDebug.log("整体音量演示：实时改 +3 dB 前在放=\(before ? "是" : "否")，改后在放=\(after ? "是" : "否")")
        if before, after {
            MusicDebug.log("整体音量演示 ✅ 通过：滑杆通路不暂停播放")
        } else {
            MusicDebug.log("整体音量演示 ❌ 失败：改增益时播放状态变了")
        }
    }

    func toggle() {
        guard currentID != nil else { return }
        // 以播放器的真实状态为准，不看界面上的图标
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            // 试听或暂停期间可能还没把下一首排上；开始播之前补一次预载。
            if previewRange == nil { prepareNextAndEnqueue() }
            player.play()
        }
    }

    /// 暂停。给「跳过开头/结尾」编辑框里的试听用：试听期间不能让两边同时出声。
    func pause() {
        guard player.timeControlStatus == .playing else { return }
        toggle()
    }

    /// 继续放。跟 `pause()` 配对，是试听结束后还原「刚才本来就在放」的状态。
    func play() {
        guard currentID != nil, player.timeControlStatus != .playing else { return }
        toggle()
    }

    /// 直接落到 AVPlayer（进度条松手、遥控快进快退都走这里）。
    /// 三处都不能省：
    /// 1. `elapsed` 乐观更新 —— `player.seek` 是异步的，不等它回来就写，
    ///    否则周期观察者下一次回写的是**旧**位置，进度条松手就弹回去。
    /// 2. `toleranceBefore/After: .zero` —— 默认容差是 `.positiveInfinity`，语义上是「就近落点」（视频可能落到关键帧）。
    ///    实测本机这些 mp3/mp4 默认容差也精确落点，所以它**不是**「拖不动」的原因；
    ///    零容差只是把落点钉死、手感可预期，代价实测可忽略（2 小时 MP3 单次 seek ~0ms）。
    /// 3. 立刻 `updateNowPlaying()` —— 锁屏/控制中心的进度要跟着走，不然得等 0.5s。
    func seek(to ratio: Double) {
        // 分母用 `activeEnd` —— 跟 `progress` 是同一个刻度。用 `duration` 的话，
        // 设了跳过结尾（比如提前 12 秒）进度条拖到最右会落到真实末尾，
        // 也就是**跳进那段本该剪掉的部分**，然后立刻被切歌。
        let end = activeEnd
        guard end > 0 else { return }
        let target = CMTime(seconds: end * min(max(ratio, 0), 1), preferredTimescale: 600)
        elapsed = target.seconds
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    /// 按绝对秒数跳（锁屏进度条、遥控命令用）。
    /// 也夹到 `activeEnd`：锁屏上拖到最右同样是「落到该结束的地方」，不是真实末尾。
    func seek(toSeconds seconds: Double) {
        let end = activeEnd
        guard end > 0 else { return }
        seek(to: min(seconds, end) / end)
    }

    /// 直接落一个绝对秒数，不经过 `progress`。
    /// 续播要用它：那一刻 `duration` 可能还是 0（`MediaItem.durationSec` 是可选的，
    /// 真实时长要等 AVPlayerItem 加载完才知道），走 `seek(toSeconds:)` 会因为 `duration == 0` 直接返回、落不下去。
    /// AVPlayer 会把这个 seek 挂起，等条目就绪后自己执行。
    private func seekDirectly(toSeconds seconds: Double) {
        let target = CMTime(seconds: max(0, seconds), preferredTimescale: 600)
        elapsed = target.seconds
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
        updateNowPlaying()
    }

    // MARK: - 拖动进度条

    // 歌词独立读取播放时钟，不提高全局进度、锁屏或灵动岛的更新频率。
    func lyricProgress(line: LyricLine, delay: Double) -> Double {
        let time = lyricClock
        let elapsed = time - line.time - delay
        guard line.estimated == true, !isScrubbing, elapsed > 0, let item = player.currentItem,
              let rhythm = mixTokens[ObjectIdentifier(item)] else { return elapsed }
        return elapsed + min(elapsed * 0.5, rhythm.advance(at: time))
    }

    var lyricClock: Double {
        guard !isScrubbing else { return elapsed }
        let time = player.currentTime().seconds
        return time.isFinite ? time : elapsed
    }

    /// 拖动期间为 true，进度由手指决定。
    private var isScrubbing = false

    /// 上次写续播存档的时间，用来把播放中的兜底存档节流到 5 秒一次。
    private var lastSavedAt = Date.distantPast

    /// 手指按住进度条。
    func beginScrubbing() {
        guard duration > 0 else { return }
        isScrubbing = true
    }

    /// 手指移动：只改界面（进度条 + 时间标签），不碰 AVPlayer。
    /// 逐帧 seek 会把播放器打成一串互相取消的请求，也没必要 —— 松手一次落到位。
    func scrub(to ratio: Double) {
        let end = activeEnd
        guard end > 0 else { return }
        // 刻度跟 `seek(to:)` 一致（都用 `activeEnd`），否则松手那一下会跳。
        elapsed = end * min(max(ratio, 0), 1)
    }

    /// 松手：落到真实位置。
    func endScrubbing() {
        guard isScrubbing else { return }
        isScrubbing = false
        seek(to: progress)
    }

    func stop() {
        // 试听状态一并清掉：播放器都要停了，没有"这一段"可言了
        previewRange = nil
        player.pause()
        clearPreparedNext()
        player.removeAllItems()
        currentPlayerItem = nil
        mixTokens.removeAll()
        queue = []
        order = []
        index = 0
        isPlaying = false
        currentID = nil
        currentTitle = ""
        currentKind = .video
        artwork = nil
        elapsed = 0
        duration = 0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        NowPlayingBridge.clear()
        PlaybackLiveActivityController.shared.end()
    }

    // MARK: - 内部

    private func configureSession() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
    }

    /// 另一个 App 抢走音频时，系统会打断当前会话。此时 Music 的灵动岛要收起，
    /// 避免和对方的 Now Playing 抢位置；打断结束、Music 重新成为播放源时再恢复。
    private func observeAudioSession() {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()

        audioSessionObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            Task { @MainActor in
                guard let self else { return }
                switch type {
                case .began:
                    self.hideLiveActivity()
                case .ended:
                    self.refreshLiveActivity()
                @unknown default:
                    break
                }
            }
        })

        audioSessionObservers.append(center.addObserver(
            forName: AVAudioSession.silenceSecondaryAudioHintNotification,
            object: session,
            queue: .main
        ) { [weak self] notification in
            guard let raw = notification.userInfo?[AVAudioSessionSilenceSecondaryAudioHintTypeKey] as? UInt,
                  let type = AVAudioSession.SilenceSecondaryAudioHintType(rawValue: raw) else { return }
            Task { @MainActor in
                guard let self else { return }
                if type == .begin {
                    self.hideLiveActivity()
                } else {
                    self.refreshLiveActivity()
                }
            }
        })
    }

    private func addTimeObserver() {
        let interval = CMTime(seconds: 0.5, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self else { return }
                // 正在拖进度条：这一轮的位置由手指说了算，别回写（回写就把进度条拽回去了），
                // 也别在这里判「播完了」—— 拖到末尾不等于这首放完了。
                guard !self.isScrubbing else { return }
                // 无缝切歌那一瞬间 player.currentItem 已经是下一首、我们的元数据还没接上；
                // 这一轮交给 `observeQueueHandoff()` 的交接逻辑，别把新条目的 0 秒写到旧歌上。
                guard self.player.currentItem === self.currentPlayerItem else { return }
                self.elapsed = time.seconds.isFinite ? time.seconds : 0
                if let itemDuration = self.player.currentItem?.duration.seconds,
                   itemDuration.isFinite, itemDuration > 0 {
                    self.duration = itemDuration
                    self.updateForwardPlaybackEndTime()
                }
                // 播完自动下一首。**不接上次位置**（见 `startCurrent(restoringPosition:)`）：
                // 一首刚放完，下一首该从开头起，而不是跳到它上次被听到一半的地方。
                //
                // ⚠️ 判据用 `activeEnd` 而不是 `duration`：设了「跳过结尾」的歌
                // 该在 `activeEnd` 处就切走，而不是放到真实末尾（那正是用户要剪掉的部分）。
                // 试听时 `activeEnd` 就是试听区间的结尾点，所以试听到点会自己收尾。
                let end = self.activeEnd
                if self.isPlaying, end > 0, self.elapsed >= end - 0.25 {
                    // 有下一首且不是试听：不再在这里抢着换 item —— 下一首已提前入队，
                    // 交给 AVQueuePlayer 在结尾 / forwardPlaybackEndTime 处自动接上（无缝）。
                    // 只有试听（不能自动切歌）和最后一首仍由 `finishAtTrim()` 收尾。
                    if self.previewRange != nil || !self.hasNext {
                        self.finishAtTrim()
                    }
                }
                // 播放中兜底存档：进程被系统直接杀掉（没走到暂停/进后台）时靠它。
                // 不必每 0.5 秒都写盘，5 秒的粒度对这个用途足够。
                if Date().timeIntervalSince(self.lastSavedAt) > 5 {
                    self.lastSavedAt = Date()
                    self.savePosition()
                }
                self.updateNowPlaying()
            }
        }
    }

    private func observePlaybackStatus() {
        statusObservation = player.observe(\.timeControlStatus, options: [.new]) { [weak self] player, _ in
            Task { @MainActor in
                guard let self else { return }
                switch player.timeControlStatus {
                case .playing:
                    self.isPlaying = true
                case .paused:
                    self.isPlaying = false
                    // 暂停是最容易「一停就是几小时、然后进程被杀掉」的时刻，这里必须存
                    self.savePosition()
                default:
                    // waitingToPlayAtSpecifiedRate：只是在等待缓冲，先保持现状
                    break
                }
                self.updateNowPlaying()
                self.syncLiveActivity()
            }
        }
    }

    /// 灵动岛只在「歌 / 播放态 / 封面」变化时更新，不跟 0.5s 的进度观察者。
    private func syncLiveActivity() {
        guard currentID != nil else {
            PlaybackLiveActivityController.shared.end()
            return
        }
        // 另一个音频 App 正在播放时，Music 不再是当前播放源，岛要让位。
        guard !AVAudioSession.sharedInstance().isOtherAudioPlaying else {
            PlaybackLiveActivityController.shared.end()
            return
        }
        // 暂停 + 已离开前台：结束活动，别把“暂停卡”留在桌面或其他 App 的灵动岛里。
        // 前台暂停仍保留暂停态；播放中切后台则继续保留（左图标 + 右封面）。
        guard isPlaying || isAppForeground else {
            PlaybackLiveActivityController.shared.end()
            return
        }
        PlaybackLiveActivityController.shared.sync(
            title: currentTitle,
            artist: currentItem?.artist ?? "",
            isPlaying: isPlaying,
            artwork: artwork
        )
    }

    /// App 回前台时补一次：锁屏期间 request 失败、或活动被系统收起后能自动恢复。
    func refreshLiveActivity() {
        syncLiveActivity()
    }

    /// App 进后台。播放中保留自建灵动岛；暂停中直接收掉。
    func appDidEnterBackground() {
        isAppForeground = false
        guard !isPlaying else { return }
        hideLiveActivity()
    }

    /// App 回前台。只有正在播放才补建活动；暂停状态不重新弹一张岛出来。
    func appDidBecomeActive() {
        isAppForeground = true
        guard isPlaying else { return }
        refreshLiveActivity()
    }

    /// 结束自建灵动岛（暂停后切后台、其他音频 App 接管时调用）。
    func hideLiveActivity() {
        PlaybackLiveActivityController.shared.end()
    }

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, !self.isPlaying else { return }
                self.toggle()
            }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in
                guard let self, self.isPlaying else { return }
                self.toggle()
            }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.toggle() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            Task { @MainActor in self?.previous() }
            return .success
        }
        // 锁屏 / 控制中心的**进度条**：不注册这个命令，系统就不会把拖动接进来 ——
        // 表现为「锁屏上进度条根本拖不动」。
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in self?.seek(toSeconds: position) }
            return .success
        }
        // 锁屏 / 控制中心的**随机键**。注册了它，系统才会在「正在播放」里给出随机按钮；
        // 不注册就只有一个顺序播放的界面，用户得打开 App 才能切。
        // 事件带的是「系统认为该切到哪种模式」，直接照办即可。
        center.changeShuffleModeCommand.addTarget { [weak self] event in
            guard let type = (event as? MPChangeShuffleModeCommandEvent)?.shuffleType else {
                return .commandFailed
            }
            Task { @MainActor in self?.setMode(type == .off ? .sequence : .shuffle) }
            return .success
        }
        center.changeShuffleModeCommand.isEnabled = true

        // ⚠️ 这里**只启用** play/pause、next/previous、changePlaybackPosition，**刻意不启用**
        // skipForward/Backward（±15 秒）：锁屏那块「正在播放」小组件只有三个按钮位，系统在
        // 「启用了 skip」时会用 ±15 顶掉 ⏮/⏭，两组不会同时出现 —— 切歌就从锁屏上消失了。
        // 取舍：切歌是锁屏上更高频的操作，而「跳一段」有上面那条进度条兜着（能落任意位置）。
        // 不启用时系统也会自己禁用按钮，所以必须 `isEnabled = false` 显式关掉。
        // 若哪天改回 ±15，`preferredIntervals` 是 [NSNumber]：Double 字面量不能隐式桥接，
        // 要写 [NSNumber(value: 15.0)]。
        center.skipForwardCommand.isEnabled = false
        center.skipBackwardCommand.isEnabled = false
        // 开局把系统那边的随机状态对齐到本 App 存的偏好，不然锁屏上的高亮是默认的「关」，
        // 跟 App 里显示的模式可能相反。
        syncSystemShuffle()
    }

    private func updateNowPlaying() {
        guard currentID != nil else { return }
        // 副标题位（`Artist`）原来是占位 "Music"，现在放「当前这一句歌词」——
        // 锁屏卡片和灵动岛展开态都只有这一个副标题位，系统卡没有多行歌词的接口。
        // 前奏还没到第一句（自动平移后可能长达几十秒）就退回歌手，再不行才是占位，
        // 不让卡片在这段时间显示一句还没唱的词。
        let subtitle: String = {
            if let line = lyrics.line(at: elapsed) { return line }
            if let artist = currentItem?.artist, !artist.isEmpty { return artist }
            return "Music"
        }()
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: currentTitle,
            MPMediaItemPropertyArtist: subtitle,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if duration > 0 {
            // ⚠️ 交的必须是 `effectiveEnd`，不是 `duration`。锁屏/控制中心那条进度条
            // 是按这个数画的：给真实时长，设了跳过结尾的歌在系统那条进度条上
            // 就永远走不到头（到 App 里该结束的地方时还差一截）。
            info[MPMediaItemPropertyPlaybackDuration] = activeEnd
        }
        // 动画封面（萌宠）：播放时系统会在灵动岛/锁屏的「正在播放」里**播这段循环视频**。
        // 只在播放中给 —— 暂停时给一段还在动的封面会很怪，静态图反而对。
        //
        // ⚠️ 实例**复用**，不是每次都 new。`make()` 造出来的对象里握着两个
        // async handler，`artworkID` 是它的身份 —— 每 0.5 秒塞一个全新实例进
        // nowPlayingInfo，系统看到的是一份「换了身份的封面」，很可能每次都被
        // 当成新封面重新解析，循环播放就永远起不来。
        let animated = isPlaying ? AnimatedArtwork.sharedIfAvailable() : nil
        let animatedKey = animated == nil ? nil : AnimatedArtwork.artworkKey

        // 静态封面**必须一直给**：Apple 文档写的是「动画封面会替代静态封面显示，
        // 取不到时系统回退到静态图」。之前播放中把静态那份拿掉，等于把回退路径也删了
        // —— 省电模式、减弱动态效果、首帧还没就绪时，锁屏/灵动岛就是一个空白方块。
        //
        // 封面用**歌曲自己的封面**。萌宠动画封面由 `AnimatedArtwork.isEnabled` 控制，
        // 关着的时候这里就是系统看到的唯一封面。
        let fallbackArtwork = artwork
        if let fallbackArtwork {
            info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: fallbackArtwork.size) { _ in fallbackArtwork }
        }
        if animatedKey == nil {
            AnimatedArtwork.diagnoseIfNeeded()
        }
        if let animated, let animatedKey {
            info[animatedKey] = animated
        }
        AnimatedArtwork.logWrite(animatedKey)

        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        // ⚠️ 必须设 `playbackState`。头文件的注释点名了它：
        // 「App 开始或停止播放时必须设置，否则遥控功能可能不按预期工作」。
        // 实测：只给 `nowPlayingInfo` 里的 `PlaybackRate` 是不够的 ——
        // 系统不认这是「正在播放」，动画封面**一次都不会来取**（handler 不调用）。
        MPNowPlayingInfoCenter.default().playbackState = isPlaying ? .playing : .paused
        let trackTitle = currentItem?.trackTitle?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        NowPlayingBridge.publish(
            title: trackTitle.isEmpty ? currentTitle : trackTitle,
            artist: currentItem?.artist ?? "",
            elapsed: elapsed,
            duration: activeEnd,
            isPlaying: isPlaying
        )
    }

    private static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}
