// 每个队列条目独立观察原始 PCM 的中频起音，不保留音频，不改变输出。
// tap 可能预读下一首，按媒体时间取最近的起音，不能按回调的墙钟时间更新 UI。
import AVFoundation
import os

final class LyricRhythm {
    private struct Pulse {
        var time = -1.0
        var strength = 0.0
    }

    private struct History {
        var pulses = Array(repeating: Pulse(), count: 64)
        var cursor = 0
    }

    private let history = OSAllocatedUnfairLock(initialState: History())
    // 以下状态只由音频线程访问。
    private var rate = 0.0
    private var window = 1
    private var count = 0
    private var low: Float = 0
    private var high: Float = 0
    private var slow: Float = 0
    private var fast: Float = 0
    private var sum: Float = 0
    private var mean: Float = 0
    private var previous: Float = 0
    private var lastPulse = -1.0
    private var expected = -1.0
    private var floating = true

    func prepare(_ format: AudioStreamBasicDescription) {
        rate = 0
        expected = -1
        floating = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let signed = format.mFormatFlags & kAudioFormatFlagIsSignedInteger != 0
        guard format.mFormatID == kAudioFormatLinearPCM,
              (8000...192000).contains(format.mSampleRate),
              (floating && format.mBitsPerChannel == 32) || (signed && format.mBitsPerChannel == 16) else { return }
        rate = format.mSampleRate
        window = Int(rate * 0.02)
        slow = Float(1 - exp(-2 * .pi * 220 / rate))
        fast = Float(1 - exp(-2 * .pi * 3600 / rate))
    }

    func observe(_ list: UnsafeMutablePointer<AudioBufferList>, frames: Int, at start: CMTime) {
        guard rate > 0, frames > 0, start.isNumeric else { return }
        let time = start.seconds
        if abs(expected - time) > 0.04 {
            count = 0
            low = 0
            high = 0
            sum = 0
            mean = 0
            previous = 0
            lastPulse = -1
        }
        expected = time + Double(frames) / rate
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        guard !buffers.isEmpty, let raw = buffers[0].mData else { return }
        let stride = Int(buffers[0].mNumberChannels)
        let bytes = floating ? 4 : 2
        guard stride > 0, frames <= Int(buffers[0].mDataByteSize) / bytes / stride else { return }
        for i in 0..<frames {
            let sample = floating ? raw.assumingMemoryBound(to: Float.self)[i * stride]
                : Float(raw.assumingMemoryBound(to: Int16.self)[i * stride]) / 32768
            low += slow * (sample - low)
            high += fast * (sample - high)
            let band = high - low
            sum += band * band
            count += 1
            if count < window { continue }
            let level = sqrtf(sum / Float(count))
            let now = time + Double(i + 1) / rate
            // 用局部响度做参照，匀长音不连续触发。UI 正读时可丢一拍，音频线程绝不等待。
            let rise = (level - previous) / max(0.004, mean)
            if level > 0.004, level > mean * 1.15, rise > 0.32, now - lastPulse > 0.12 {
                let pulse = Pulse(time: now, strength: min(1, Double(rise)))
                _ = history.withLockIfAvailable { state in
                    state.pulses[state.cursor] = pulse
                    state.cursor = (state.cursor + 1) % state.pulses.count
                }
                lastPulse = now
            }
            previous = level
            mean += 0.085 * (level - mean)
            count = 0
            sum = 0
        }
    }

    // 起音后 80ms 内推进，随后 240ms 平滑回落。回落斜率小于 1，扫光不会倒退。
    func advance(at time: Double) -> Double {
        history.withLock { state in
            var best = 0.0
            for pulse in state.pulses {
                let age = time - pulse.time
                guard pulse.time >= 0, age >= 0, age < 0.32 else { continue }
                best = max(best, min(age / 0.08, (0.32 - age) / 0.24) * pulse.strength)
            }
            return best * 0.12
        }
    }
}
