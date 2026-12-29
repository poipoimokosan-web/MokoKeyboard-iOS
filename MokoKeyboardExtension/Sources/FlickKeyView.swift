import UIKit

/// MokoKeyboard v0.4: Android 版 MokoKeyboard（SAKURA テーマ）に寄せたキー 1 つ分のビュー。
///
/// - 通常の文字・機能キーは指が触れた瞬間（touchesBegan）にコマンドを実行する（連打でも遅れない）
/// - NUMERIC の @ / 0 / ． の 3 キーだけはフリック方向を取るため、離した瞬間に実行する
/// - 押し下げは即座に淡いローズピンクへ沈み、UIImpactFeedbackGenerator（light）で軽く触覚を返す
/// - ⌫ は押しっぱなしで連続削除、⇧ は長押しで大文字固定（Caps Lock）
/// - return_modes（ABC）は上側タップで英語、下側タップで日本語の QWERTY へ戻る
final class FlickKeyView: UIView {
    let spec: KeySpec
    var onCommand: ((KeyCommand) -> Void)?

    private enum Face {
        case label
        case languageToggle
        case glyph(KeyGlyph)
    }

    private let lipView = UIView()
    private let faceView = UIView()
    private let centerLabel = UILabel()
    private let glyphView = KeyGlyphView()
    private let previewView = UIView()
    private let previewLabel = UILabel()
    private var guideLeft: UILabel?
    private var guideUp: UILabel?
    private var guideRight: UILabel?
    private var guideDown: UILabel?
    private let face: Face

    private var touchStart: CGPoint = .zero
    private var currentDirection: FlickDirection = .none
    private var isPressed = false
    private var isToggled = false
    private var languageIndicatorJapanese = true
    private var activeTouch: UITouch?

    private var repeatTimer: Timer?
    private var shiftHoldTimer: Timer?
    private var holdFired = false
    private var immediateFired = false

    private let selectionFeedback = UISelectionFeedbackGenerator()
    private static let keyFeedback = UIImpactFeedbackGenerator(style: .light)

    /// これ以上指を動かしたらフリックとみなす距離（pt）。
    private let flickThreshold: CGFloat = 10
    private let lipHeight: CGFloat = 2.5
    private let previewSide: CGFloat = 48
    private let cornerRadius: CGFloat = 10

    init(spec: KeySpec) {
        self.spec = spec
        switch spec.command {
        case .delete:
            face = .glyph(.delete)
        case .cursorLeft:
            face = .glyph(.arrowLeft)
        case .cursorRight:
            face = .glyph(.arrowRight)
        case .returnKey:
            face = .glyph(.enter)
        case .space:
            face = .glyph(.space)
        case .globe:
            face = .glyph(.globe)
        case .shift, .shiftLock:
            face = .glyph(.shift)
        default:
            face = spec.title == "あA" ? .languageToggle : .label
        }
        super.init(frame: .zero)
        setup()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        repeatTimer?.invalidate()
        shiftHoldTimer?.invalidate()
    }

    // MARK: - View setup

    private func setup() {
        clipsToBounds = false
        backgroundColor = .clear

        lipView.isUserInteractionEnabled = false
        lipView.layer.cornerRadius = cornerRadius
        lipView.layer.cornerCurve = .continuous
        addSubview(lipView)

        faceView.isUserInteractionEnabled = false
        faceView.layer.cornerRadius = cornerRadius
        faceView.layer.cornerCurve = .continuous
        faceView.layer.borderWidth = 1.0
        addSubview(faceView)

        centerLabel.textAlignment = .center
        centerLabel.numberOfLines = 1
        centerLabel.adjustsFontSizeToFitWidth = true
        centerLabel.minimumScaleFactor = 0.52
        centerLabel.lineBreakMode = .byClipping
        centerLabel.isUserInteractionEnabled = false

        glyphView.isHidden = true

        switch face {
        case .glyph(let glyph):
            glyphView.glyph = glyph
            glyphView.tint = MokoTheme.icon
            glyphView.isHidden = false
            faceView.addSubview(glyphView)
        case .languageToggle:
            centerLabel.font = .systemFont(ofSize: 18, weight: .semibold)
            faceView.addSubview(centerLabel)
            updateLanguageText()
        case .label:
            centerLabel.text = spec.title
            centerLabel.font = .systemFont(ofSize: resolvedTitleSize(), weight: .semibold)
            faceView.addSubview(centerLabel)
        }

        addGuideLabels()

        previewView.isHidden = true
        previewView.isUserInteractionEnabled = false
        previewView.backgroundColor = MokoTheme.textKeyFace
        previewView.layer.cornerRadius = 12
        previewView.layer.cornerCurve = .continuous
        previewView.layer.borderWidth = 1.6
        previewView.layer.borderColor = MokoTheme.icon.cgColor
        previewView.layer.shadowColor = UIColor(hex: 0x9A3A5F).cgColor
        previewView.layer.shadowOpacity = 0.25
        previewView.layer.shadowRadius = 6
        previewView.layer.shadowOffset = CGSize(width: 0, height: 3)
        addSubview(previewView)

        previewLabel.textColor = MokoTheme.ink
        previewLabel.textAlignment = .center
        previewLabel.adjustsFontSizeToFitWidth = true
        previewLabel.minimumScaleFactor = 0.5
        previewLabel.font = .systemFont(ofSize: 24, weight: .semibold)
        previewLabel.isUserInteractionEnabled = false
        previewView.addSubview(previewLabel)

        applyStyle()
    }

    private func resolvedTitleSize() -> CGFloat {
        if let custom = spec.titleSize {
            return custom
        }
        switch spec.style {
        case .text:
            return spec.title.count <= 1 ? 22 : 14
        case .control:
            return spec.title.count <= 1 ? 19 : 14
        case .accent:
            return spec.title.count <= 1 ? 19 : 15
        }
    }

    private func addGuideLabels() {
        if let left = spec.left {
            let label = makeGuideLabel(left)
            guideLeft = label
            faceView.addSubview(label)
        }
        if let up = spec.up {
            let label = makeGuideLabel(up)
            guideUp = label
            faceView.addSubview(label)
        }
        if let right = spec.right {
            let label = makeGuideLabel(right)
            guideRight = label
            faceView.addSubview(label)
        }
        if let down = spec.down {
            let label = makeGuideLabel(down)
            guideDown = label
            faceView.addSubview(label)
        }
    }

    private func makeGuideLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.text = text
        label.font = .systemFont(ofSize: 9, weight: .medium)
        label.textColor = MokoTheme.inkSoft
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        return label
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        let faceH = max(1, h - lipHeight)
        lipView.frame = CGRect(x: 0, y: lipHeight, width: w, height: h - lipHeight)
        faceView.frame = CGRect(x: 0, y: isPressed ? lipHeight : 0, width: w, height: faceH)
        layoutFaceContent(width: w, height: faceH)
        previewView.frame = CGRect(
            x: (w - previewSide) / 2,
            y: (h - previewSide) / 2 - 1,
            width: previewSide,
            height: previewSide
        )
    }

    /// 押し下げ時は面を下へ 2.5pt 沈める（リップへ重なる）。レイアウトを走らせず即座に反映する。
    private func applyPressedGeometry() {
        let w = bounds.width
        let h = bounds.height
        guard w > 0, h > 0 else { return }
        let faceH = max(1, h - lipHeight)
        faceView.frame = CGRect(x: 0, y: isPressed ? lipHeight : 0, width: w, height: faceH)
    }

    private func layoutFaceContent(width w: CGFloat, height h: CGFloat) {
        switch face {
        case .glyph(let glyph):
            if glyph == .space {
                let gw = min(max(0, w - 14), 48)
                glyphView.frame = CGRect(x: (w - gw) / 2, y: (h - 16) / 2, width: gw, height: 16)
            } else {
                let side = min(w, h) * 0.52
                glyphView.frame = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
            }
        case .label, .languageToggle:
            let yOffset: CGFloat = spec.hasFlicks ? 1 : 0
            centerLabel.frame = CGRect(x: 2, y: yOffset, width: max(0, w - 4), height: h)
        }
        if let label = guideLeft {
            let size = label.intrinsicContentSize
            label.frame = CGRect(x: 4, y: (h - size.height) / 2, width: size.width, height: size.height)
        }
        if let label = guideUp {
            let size = label.intrinsicContentSize
            label.frame = CGRect(x: (w - size.width) / 2, y: 1, width: size.width, height: size.height)
        }
        if let label = guideRight {
            let size = label.intrinsicContentSize
            label.frame = CGRect(x: w - size.width - 4, y: (h - size.height) / 2, width: size.width, height: size.height)
        }
        if let label = guideDown {
            let size = label.intrinsicContentSize
            label.frame = CGRect(x: (w - size.width) / 2, y: h - size.height - 1, width: size.width, height: size.height)
        }
    }

    // MARK: - State updates

    /// シフトで大文字表示に切り替えるときなど、中央のタイトルを更新する。
    func setCenterTitle(_ text: String) {
        switch face {
        case .label:
            if centerLabel.text != text {
                centerLabel.text = text
            }
        default:
            break
        }
    }

    /// シフト ON のような切り替え状態の見た目にする。
    func setToggled(_ on: Bool) {
        guard isToggled != on else { return }
        isToggled = on
        applyStyle()
    }

    /// あA の下線を現在の入力言語（日本語 / 英語）に合わせる。
    func setLanguageIndicator(japanese: Bool) {
        switch face {
        case .languageToggle:
            if languageIndicatorJapanese != japanese {
                languageIndicatorJapanese = japanese
                updateLanguageText()
            }
        default:
            break
        }
    }

    private func updateLanguageText() {
        let font = UIFont.systemFont(ofSize: 18, weight: .semibold)
        let jp = NSMutableAttributedString(string: "あ", attributes: [
            .font: font,
            .foregroundColor: MokoTheme.icon
        ])
        let en = NSMutableAttributedString(string: "A", attributes: [
            .font: font,
            .foregroundColor: MokoTheme.englishAccent
        ])
        let jpRange = NSRange(location: 0, length: jp.length)
        let enRange = NSRange(location: 0, length: en.length)
        if languageIndicatorJapanese {
            jp.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: jpRange)
            jp.addAttribute(.underlineColor, value: MokoTheme.icon, range: jpRange)
        } else {
            en.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: enRange)
            en.addAttribute(.underlineColor, value: MokoTheme.englishAccent, range: enRange)
        }
        let combined = NSMutableAttributedString()
        combined.append(jp)
        combined.append(en)
        centerLabel.attributedText = combined
    }

    private func applyStyle() {
        if isToggled {
            faceView.backgroundColor = isPressed ? MokoTheme.pressedFace : MokoTheme.toggledFace
            faceView.layer.borderColor = MokoTheme.toggledBorder.cgColor
            lipView.backgroundColor = MokoTheme.keyLipPressed
            glyphView.tint = MokoTheme.iconDeep
            glyphView.isActive = true
            centerLabel.textColor = MokoTheme.ink
            return
        }
        let faceColor: UIColor
        let borderColor: UIColor
        switch spec.style {
        case .text:
            faceColor = isPressed ? MokoTheme.pressedFace : MokoTheme.textKeyFace
            borderColor = isPressed ? MokoTheme.pressedBorder : MokoTheme.textKeyBorder
        case .control:
            faceColor = isPressed ? MokoTheme.pressedFace : MokoTheme.controlKeyFace
            borderColor = isPressed ? MokoTheme.pressedBorder : MokoTheme.controlKeyBorder
        case .accent:
            faceColor = isPressed ? MokoTheme.pressedFace : MokoTheme.accentKeyFace
            borderColor = isPressed ? MokoTheme.pressedBorder : MokoTheme.accentKeyBorder
        }
        faceView.backgroundColor = faceColor
        faceView.layer.borderColor = borderColor.cgColor
        lipView.backgroundColor = isPressed ? MokoTheme.keyLipPressed : MokoTheme.keyLip
        glyphView.tint = MokoTheme.icon
        glyphView.isActive = false
        centerLabel.textColor = MokoTheme.ink
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        activeTouch = touch
        touchStart = touch.location(in: self)
        currentDirection = .none
        holdFired = false
        immediateFired = false
        isPressed = true
        applyStyle()
        applyPressedGeometry()

        // 軽快な触覚フィードバック（指が触れた瞬間）。
        Self.keyFeedback.impactOccurred(intensity: 0.6)
        Self.keyFeedback.prepare()

        switch spec.command {
        case .delete:
            // 押した瞬間に 1 文字削除し、押しっぱなしで連続削除。
            startRepeatDelete()
            return
        case .returnModes:
            // Android の return_modes: 上側タップ=英語、下側タップ=日本語で QWERTY へ。
            immediateFired = true
            onCommand?(touchStart.y < bounds.height / 2 ? .returnEnglish : .returnJapanese)
            return
        case .shift:
            // タップは指が触れた瞬間に反映し、0.5 秒の長押しで Caps Lock へ昇格する。
            immediateFired = true
            onCommand?(.shift)
            startShiftHoldTimer()
            return
        default:
            break
        }
        if spec.hasFlicks {
            selectionFeedback.prepare()
            showPreview(spec.title)
            return
        }
        // 通常の文字・機能キーは離すのを待たず、触れた瞬間に実行する。
        immediateFired = true
        onCommand?(spec.command)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard spec.hasFlicks, let touch = touches.first, touch === activeTouch else { return }
        let point = touch.location(in: self)
        let direction = FlickKeyView.direction(
            dx: point.x - touchStart.x,
            dy: point.y - touchStart.y,
            threshold: flickThreshold
        )
        guard direction != currentDirection else { return }
        currentDirection = direction
        if direction == .none {
            previewLabel.text = spec.title
        } else {
            selectionFeedback.selectionChanged()
            selectionFeedback.prepare()
            if let label = spec.flickLabel(for: direction) {
                previewLabel.text = label
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, touch === activeTouch else { return }
        let direction = currentDirection
        let didHold = holdFired
        let alreadyFired = immediateFired
        let command = spec.command
        let releasePoint = touch.location(in: self)
        let isFlickKey = spec.hasFlicks
        endTouch()

        if isFlickKey {
            if direction != .none {
                if let label = spec.flickLabel(for: direction) {
                    onCommand?(.insert(label))
                }
            } else if !alreadyFired {
                onCommand?(command)
            }
            return
        }
        if case .delete = command {
            // touchesBegan で 1 回削除済み（連続削除はタイマー側で実行）
            return
        }
        if alreadyFired || didHold {
            return
        }
        if case .returnModes = command {
            onCommand?(releasePoint.y < bounds.height / 2 ? .returnEnglish : .returnJapanese)
            return
        }
        onCommand?(command)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouch()
    }

    private func endTouch() {
        activeTouch = nil
        isPressed = false
        currentDirection = .none
        holdFired = false
        immediateFired = false
        shiftHoldTimer?.invalidate()
        shiftHoldTimer = nil
        stopRepeatDelete()
        hidePreview()
        applyStyle()
        applyPressedGeometry()
    }

    private func startShiftHoldTimer() {
        shiftHoldTimer?.invalidate()
        let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
            guard let self = self, self.isPressed else { return }
            self.holdFired = true
            self.onCommand?(.shiftLock)
        }
        RunLoop.main.add(timer, forMode: .common)
        shiftHoldTimer = timer
    }

    private static func direction(dx: CGFloat, dy: CGFloat, threshold: CGFloat) -> FlickDirection {
        if abs(dx) < threshold && abs(dy) < threshold {
            return .none
        }
        if abs(dx) >= abs(dy) {
            return dx < 0 ? .left : .right
        }
        return dy < 0 ? .up : .down
    }

    // MARK: - Floating preview

    private func showPreview(_ text: String) {
        previewLabel.text = text
        previewView.isHidden = false
    }

    private func hidePreview() {
        if !previewView.isHidden {
            previewView.isHidden = true
        }
    }

    // MARK: - Hold-to-repeat delete

    private func startRepeatDelete() {
        stopRepeatDelete()
        onCommand?(.delete)
        let delayTimer = Timer(timeInterval: 0.45, repeats: false) { [weak self] _ in
            self?.beginFastDelete()
        }
        RunLoop.main.add(delayTimer, forMode: .common)
        repeatTimer = delayTimer
    }

    private func beginFastDelete() {
        guard isPressed else { return }
        repeatTimer?.invalidate()
        onCommand?(.delete)
        let timer = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in
            guard let self = self, self.isPressed else { return }
            self.onCommand?(.delete)
        }
        RunLoop.main.add(timer, forMode: .common)
        repeatTimer = timer
    }

    private func stopRepeatDelete() {
        repeatTimer?.invalidate()
        repeatTimer = nil
    }
}
