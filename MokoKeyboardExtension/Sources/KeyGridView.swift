import UIKit

/// 関門3b + v0.4.1: キービューをグリッド状に並べるコンテナ。
/// QWERTY（5 行）・SYMBOLS（5 行）・NUMERIC（4 行 × 5 列）のように行ごとにキーの数や
/// 幅の重みが違う配置を、行ごとの重みでそのままレイアウトする（NUMERIC は 4 行が
/// 同じ高さに入るので 1 行が QWERTY の 1.25 倍になる＝Android と同じ）。
///
/// v0.4.1: `hitTest(_:with:)` でキー間の 4pt 隙間や画面端の余白を最寄りのキーへ吸いつける。
/// タッチが必ずどれかのキーに届くので、速く打っても「押せてない（取りこぼし）」が起きない。
final class KeyGridView: UIView {
    struct Row {
        let keys: [FlickKeyView]
        let weights: [CGFloat]?
        let horizontalInset: CGFloat

        init(keys: [FlickKeyView], weights: [CGFloat]? = nil, horizontalInset: CGFloat = 0) {
            self.keys = keys
            self.weights = weights
            self.horizontalInset = horizontalInset
        }
    }

    private let spacing: CGFloat = 4
    private var rows: [Row] = []

    // MARK: - Hit testing

    /// グリッドの外側の余白（左右・下の 4pt、上の 2pt）も最寄りキーへ吸いつける。
    /// 上側は候補バーとの 3pt 隙間のうち 2pt までに留め、候補バーのタップは奪わない。
    private let hitMarginSides: CGFloat = 4
    private let hitMarginBottom: CGFloat = 4
    private let hitMarginTop: CGFloat = 2

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard !isHidden, alpha > 0.01, isUserInteractionEnabled else { return false }
        return point.x >= bounds.minX - hitMarginSides
            && point.x <= bounds.maxX + hitMarginSides
            && point.y >= bounds.minY - hitMarginTop
            && point.y <= bounds.maxY + hitMarginBottom
    }

    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        // 候補バーなどグリッド外（拡張した余白の範囲外）のタッチは奪わない。
        guard self.point(inside: point, with: event) else { return nil }
        guard !rows.isEmpty else { return nil }

        // 1. 直接キーの上ならそのキー。
        for row in rows {
            for key in row.keys {
                let keyPoint = convert(point, to: key)
                if key.point(inside: keyPoint, with: event) {
                    return key
                }
            }
        }
        // 2. 隙間・行端・余白なら、いちばん近いキーへ吸いつける。
        return nearestKey(to: point)
    }

    private func nearestKey(to point: CGPoint) -> FlickKeyView? {
        var best: FlickKeyView?
        var bestDistance = CGFloat.greatestFiniteMagnitude
        for row in rows {
            for key in row.keys {
                let keyPoint = convert(point, to: key)
                let dx = max(max(key.bounds.minX - keyPoint.x, keyPoint.x - key.bounds.maxX), 0)
                let dy = max(max(key.bounds.minY - keyPoint.y, keyPoint.y - key.bounds.maxY), 0)
                let distance = dx * dx + dy * dy
                if distance < bestDistance {
                    bestDistance = distance
                    best = key
                }
            }
        }
        return best
    }

    // MARK: - Layout

    func setRows(_ newRows: [Row]) {
        for subview in subviews {
            subview.removeFromSuperview()
        }
        rows = newRows
        for row in newRows {
            for key in row.keys {
                addSubview(key)
            }
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard !rows.isEmpty, bounds.width > 0, bounds.height > 0 else { return }
        let rowSpacingTotal = spacing * CGFloat(rows.count - 1)
        let rowHeight = (bounds.height - rowSpacingTotal) / CGFloat(rows.count)
        var y: CGFloat = 0

        for row in rows {
            let keyCount = row.keys.count
            if keyCount == 0 {
                y += rowHeight + spacing
                continue
            }
            let inset = bounds.width * row.horizontalInset
            let gaps = spacing * CGFloat(keyCount - 1)
            let usableWidth = bounds.width - inset * 2 - gaps
            let weights: [CGFloat] = row.weights ?? Array(repeating: CGFloat(1), count: keyCount)
            var weightSum: CGFloat = 0
            for weight in weights {
                weightSum += weight
            }
            if weightSum <= 0 {
                weightSum = CGFloat(keyCount)
            }
            var x = inset
            for (index, key) in row.keys.enumerated() {
                let weight: CGFloat = index < weights.count ? weights[index] : CGFloat(1)
                let width = usableWidth * weight / weightSum
                key.frame = CGRect(x: x, y: y, width: width, height: rowHeight)
                x += width + spacing
            }
            y += rowHeight + spacing
        }
    }
}
