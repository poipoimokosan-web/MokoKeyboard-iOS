import UIKit

/// 関門3b: キービューをグリッド状に並べるコンテナ。
/// QWERTY（5 行）・SYMBOLS（5 行）・NUMERIC（4 行 × 5 列）のように行ごとにキーの数や
/// 幅の重みが違う配置を、行ごとの重みでそのままレイアウトする（NUMERIC は 4 行が
/// 同じ高さに入るので 1 行が QWERTY の 1.25 倍になる＝Android と同じ）。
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
