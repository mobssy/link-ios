//
//  WrappingRow.swift
//  TalkMVP
//
//  A row that goes on to a new line when it runs out of width
//  Copyright © 2025–2026 David Song. All rights reserved.
//

import SwiftUI

/// Lays views out side by side and starts a new line when the next one doesn't fit, each line
/// against the leading or the trailing edge.
struct WrappingRow: Layout {
    var alignment: HorizontalAlignment = .leading
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let lines = Self.lines(widths: sizes.map(\.width), spacing: spacing, in: proposal.width ?? .infinity)
        return CGSize(
            width: lines.map { width(of: $0, sizes) }.max() ?? 0,
            height: lines.map { height(of: $0, sizes) }.reduce(0, +) + spacing * CGFloat(max(0, lines.count - 1))
        )
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var y = bounds.minY
        // Half a point of slack, so rounding `bounds` can't push the last view to another line.
        for line in Self.lines(widths: sizes.map(\.width), spacing: spacing, in: bounds.width + 0.5) {
            var x = alignment == .trailing ? bounds.maxX - width(of: line, sizes) : bounds.minX
            for index in line {
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += sizes[index].width + spacing
            }
            y += height(of: line, sizes) + spacing
        }
    }

    /// Which views go on each line. A view wider than the whole row gets a line of its own.
    nonisolated static func lines(widths: [CGFloat], spacing: CGFloat, in available: CGFloat) -> [Range<Int>] {
        var lines: [Range<Int>] = []
        var start = 0
        var used: CGFloat = 0
        for (index, width) in widths.enumerated() {
            if index > start, used + spacing + width > available {
                lines.append(start..<index)
                start = index
                used = width
            } else {
                used += (index > start ? spacing : 0) + width
            }
        }
        if start < widths.count { lines.append(start..<widths.count) }
        return lines
    }

    private func width(of line: Range<Int>, _ sizes: [CGSize]) -> CGFloat {
        sizes[line].map(\.width).reduce(0, +) + spacing * CGFloat(line.count - 1)
    }

    private func height(of line: Range<Int>, _ sizes: [CGSize]) -> CGFloat {
        sizes[line].map(\.height).max() ?? 0
    }
}
