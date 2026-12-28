import Foundation

@main struct TimedTextTests {
    static func main() {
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
        print("PASS local TTML")
    }
}
