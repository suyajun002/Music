// 只有正在唱的句子按帧刷新。用同一套字形布局绘制底色和进度，换行后逐段填充。
import SwiftUI
import UIKit
import AVFoundation

struct TimedLyricText: View {
    let line: LyricLine
    let delay: Double
    let size: CGFloat
    var cover = false
    @EnvironmentObject private var player: MediaPlayer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if line.words != nil && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !player.isPlaying)) { _ in
                WordSweep(line: line, size: size, cover: cover,
                          seconds: player.lyricProgress(line: line, delay: delay))
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(line.text)
            }
        } else {
            Text(line.text.isEmpty ? " " : line.text)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
        }
    }
}

private struct WordSweep: UIViewRepresentable {
    let line: LyricLine
    let size: CGFloat
    let cover: Bool
    let seconds: Double

    func makeUIView(context: Context) -> SweepLabel { SweepLabel() }
    func updateUIView(_ view: SweepLabel, context: Context) {
        view.configure(line, size: size, cover: cover, seconds: seconds)
    }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: SweepLabel, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return uiView.measure(width)
    }
}

private final class SweepLabel: UIView {
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let container = NSTextContainer(size: .zero)
    private var line: LyricLine?
    private var seconds = 0.0
    private var segments: [(word: LyricWord, boxes: [CGRect], width: CGFloat)] = []

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        isUserInteractionEnabled = false
        storage.addLayoutManager(layout)
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(_ value: LyricLine, size: CGFloat, cover: Bool, seconds: Double) {
        if line != value {
            line = value
            let p = NSMutableParagraphStyle()
            p.alignment = .center
            p.lineSpacing = cover ? 7 : 2
            container.maximumNumberOfLines = cover ? 3 : 0
            container.lineBreakMode = cover ? .byTruncatingTail : .byWordWrapping
            storage.setAttributedString(NSAttributedString(string: value.text, attributes: [
                .font: UIFont.systemFont(ofSize: size, weight: .semibold),
                .foregroundColor: UIColor.white, .paragraphStyle: p
            ]))
            segments.removeAll()
            invalidateIntrinsicContentSize()
        }
        self.seconds = seconds
        setNeedsDisplay()
    }

    func measure(_ width: CGFloat) -> CGSize {
        if width != container.size.width {
            container.size = CGSize(width: width, height: .greatestFiniteMagnitude)
            segments.removeAll()
        }
        layout.ensureLayout(for: container)
        return CGSize(width: width, height: ceil(layout.usedRect(for: container).height))
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), let words = line?.words else { return }
        _ = measure(bounds.width)
        let all = layout.glyphRange(for: container)
        if segments.isEmpty {
            var index = 0
            for word in words {
                let length = word.text.utf16.count
                guard index + length <= storage.length else { break }
                let chars = NSRange(location: index, length: length)
                index += length
                let glyphs = NSIntersectionRange(layout.glyphRange(forCharacterRange: chars, actualCharacterRange: nil), all)
                guard glyphs.length > 0 else { continue }
                var boxes: [CGRect] = []
                layout.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, range, _ in
                    boxes.append(self.layout.boundingRect(forGlyphRange: NSIntersectionRange(range, glyphs), in: self.container))
                }
                segments.append((word, boxes, boxes.reduce(0) { $0 + $1.width }))
            }
        }
        ctx.saveGState()
        ctx.setAlpha(0.52)
        layout.drawGlyphs(forGlyphRange: all, at: .zero)
        ctx.restoreGState()
        ctx.saveGState()
        for part in segments {
            var remaining = part.width * part.word.fraction(at: seconds)
            for box in part.boxes where remaining > 0 {
                ctx.addRect(CGRect(x: box.minX, y: box.minY, width: min(remaining, box.width), height: box.height))
                remaining -= box.width
            }
        }
        if !ctx.isPathEmpty {
            ctx.clip()
            layout.drawGlyphs(forGlyphRange: all, at: .zero)
        }
        ctx.restoreGState()
    }
}
