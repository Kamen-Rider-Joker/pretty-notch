import AppKit
import SwiftUI

/// A ten-by-four grid of pixels crossed by a diagonal wave.
///
/// Every cell is a tiny rounded square on its own loop. The loops share one
/// duration and start at a different phase, which turns forty independent
/// fades into a single band travelling across the grid; a few cells also
/// spark on their own so the matrix never looks like a metronome.
struct AgentMatrixView: NSViewRepresentable {
    let color: NSColor
    let isAnimating: Bool

    func makeNSView(context: Context) -> AgentMatrixNSView { AgentMatrixNSView() }

    func updateNSView(_ nsView: AgentMatrixNSView, context: Context) {
        nsView.configure(color: color, isAnimating: isAnimating)
    }
}

final class AgentMatrixNSView: NSView {
    private static let size = CGSize(width: 34, height: 14)
    private static let columns = 10
    private static let rows = 4
    private static let cell: CGFloat = 2.6
    private static let gap: CGFloat = 0.8
    private static let pitch: CGFloat = cell + gap
    private static let gridWidth: CGFloat = pitch * CGFloat(columns) - gap
    private static let gridHeight: CGFloat = pitch * CGFloat(rows) - gap
    private static let cellCount = columns * rows
    private static let waveDuration: CFTimeInterval = 2.6

    private let content = CALayer()
    private let cells: [CAShapeLayer] = (0..<AgentMatrixNSView.cellCount).map { _ in
        CAShapeLayer()
    }
    private var configuredColor: NSColor?
    private var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false

        content.masksToBounds = false
        layer?.addSublayer(content)

        for cell in cells {
            cell.fillColor = NSColor.white.cgColor
            cell.shadowOffset = .zero
            cell.shadowOpacity = 0.7
            cell.shadowRadius = 1.6
            cell.opacity = 0.15
            content.addSublayer(cell)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("AgentMatrixNSView is created in code only")
    }

    func configure(color: NSColor, isAnimating: Bool) {
        if configuredColor != color {
            configuredColor = color
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            for cell in cells {
                cell.fillColor = color.withAlphaComponent(0.92).cgColor
                cell.shadowColor = color.cgColor
            }
            CATransaction.commit()
        }
        if isAnimating != self.isAnimating {
            self.isAnimating = isAnimating
            updateAnimation()
        }
    }

    override var intrinsicContentSize: NSSize { Self.size }

    override func layout() {
        super.layout()
        guard bounds.width > 1, bounds.height > 1 else { return }
        let origin = CGPoint(
            x: (bounds.width - Self.size.width) / 2,
            y: (bounds.height - Self.size.height) / 2
        )
        let startX = (Self.size.width - Self.gridWidth) / 2
        let startY = (Self.size.height - Self.gridHeight) / 2
        let path = CGPath(
            roundedRect: CGRect(x: 0, y: 0, width: Self.cell, height: Self.cell),
            cornerWidth: 0.7,
            cornerHeight: 0.7,
            transform: nil
        )

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.frame = CGRect(origin: origin, size: Self.size)
        for row in 0..<Self.rows {
            for column in 0..<Self.columns {
                let cell = cells[row * Self.columns + column]
                cell.frame = CGRect(
                    x: startX + CGFloat(column) * Self.pitch,
                    y: startY + CGFloat(row) * Self.pitch,
                    width: Self.cell,
                    height: Self.cell
                )
                cell.path = path
                cell.shadowPath = path
            }
        }
        CATransaction.commit()
    }

    private func updateAnimation() {
        guard isAnimating else {
            for cell in cells {
                cell.removeAllAnimations()
                cell.opacity = 0.15
            }
            return
        }

        let duration = Self.waveDuration
        for row in 0..<Self.rows {
            for column in 0..<Self.columns {
                let cell = cells[row * Self.columns + column]
                guard cell.animation(forKey: "wave") == nil else { continue }

                let base = CGFloat.random(in: 0.13...0.19)
                let peak = CGFloat.random(in: 0.92...1.0)
                let trail = CGFloat.random(in: 0.34...0.5)
                var values: [CGFloat] = [base, base, peak, trail, base]
                var times: [Double] = [0, 0.10, 0.20, 0.38, 0.62]
                if Double.random(in: 0...1) < 0.2 {
                    let spark = CGFloat.random(in: 0.55...0.8)
                    values += [base, spark, base, base]
                    times += [0.70, 0.76, 0.86, 1.0]
                } else {
                    values += [base, base]
                    times += [0.86, 1.0]
                }

                let wave = CAKeyframeAnimation(keyPath: "opacity")
                wave.values = values.map { NSNumber(value: Float($0)) }
                wave.keyTimes = times.map { NSNumber(value: $0) }
                wave.duration = duration
                wave.repeatCount = .infinity
                wave.timingFunctions = Array(
                    repeating: CAMediaTimingFunction(name: .easeInEaseOut),
                    count: values.count - 1
                )
                // Every cell runs the same fade; offsetting its local time by
                // the cell's place on the diagonal is what draws the band.
                wave.timeOffset = (Double(column) * 0.09 + Double(row) * 0.14) * duration
                cell.opacity = 0.1
                cell.add(wave, forKey: "wave")
            }
        }
    }
}
