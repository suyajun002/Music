// 离线验证，使用自编时轴。与 Models/{Lyrics,WordTiming,TimedText,WordCatalog}.swift 一起编译。
import Foundation

@main struct WordCatalogTests {
    static func main() throws {
        let raw = """
        {"metadata":[["musicName",["遠山"]],["artists",["小星"]]],"rawLyricFile":"001.ttml"}
        {"metadata":[["musicName",["远山"]],["artists",["小星"]]],"rawLyricFile":"../../bad.ttml"}
        {"metadata":[["musicName",["远山"]],["artists",["别名"]]],"rawLyricFile":"002.ttml"}
        """
        let index = WordCatalog(Data(raw.utf8))!
        precondition(index.candidates(title: "远山", artist: "小星", original: "") == ["001.ttml"])
        precondition(index.candidates(title: "远山", artist: "其他", original: "").isEmpty)
        precondition(index.candidates(title: "远山现场", artist: "小星", original: "").isEmpty)
        let document = """
        <tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata">
          <body><div>
            <p begin="00:01.000"><span begin="1s" end="1.5s">远</span><span begin="1500ms" end="2s">山</span><span ttm:role="x-translation">译</span></p>
            <p begin="3.0"><span begin="3.0" end="3.6">Day</span> <span begin="3.6" end="4.2">two</span><span ttm:role="x-bg"><span begin="3.9" end="4">和声</span></span></p>
          </div></body>
        </tt>
        """
        let value = TimedText.parse(Data(document.utf8))!
        precondition(value.lines.count == 2 && value.lines[0].text == "远山")
        precondition(value.lines[0].words?[1].start == 0.5)
        precondition(value.lines[1].text == "Day two")
        precondition(value.lines[1].words?.map(\.text).joined() == "Day two")
        precondition(TimedText.seconds("01:02:03.4") == 3723.4)
        precondition(TimedText.seconds("1:70") == nil)
        precondition(TimedText.parse(Data("<!DOCTYPE tt><tt/>".utf8)) == nil)
        precondition(WordCatalog.verified(value, duration: 6, reference: nil) != nil)
        precondition(WordCatalog.verified(value, duration: 200, reference: nil) == nil)
        precondition(WordCatalog.verified(value, duration: 1, reference: nil) == nil)
        let lyrics = Lyrics.parse(synced:"[00:01]<00:01>青山甲<00:02>\n[00:03]<00:03>青山乙<00:04>\n[00:05]<00:05>青山丙<00:06>", plain:nil)!
        var reference = lyrics
        reference.sourceDuration = 10
        precondition(WordCatalog.verified(lyrics, duration: 22, reference: reference)?.sourceDuration == 10)
        let wrong = Lyrics.parse(synced:"[00:10]青山甲\n[00:12]青山乙\n[00:14]青山丙",plain:nil)!
        precondition(WordCatalog.verified(lyrics,duration:22,reference:wrong) == nil)
        print("PASS catalog, timing, roles, language variants, duration, version")
    }
}
