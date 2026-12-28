// 用途：番剧合集与单集的展示模型。只描述「用户要选哪一集、每集叫什么」，
// 取流细节在 BilibiliExtractor 里。
import Foundation

struct BangumiSeason: Identifiable, Equatable {
    let id: Int
    let title: String
    let coverURL: URL?
    let episodes: [BangumiEpisode]
}

struct BangumiEpisode: Identifiable, Equatable {
    /// 番剧单集 ID（ep_id），同时是库内主键与去重键的一部分。
    let id: Int
    /// 接口里的集号文本，常见是 "1" 或 "第1话"。
    let number: String
    /// 接口里的长标题（该集标题）。
    let longTitle: String
    let aid: Int
    let cid: Int
    let durationSec: Double?
    let coverURL: URL?
    let badge: String?

    /// 规范单集链接。任务和资料库都存这个链接，同一集从合集或单集进来都算一条。
    var url: URL {
        URL(string: "https://www.bilibili.com/bangumi/play/ep\(id)")!
    }

    /// 展示用标题：集号 + 集标题，例如「第1话 数字积木」。
    var displayTitle: String {
        let rawNumber = number.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawLong = longTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix: String
        if rawNumber.isEmpty {
            prefix = "第\(id)集"
        } else if Int(rawNumber) != nil {
            prefix = "第\(rawNumber)话"
        } else {
            prefix = rawNumber
        }
        guard !rawLong.isEmpty, rawLong != rawNumber, rawLong != prefix else { return prefix }
        return "\(prefix) \(rawLong)"
    }
}
