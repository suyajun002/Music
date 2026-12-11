// 用途：随机播放的「欠播优先」排序。只回答一个问题：
// 给一组「每首被听过几次」，按什么顺序放，才能每首都会轮到、又不至于冷歌扎堆。
import Foundation

/// 按「被听过几次」分桶、逐轮轮转的排序。
///
/// 纯随机的毛病不是「不够随机」，是**盖不住**：库里 N 首、听 N 次，
/// 某一首一次都没被抽到的概率约 `(1-1/N)^N ≈ 37%` —— 总有一批歌长期是盲区。
/// 所以这里判断的不是「喜欢哪首」，而是「谁还没轮到」。
///
/// 做法：按次数分桶（0 次一桶、1 次一桶……），桶内随机，然后**逐轮从每个桶各取一首**。
/// 为什么不直接按次数从小到大排：那样会把冷歌全部堆在队首（新导入 20 首就连续放 20 首新的）。
/// 轮转让冷热交替出现，同时仍然保证「欠得多的先被排到」。
enum CoverageOrder {
    /// 关掉它（启动参数 `D2M_SHUFFLE_COVERAGE=0`）就退回纯随机，方便和旧行为对照。
    static var isEnabled: Bool {
        ProcessInfo.processInfo.environment["D2M_SHUFFLE_COVERAGE"] != "0"
    }

    /// - Parameter playCounts: 按候选顺序给出每首「被听过几次」（没听过就是 0）。
    /// - Returns: 候选位置的播放顺序，是 `playCounts.indices` 的一个排列，不重不漏。
    static func plan(playCounts: [Int]) -> [Int] {
        let all = Array(playCounts.indices)
        guard all.count > 1 else { return all }
        guard isEnabled else { return all.shuffled() }

        var buckets: [Int: [Int]] = [:]
        for (position, count) in playCounts.enumerated() {
            buckets[count, default: []].append(position)
        }
        // 桶内先打散：同一个次数之间没有先后，谁先谁后必须随机
        var rounds = buckets.keys.sorted().map { (buckets[$0] ?? []).shuffled() }

        var result: [Int] = []
        result.reserveCapacity(all.count)
        var cursor = 0
        while !rounds.isEmpty {
            if cursor >= rounds.count { cursor = 0 }
            result.append(rounds[cursor].removeLast())
            // 这个桶取空了就摘掉，游标不动 —— 下一轮自然落到下一个次数层级
            if rounds[cursor].isEmpty {
                rounds.remove(at: cursor)
            } else {
                cursor += 1
            }
        }
        return result
    }
}
