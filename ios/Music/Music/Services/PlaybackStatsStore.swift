// 用途：每首歌「被播放器选中过几次」的账本。随机播放的欠播优先完全依赖它，
// 所以必须跨启动保留、按条目 id 存（库顺序变了、重新排序都不影响）。
import Foundation

/// 「这首歌被随机到过几次」的计数。
///
/// 口径：**播放器真的开始放这一首**就 +1，跳过也算。
/// 为什么跳过要算：要盖的是「有没有被随机到」这件事，不是「听了多久」——
/// 按「听完一半才算」的话，总被跳过的那几首会永远补不上，反而永远轮不到。
/// 试听（调跳过开头/结尾时听那几秒）**不计**：那是编辑动作，不是听歌。
@MainActor
final class PlaybackStatsStore {
    static let shared = PlaybackStatsStore()

    private static let countsKey = "playback.playCounts"

    private var counts: [String: Int]

    private init() {
        counts = Self.load()
    }

    /// 没记录过就是 0。新入库的歌天然最「欠播」，会最先被排进来。
    func count(for id: String) -> Int { counts[id] ?? 0 }

    /// 一次取一批：`makeOrder` 排序时按整条队列取，不用每首单独读一遍。
    /// 没记录过的**不出现在结果里**，调用方自己 `?? 0` 兜底。
    func counts(for ids: [String]) -> [String: Int] {
        var result: [String: Int] = [:]
        result.reserveCapacity(ids.count)
        for id in ids {
            if let count = counts[id] { result[id] = count }
        }
        return result
    }

    func recordStart(for id: String) {
        guard !id.isEmpty else { return }
        counts[id] = (counts[id] ?? 0) + 1
        persist()
    }

    /// 条目被删掉时清掉计数：同一个 id 哪天又下回来，不该带着旧的「已经听过很多遍」。
    func forget(_ id: String) {
        guard counts.removeValue(forKey: id) != nil else { return }
        persist()
    }

    private func persist() {
        UserDefaults.standard.set(counts, forKey: Self.countsKey)
    }

    private static func load() -> [String: Int] {
        let raw = UserDefaults.standard.dictionary(forKey: countsKey) ?? [:]
        return raw.compactMapValues { value in
            if let int = value as? Int { return int }
            if let number = value as? NSNumber { return number.intValue }
            return nil
        }
    }
}
