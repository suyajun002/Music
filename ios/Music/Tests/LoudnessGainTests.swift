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

        func measurement(lufs: Float, samplePeak: Float) -> LoudnessMeasurement {
            LoudnessMeasurement(
                integratedLUFS: lufs,
                samplePeakDBFS: samplePeak,
                estimatedTruePeakDBFS: samplePeak + LoudnessTarget.truePeakMarginDB,
                fileSize: nil,
                analyzedAt: Date(timeIntervalSince1970: 0))
        }

        expectClose(LoudnessTarget.integratedLUFS, -10, "目标响度应为 -10 LUFS")
        expectClose(LoudnessTarget.sampleCeilingDBFS, 0, "峰值保护按实际采样峰值 0 dBFS")
        expectClose(LoudnessTarget.defaultPreampDB, 1.5, "默认整体音量 +1.5 dB")

        // 低于目标：正常提升，且采样峰值有余量。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -18, samplePeak: -10)), 8,
                    "-18 LUFS 轻歌应提升 8 dB")

        // 低于目标但采样峰值受限：只提升到 0 dBFS。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -20, samplePeak: -2)), 2,
                    "-20 LUFS / 采样峰值 -2 dBFS 只能提升 2 dB")

        // 提升上限仍然有效。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -30, samplePeak: -30)), 12,
                    "轻歌提升封顶 12 dB")

        // 采样峰值已经满幅时，不再提升也不额外衰减。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -18, samplePeak: 0)), 0,
                    "峰值满幅的轻歌保持原样")

        // 正好在目标：不增益。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -10, samplePeak: -6)), 0,
                    "正好 -10 LUFS 不增益")

        // 高于目标：不再衰减，保持原声。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -6, samplePeak: 0)), 0,
                    "-6 LUFS 的响歌不再压低")
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -9, samplePeak: 0)), 0,
                    "-9 LUFS 也不压低")
        // 解码后采样峰值超过满幅的响歌，同样不额外衰减。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -5, samplePeak: 6)), 0,
                    "高采样峰值的响歌保持原样")

        // 整体音量 preamp：叠在均衡结果之上，允许小幅越过峰值（由软限幅兜底）。
        expectClose(LoudnessGain.baseGainDB(for: measurement(lufs: -18, samplePeak: -10)), 8,
                    "基础增益不含 preamp")
        expectClose(LoudnessGain.baseGainDB(for: measurement(lufs: -6, samplePeak: 0)), 0,
                    "响歌基础增益为 0（不衰减）")
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -6, samplePeak: 0), preampDB: 1.5), 1.5,
                    "响歌在整体 +1.5 dB 时也变大 1.5 dB")
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -18, samplePeak: -10), preampDB: 1.5), 9.5,
                    "轻歌提升 8 dB 再叠整体 +1.5 dB")
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -18, samplePeak: -10), preampDB: -2), 6,
                    "轻歌提升 8 dB 再叠整体 -2 dB")

        // 总提升上限与整体音量的范围钳制。
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -30, samplePeak: -30), preampDB: 6), 18,
                    "基础 12 dB + 整体 6 dB = 18 dB 封顶")
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -6, samplePeak: 0), preampDB: 20), 6,
                    "整体音量超出 +6 dB 被夹住")
        expectClose(LoudnessGain.gainDB(for: measurement(lufs: -6, samplePeak: 0), preampDB: -20), -6,
                    "整体音量低于 -6 dB 被夹住")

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
