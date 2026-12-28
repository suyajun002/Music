// swiftc -parse-as-library Music/Services/LyricRhythm.swift Tests/LyricRhythmTests.swift -o /tmp/lyric-rhythm
import AVFoundation

@main struct LyricRhythmTests {
    static func main() {
        let rhythm = LyricRhythm()
        let format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 2)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 960)!
        buffer.frameLength = 960
        rhythm.prepare(format.streamDescription.pointee)
        func feed(_ n: Int, sound: Bool) {
            let p = buffer.floatChannelData![0]
            for i in 0..<960 { p[i] = sound ? Float(sin(2 * Double.pi * 800 * Double(i) / 48000)) * 0.4 : 0 }
            let input = Array(UnsafeBufferPointer(start: p, count: 960))
            rhythm.observe(buffer.mutableAudioBufferList, frames: 960, at: CMTime(value: Int64(n), timescale: 50))
            precondition(input.elementsEqual(UnsafeBufferPointer(start: p, count: 960)))
        }
        for i in 0..<50 { feed(i, sound: false) }
        precondition(rhythm.advance(at: 0.5) == 0)
        for i in 50..<100 { feed(i, sound: true) }
        precondition(rhythm.advance(at: 0.99) == 0)
        precondition(rhythm.advance(at: 1.10) > 0.10)
        precondition(rhythm.advance(at: 1.55) == 0)
        for i in 100..<200 { feed(i, sound: i % 10 == 0) }
        var last = 0.0
        for i in 0..<4500 {
            let t = Double(i) / 1000
            let delta = rhythm.advance(at: t)
            precondition(delta >= 0 && delta <= 0.120001 && t + delta >= last)
            last = t + delta
        }
        precondition(LyricRhythm().advance(at: 1.10) == 0)
        print("PASS silence, pulse, sustain, monotonic motion, PCM unchanged, independent next track")
    }
}
