import UIKit

/// MokoKeyboard v0.4: Android 版 MokoKeyboard（SAKURA テーマ）の実物デザインに寄せた固定配色と、
/// 外部画像・外部フォントを使わないコード描画のキーアイコン。
/// 端末のダーク/ライト設定に引っ張られないよう、すべて固定値の色を使う。
enum MokoTheme {
    // 文字・記号
    static let ink = UIColor(hex: 0x662C42)
    static let inkSoft = UIColor(hex: 0xA1607A)
    static let icon = UIColor(hex: 0xD84D7B)
    static let iconDeep = UIColor(hex: 0xBC3564)
    static let sparkle = UIColor(hex: 0xF4A8C2)
    static let englishAccent = UIColor(hex: 0x5C6FC4)
    static let memoryText = UIColor(hex: 0xB07C92, alpha: 0.82)

    // 背景（淡いパステルピンクのグラデーション）
    static let backgroundTop = UIColor(hex: 0xFCEBF1)
    static let backgroundMid = UIColor(hex: 0xF9DFE9)
    static let backgroundBottom = UIColor(hex: 0xF5D2E0)

    // キーの面・枠・押し下げ
    static let textKeyFace = UIColor(hex: 0xFFF8FB)
    static let textKeyBorder = UIColor(hex: 0xE8A2BB)
    static let controlKeyFace = UIColor(hex: 0xFCE6EE)
    static let controlKeyBorder = UIColor(hex: 0xE296B1)
    static let accentKeyFace = UIColor(hex: 0xFBDCE8)
    static let accentKeyBorder = UIColor(hex: 0xE08CAB)
    static let pressedFace = UIColor(hex: 0xF4BFD3)
    static let pressedBorder = UIColor(hex: 0xD97FA4)
    static let toggledFace = UIColor(hex: 0xF3AEC7)
    static let toggledBorder = UIColor(hex: 0xD9739A)
    static let keyLip = UIColor(hex: 0xE39CB6)
    static let keyLipPressed = UIColor(hex: 0xDE90AC)

    // 候補バー
    static let candidateBarBackground = UIColor(hex: 0xFFF7FA, alpha: 0.72)
    static let candidateBarBorder = UIColor(hex: 0xF0C2D3)
    static let chipFace = UIColor(hex: 0xFFFFFF, alpha: 0.86)
    static let chipBorder = UIColor(hex: 0xEB9FBA)
    static let chipFirstFace = UIColor(hex: 0xFAD2E0)
    static let chipFirstBorder = UIColor(hex: 0xE07EA2)

    // v0.6.1: ツールバー・パネル（日付・時刻 / 貼り付け / 定型文 / 絵文字・顔文字・記号）
    static let toolbarBackground = UIColor(hex: 0xFFF7FA, alpha: 0.72)
    static let toolbarBorder = UIColor(hex: 0xF0C2D3)
    static let toolbarButtonFace = UIColor(hex: 0xFFFFFF, alpha: 0.86)
    static let toolbarButtonBorder = UIColor(hex: 0xEB9FBA)
    static let panelBackground = UIColor(hex: 0xFFF5F9, alpha: 0.97)
    static let panelBorder = UIColor(hex: 0xE7A6BF)
    static let toastBackground = UIColor(hex: 0xFFFFFF, alpha: 0.96)
    static let toastBorder = UIColor(hex: 0xE07EA2)
}

extension UIColor {
    /// 0xRRGGBB 形式の色を固定値で作る（ダーク/ライトに引っ張られない統一テーマ用）。
    convenience init(hex: UInt32, alpha: CGFloat = 1.0) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255.0,
            green: CGFloat((hex >> 8) & 0xFF) / 255.0,
            blue: CGFloat(hex & 0xFF) / 255.0,
            alpha: alpha
        )
    }
}

/// コード描画するキーアイコンの種類。
enum KeyGlyph: Equatable {
    case delete
    case arrowLeft
    case arrowRight
    case enter
    case space
    case globe
    case shift
    case microphone
}

/// キーのアイコンを Core Graphics で描くビュー（外部画像・SF Symbols に依存しない）。
final class KeyGlyphView: UIView {
    var glyph: KeyGlyph = .delete {
        didSet { if glyph != oldValue { setNeedsDisplay() } }
    }
    var tint: UIColor = MokoTheme.icon {
        didSet { if tint != oldValue { setNeedsDisplay() } }
    }
    var isActive: Bool = false {
        didSet { if isActive != oldValue { setNeedsDisplay() } }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isOpaque = false
        contentMode = .redraw
        isUserInteractionEnabled = false
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func draw(_ rect: CGRect) {
        let color = isActive ? MokoTheme.iconDeep : tint
        if glyph == .space {
            drawSpace(in: bounds, color: color)
            return
        }
        let side = min(bounds.width, bounds.height)
        guard side > 0 else { return }
        let square = CGRect(
            x: bounds.midX - side / 2,
            y: bounds.midY - side / 2,
            width: side,
            height: side
        )
        guard let context = UIGraphicsGetCurrentContext() else { return }
        context.saveGState()
        context.translateBy(x: square.minX, y: square.minY)
        context.scaleBy(x: side / 24.0, y: side / 24.0)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch glyph {
        case .delete:
            drawDelete(color: color)
        case .arrowLeft:
            drawArrow(color: color, left: true)
        case .arrowRight:
            drawArrow(color: color, left: false)
        case .enter:
            drawEnter(color: color)
        case .globe:
            drawGlobe(color: color)
        case .shift:
            drawShift(color: color)
        case .microphone:
            drawMicrophone(color: color)
        case .space:
            break
        }
        context.restoreGState()
    }

    private func drawDelete(color: UIColor) {
        let outline = UIBezierPath()
        outline.move(to: CGPoint(x: 9.0, y: 4.5))
        outline.addLine(to: CGPoint(x: 21.0, y: 4.5))
        outline.addQuadCurve(to: CGPoint(x: 22.5, y: 6.0), controlPoint: CGPoint(x: 22.5, y: 4.5))
        outline.addLine(to: CGPoint(x: 22.5, y: 18.0))
        outline.addQuadCurve(to: CGPoint(x: 21.0, y: 19.5), controlPoint: CGPoint(x: 22.5, y: 19.5))
        outline.addLine(to: CGPoint(x: 9.0, y: 19.5))
        outline.addLine(to: CGPoint(x: 2.0, y: 12.0))
        outline.close()
        outline.lineWidth = 1.8
        outline.lineJoinStyle = .round
        outline.lineCapStyle = .round
        color.setStroke()
        outline.stroke()

        let cross = UIBezierPath()
        cross.move(to: CGPoint(x: 12.5, y: 8.5))
        cross.addLine(to: CGPoint(x: 18.0, y: 15.5))
        cross.move(to: CGPoint(x: 18.0, y: 8.5))
        cross.addLine(to: CGPoint(x: 12.5, y: 15.5))
        cross.lineWidth = 1.8
        cross.lineCapStyle = .round
        cross.stroke()

        drawSparkle(cx: 20.8, cy: 2.8, radius: 2.4)
    }

    private func drawArrow(color: UIColor, left: Bool) {
        let head = UIBezierPath()
        if left {
            head.move(to: CGPoint(x: 17.5, y: 4.0))
            head.addLine(to: CGPoint(x: 17.5, y: 20.0))
            head.addLine(to: CGPoint(x: 4.5, y: 12.0))
        } else {
            head.move(to: CGPoint(x: 6.5, y: 4.0))
            head.addLine(to: CGPoint(x: 6.5, y: 20.0))
            head.addLine(to: CGPoint(x: 19.5, y: 12.0))
        }
        head.close()
        head.lineWidth = 2.4
        head.lineJoinStyle = .round
        color.setFill()
        color.setStroke()
        head.fill()
        head.stroke()
        drawSparkle(cx: left ? 20.0 : 4.0, cy: 4.6, radius: 2.5)
    }

    private func drawEnter(color: UIColor) {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 21.0, y: 5.0))
        path.addLine(to: CGPoint(x: 21.0, y: 12.5))
        path.addLine(to: CGPoint(x: 4.5, y: 12.5))
        path.move(to: CGPoint(x: 10.0, y: 6.5))
        path.addLine(to: CGPoint(x: 4.0, y: 12.5))
        path.addLine(to: CGPoint(x: 10.0, y: 18.5))
        path.lineWidth = 2.2
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        color.setStroke()
        path.stroke()
        drawSparkle(cx: 20.4, cy: 3.2, radius: 2.0)
    }

    private func drawGlobe(color: UIColor) {
        color.setStroke()
        let outer = UIBezierPath(ovalIn: CGRect(x: 3.0, y: 3.0, width: 18.0, height: 18.0))
        outer.lineWidth = 1.7
        outer.stroke()
        let meridian = UIBezierPath(ovalIn: CGRect(x: 8.0, y: 3.0, width: 8.0, height: 18.0))
        meridian.lineWidth = 1.4
        meridian.stroke()
        let equator = UIBezierPath()
        equator.move(to: CGPoint(x: 3.0, y: 12.0))
        equator.addLine(to: CGPoint(x: 21.0, y: 12.0))
        equator.lineWidth = 1.4
        equator.stroke()
    }

    private func drawShift(color: UIColor) {
        let arrow = UIBezierPath()
        arrow.move(to: CGPoint(x: 3.0, y: 11.5))
        arrow.addLine(to: CGPoint(x: 12.0, y: 2.5))
        arrow.addLine(to: CGPoint(x: 21.0, y: 11.5))
        arrow.addLine(to: CGPoint(x: 16.0, y: 11.5))
        arrow.addLine(to: CGPoint(x: 16.0, y: 20.5))
        arrow.addLine(to: CGPoint(x: 8.0, y: 20.5))
        arrow.addLine(to: CGPoint(x: 8.0, y: 11.5))
        arrow.close()
        arrow.lineWidth = 1.8
        arrow.lineJoinStyle = .round
        if isActive {
            MokoTheme.iconDeep.setFill()
            arrow.fill()
        }
        color.setStroke()
        arrow.stroke()
        if isActive {
            let bar = UIBezierPath()
            bar.move(to: CGPoint(x: 8.5, y: 22.6))
            bar.addLine(to: CGPoint(x: 15.5, y: 22.6))
            bar.lineWidth = 1.8
            bar.lineCapStyle = .round
            bar.stroke()
        }
    }

    private func drawMicrophone(color: UIColor) {
        color.setStroke()
        let capsule = UIBezierPath(roundedRect: CGRect(x: 9.0, y: 2.0, width: 6.0, height: 12.0), cornerRadius: 3.0)
        capsule.lineWidth = 1.8
        capsule.stroke()
        let cradle = UIBezierPath()
        cradle.move(to: CGPoint(x: 5.0, y: 11.0))
        cradle.addQuadCurve(to: CGPoint(x: 12.0, y: 18.5), controlPoint: CGPoint(x: 5.0, y: 18.5))
        cradle.addQuadCurve(to: CGPoint(x: 19.0, y: 11.0), controlPoint: CGPoint(x: 19.0, y: 18.5))
        cradle.lineWidth = 1.8
        cradle.lineCapStyle = .round
        cradle.stroke()
        let stand = UIBezierPath()
        stand.move(to: CGPoint(x: 12.0, y: 18.5))
        stand.addLine(to: CGPoint(x: 12.0, y: 21.5))
        stand.move(to: CGPoint(x: 8.5, y: 21.5))
        stand.addLine(to: CGPoint(x: 15.5, y: 21.5))
        stand.lineWidth = 1.8
        stand.lineCapStyle = .round
        stand.stroke()
    }

    private func drawSpace(in rect: CGRect, color: UIColor) {
        guard rect.width > 4, rect.height > 4 else { return }
        let left = rect.minX + 1.5
        let right = rect.maxX - 1.5
        let top = rect.minY + rect.height * 0.16
        let bottom = rect.maxY - rect.height * 0.16
        let path = UIBezierPath()
        path.move(to: CGPoint(x: left, y: top))
        path.addLine(to: CGPoint(x: left, y: bottom))
        path.addLine(to: CGPoint(x: right, y: bottom))
        path.addLine(to: CGPoint(x: right, y: top))
        path.lineWidth = 2.0
        path.lineJoinStyle = .round
        path.lineCapStyle = .round
        color.setStroke()
        path.stroke()
    }

    private func drawSparkle(cx: CGFloat, cy: CGFloat, radius: CGFloat) {
        let path = UIBezierPath()
        let pinch = radius * 0.18
        path.move(to: CGPoint(x: cx, y: cy - radius))
        path.addQuadCurve(to: CGPoint(x: cx + radius, y: cy), controlPoint: CGPoint(x: cx + pinch, y: cy - pinch))
        path.addQuadCurve(to: CGPoint(x: cx, y: cy + radius), controlPoint: CGPoint(x: cx + pinch, y: cy + pinch))
        path.addQuadCurve(to: CGPoint(x: cx - radius, y: cy), controlPoint: CGPoint(x: cx - pinch, y: cy + pinch))
        path.addQuadCurve(to: CGPoint(x: cx, y: cy - radius), controlPoint: CGPoint(x: cx - pinch, y: cy - pinch))
        path.close()
        MokoTheme.sparkle.setFill()
        path.fill()
    }
}
