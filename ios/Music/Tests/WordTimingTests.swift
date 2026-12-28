// swiftc -parse-as-library Music/Models/{Lyrics,WordTiming}.swift Tests/WordTimingTests.swift -o /tmp/lyrics-test
import Foundation

@main
struct WordTimingTests {
    static func main() throws {
        func parse(_ s: String) -> Lyrics { Lyrics.parse(synced: s, plain: nil)! }
        let lyrics = parse("[offset:+500]\n[00:02.00][00:12.00]<00:02.00>云<00:02.50>朵<00:04.00>\n[00:15.00]结束")
        let words = lyrics.lines[0].words!
        precondition(lyrics.lines[0].text == "云朵" && lyrics.lines[0].time == 1.5)
        precondition(words == lyrics.lines[1].words && words.count == 2)
        precondition(words[1].fraction(at: 1.25) == 0.5)
        precondition(words[1].fraction(at: 4) == 1 && words[1].fraction(at: 0) == 0)
        precondition(lyrics.index(at: 2, delay: 10) == nil && lyrics.index(at: 11.5, delay: 10) == 0)
        let relative = parse("[00:30.00]<00:00.00>Go <00:01.00>☁️\n[00:32.00]")
        precondition(relative.lines.first?.words?.last?.end == 2)
        precondition(relative.lines.first?.text == "Go ☁️" && relative.lines[1].text.isEmpty)
        let scaled = parse("[kuwo:26]\n[00:10.00]<21000,19000>甲<22000,20000>乙\n[00:10.00]<0,0>AB")
        precondition(scaled.lines.count == 1 && scaled.lines[0].text == "甲乙\nAB")
        precondition(scaled.lines[0].words?[1].start == 0.5 && scaled.lines[0].words?[1].end == 1)
        let invalid = parse("[00:00]<00:03>A<00:01>B")
        precondition(!invalid.hasWords && invalid.lines.first?.text == "AB")
        precondition(!parse("[00:01]普通").hasWords)
        precondition(Lyrics.parse(synced: nil, plain: "纯文本")?.isSynced == false)
        let old = Data(#"{"lines":[{"id":0,"time":1,"text":"A"}],"isSynced":true}"#.utf8)
        let decoder = JSONDecoder()
        let legacy = try decoder.decode(Lyrics.self, from: old)
        precondition(!legacy.hasWords)
        let restored = try decoder.decode(Lyrics.self, from: JSONEncoder().encode(lyrics))
        precondition(restored == lyrics)
        let ordinary = parse("[00:02]微风吹过我的窗台\n[00:06]山 河\n[00:10]🌙好")
        let first = ordinary.displayLine(at: 0).words!
        precondition(first.count == 8 && first[0].start == 0 && first.last?.end == 4)
        precondition(first[2].fraction(at: 1.25) == 0.5)
        precondition(ordinary.index(at: 15.99, delay: 10) == 0 && ordinary.index(at: 16, delay: 10) == 1)
        precondition(ordinary.displayLine(at: 1).words?.map(\.text) == ["山", " 河"])
        precondition(ordinary.displayLine(at: 2).words?.last?.end == 4)
        precondition(lyrics.displayLine(at: 0).words == words && !ordinary.hasWords)
        precondition(legacy.displayLine(at: 0).words?.last?.end == 4)
        precondition(Lyrics.parse(synced: nil, plain: "纯文本")!.displayLine(at: 0).words == nil)
        let blank = parse("[00:01]云\n[00:02]\n[00:06]山")
        precondition(blank.displayLine(at: 0).words?.last?.end == 1 && blank.displayLine(at: 1).words == nil)
        let same = parse("[00:01]山\n[00:01]川\n[00:03]云")
        precondition(same.index(at: 1) == 1 && same.displayLine(at: 1).words?.last?.end == 2)
        print("逐字、译文、重复句、偏移、回退与缓存测试通过")
    }
}
