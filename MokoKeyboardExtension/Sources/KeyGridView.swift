import UIKit

/// 関門3: フリックキーをグリッド状に並べるコンテナ。
/// かな（5 列）・ABC（10 列など）・123 のように行ごとにキーの数が違う配置を、
/// 行ごとの幅の重みと左右の余白でそのままレイアウトする。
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
