// 用途：音量均衡增益公式的纯函数单测，不依赖文件、播放器或网络。
// 运行：swiftc -parse-as-library Music/Services/LoudnessAnalyzer.swift Tests/LoudnessGainTests.swift -o /tmp/loudness_gain_tests && /tmp/loudness_gain_tests
import Foundation

@main
struct LoudnessGainTests {
    static func main() {
        var failures = 0

        func expect(_ condition: Bool, _ message: String) {
            if !condition {
                failures += 1
                print("FAIL: \(message)")
            }
        }

        func expectClose(_ actual: Float, _ expected: Float, _ message: String, tolerance: Float = 0.001) {
            expect(abs(actual - expected) <= tolerance,
                   "\(message)（期望 \(expected)，实际 \(actual)）")
        }

        func measurement(lufs: Float, truePeak: Float) -> LoudnessMeasurement {
            LoudnessMeasurement(
                integratedLUFS: lufs,
                samplePeakDBFS: truePeak - LoudnessTarget.truePeakMarginDB,
                estimatedTruePeakDBFS: truePeak,
                fileSize: nil,
                analyzedAt: Date(timeIntervalSince1970: 0))
        }

        expectClose(LoudnessTarget.integratedLUFS, -10, "目标响度应为 -10 LUFS")
        expectClose(LoudnessTarget.ceilingDBTP, -1, "真峰值上限仍为 -1 dBTP")

        // 低于目标：正常提升，且真峰值不受威胁。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -18, truePeak: -10)), 8,
                    "-18 LUFS 轻歌应提升 8 dB")

        // 低于目标但真峰值受限：只提升到投影真峰值 -1 dBTP。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -20, truePeak: -2)), 1,
                    "-20 LUFS / -2 dBTP 只能提升 1 dB")

        // 提升上限仍然有效。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -30, truePeak: -30)), 12,
                    "轻歌提升封顶 12 dB")

        // 真峰值已经超线时，不再提升也不额外衰减。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -18, truePeak: 0)), 0,
                    "真峰值已超线的轻歌保持原样")

        // 正好在目标：不增益。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -10, truePeak: -6)), 0,
                    "正好 -10 LUFS 不增益")

        // 高于目标：只压差额的 20%。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -6, truePeak: 0)), -0.8,
                    "-6 LUFS 比目标高 4 dB，只压 0.8 dB")
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -9, truePeak: 0)), -0.2,
                    "-9 LUFS 比目标高 1 dB，只压 0.2 dB")

        // 极端响度：衰减封顶 6 dB。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: 25, truePeak: 0)), -6,
                    "极响曲目衰减封顶 -6 dB")

        // 衰减方向不受真峰值上限影响（本来就是在降电平）。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -5, truePeak: 6)), -1.0,
                    "高真峰值的响歌仍只按比例衰减")

        // 线性增益换算。
        expectClose(LoudnessGain.linearGain(forDB: 0), 1, "0 dB = 1x")
        expectClose(LoudnessGain.linearGain(forDB: -6), 0.501187, "−6 dB ≈ 0.5x", tolerance: 0.0001)

        if failures == 0 {
            print("PASS: LoudnessGainTests 全部通过")
        } else {
            print("FAILED: \(failures) 项失败")
            exit(1)
        }
    }
}
