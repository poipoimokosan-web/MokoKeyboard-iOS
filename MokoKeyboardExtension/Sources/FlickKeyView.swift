import UIKit

/// MokoKeyboard v0.4.1: Android 版 MokoKeyboard（SAKURA テーマ）に寄せたキー 1 つ分のビュー。
///
/// - 通常の文字・機能キーは指が触れた瞬間（touchesBegan）にコマンドを実行する（連打でも遅れない）
/// - NUMERIC の @ / 0 / ． の 3 キーだけはフリック方向を取るため、離した瞬間に実行する
/// - 押し下げは即座に淡いローズピンクへ沈み、UIImpactFeedbackGenerator（light）で軽く触覚を返す
/// - ⌫ は押しっぱなしで連続削除、⇧ は長押しで大文字固定（Caps Lock）
/// - return_modes（ABC）は上側タップで英語、下側タップで日本語の QWERTY へ戻る
/// - v0.4.1: フリック用プレビューと影はフリックを持つ 3 キーだけに遅延生成し、
///   選択ハプティクスは static 共有 1 個、ラベル・アイコンも必要な面だけ生成してメモリを軽くする。
///   触覚は入力コマンドの実行後に返し、新しいタッチが来たら前のタッチが残っていても必ず受け付ける。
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
    /// 文字キーの中央ラベル（.label / .languageToggle のときだけ生成）。
    private var centerLabel: UILabel?
    /// コード描画アイコン（.glyph のときだけ生成）。
    private var glyphView: KeyGlyphView?
    /// フリックキー（spec.hasFlicks）だけが使うフローティングプレビュー。遅延生成。
    private var previewView: UIView?
    private var previewLabel: UILabel?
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

    /// 選択ハプティクスは全キーで共有する（v0.4 までは 1 キーごとに生成していた）。
    private static let selectionFeedback = UISelectionFeedbackGenerator()
    private static let keyFeedback = UIImpactFeedbackGenerator(style: .light)

    /// これ以上指を動かしたらフリックとみなす距離（pt）。
    private let flickThreshold: CGFloat = 10
    private let lipHeight: CGFloat = 2.5
    private let previewSide: CGFloat = 48
    private let previewCornerRadius: CGFloat = 12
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
        // 1 タッチだけを追跡し、他のキーの同時タッチ（両手高速打鍵）はブロックしない。
        isMultipleTouchEnabled = false
        isExclusiveTouch = false
        clipsToBounds = false
        backgroundColor = .clear

        lipView.isUserInteractionEnabled = false
        lipView.layer.cornerRadius = cornerRadius
        // リップは面の下に 2.5pt だけ覗くので、角丸は通常の円弧で十分（連続角丸レイヤを減らす）。
        addSubview(lipView)

        faceView.isUserInteractionEnabled = false
        faceView.layer.cornerRadius = cornerRadius
        faceView.layer.cornerCurve = .continuous
        faceView.layer.borderWidth = 1.0
        addSubview(faceView)

        switch face {
        case .glyph(let glyph):
            let icon = KeyGlyphView()
            icon.glyph = glyph
            icon.tint = MokoTheme.icon
            faceView.addSubview(icon)
            glyphView = icon
        case .languageToggle:
            let label = makeCenterLabel()
            label.font = .systemFont(ofSize: 18, weight: .semibold)
            faceView.addSubview(label)
            centerLabel = label
            updateLanguageText()
        case .label:
            let label = makeCenterLabel()
            label.text = spec.title
            label.font = .systemFont(ofSize: resolvedTitleSize(), weight: .semibold)
            faceView.addSubview(label)
            centerLabel = label
        }

        addGuideLabels()

        // プレビュー＋影はフリックを持つキー（NUMERIC の @ / 0 / ． の 3 キー）だけに作る。
        if spec.hasFlicks {
            let preview = UIView()
            preview.isHidden = true
            preview.isUserInteractionEnabled = false
            preview.backgroundColor = MokoTheme.textKeyFace
            preview.layer.cornerRadius = previewCornerRadius
            preview.layer.cornerCurve = .continuous
            preview.layer.borderWidth = 1.6
            preview.layer.borderColor = MokoTheme.icon.cgColor
            preview.layer.shadowColor = UIColor(hex: 0x9A3A5F).cgColor
            preview.layer.shadowOpacity = 0.25
            preview.layer.shadowRadius = 6
            preview.layer.shadowOffset = CGSize(width: 0, height: 3)
            addSubview(preview)
            previewView = preview

            let label = UILabel()
            label.textColor = MokoTheme.ink
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.5
            label.font = .systemFont(ofSize: 24, weight: .semibold)
            label.isUserInteractionEnabled = false
            preview.addSubview(label)
            previewLabel = label
        }

        applyStyle()
    }

    private func makeCenterLabel() -> UILabel {
        let label = UILabel()
        label.textAlignment = .center
        label.numberOfLines = 1
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.52
        label.lineBreakMode = .byClipping
        label.isUserInteractionEnabled = false
        return label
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
        if let preview = previewView {
            preview.frame = CGRect(
                x: (w - previewSide) / 2,
                y: (h - previewSide) / 2 - 1,
                width: previewSide,
                height: previewSide
            )
            if preview.layer.shadowPath == nil {
                // shadowPath を固定して影のオフスクリーン計算を避ける（見た目はそのまま）。
                let path = UIBezierPath(
                    roundedRect: CGRect(x: 0, y: 0, width: previewSide, height: previewSide),
                    cornerRadius: previewCornerRadius
                )
                preview.layer.shadowPath = path.cgPath
            }
        }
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
            guard let glyphView = glyphView else { break }
            if glyph == .space {
                let gw = min(max(0, w - 14), 48)
                glyphView.frame = CGRect(x: (w - gw) / 2, y: (h - 16) / 2, width: gw, height: 16)
            } else {
                let side = min(w, h) * 0.52
                glyphView.frame = CGRect(x: (w - side) / 2, y: (h - side) / 2, width: side, height: side)
            }
        case .label, .languageToggle:
            let yOffset: CGFloat = spec.hasFlicks ? 1 : 0
            centerLabel?.frame = CGRect(x: 2, y: yOffset, width: max(0, w - 4), height: h)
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
            if let label = centerLabel, label.text != text {
                label.text = text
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
        guard let centerLabel = centerLabel else { return }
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
            glyphView?.tint = MokoTheme.iconDeep
            glyphView?.isActive = true
            centerLabel?.textColor = MokoTheme.ink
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
        glyphView?.tint = MokoTheme.icon
        glyphView?.isActive = false
        centerLabel?.textColor = MokoTheme.ink
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        // 前のタッチが終了通知を受け取れずに残っていた場合も、新しいタッチを必ず受け付ける。
        if activeTouch != nil {
            endTouch()
        }
        activeTouch = touch
        touchStart = touch.location(in: self)
        currentDirection = .none
        holdFired = false
        immediateFired = false
        isPressed = true
        applyStyle()
        applyPressedGeometry()

        switch spec.command {
        case .delete:
            // 押した瞬間に 1 文字削除し、押しっぱなしで連続削除。
            startRepeatDelete()
            fireKeyFeedback()
            return
        case .returnModes:
            // Android の return_modes: 上側タップ=英語、下側タップ=日本語で QWERTY へ。
            immediateFired = true
            onCommand?(touchStart.y < bounds.height / 2 ? .returnEnglish : .returnJapanese)
            fireKeyFeedback()
            return
        case .shift:
            // タップは指が触れた瞬間に反映し、0.5 秒の長押しで Caps Lock へ昇格する。
            immediateFired = true
            onCommand?(.shift)
            startShiftHoldTimer()
            fireKeyFeedback()
            return
        default:
            break
        }
        if spec.hasFlicks {
            showPreview(spec.title)
            Self.selectionFeedback.prepare()
            return
        }
        // 通常の文字・機能キーは離すのを待たず、触れた瞬間に実行する。
        immediateFired = true
        onCommand?(spec.command)
        // 軽快な触覚フィードバックは入力処理の後に返す（入力の反応を先に優先）。
        fireKeyFeedback()
    }

    /// 軽い押し下げハプティクス。入力コマンドの実行後に呼ぶ。
    private func fireKeyFeedback() {
        Self.keyFeedback.impactOccurred(intensity: 0.6)
        Self.keyFeedback.prepare()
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
            previewLabel?.text = spec.title
        } else {
            Self.selectionFeedback.selectionChanged()
            Self.selectionFeedback.prepare()
            if let label = spec.flickLabel(for: direction) {
                previewLabel?.text = label
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        if let active = activeTouch, touch !== active {
            // 追跡中とは別のタッチの終了通知で、新しいタッチを壊さない。
            return
        }
        guard activeTouch != nil else { return }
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
        if let active = activeTouch, let touch = touches.first, touch !== active {
            return
        }
        // キャンセル時は押下状態を必ずクリアする（次のタップを取りこぼさない）。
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
        guard let preview = previewView else { return }
        previewLabel?.text = text
        if preview.isHidden {
            preview.isHidden = false
        }
    }

    private func hidePreview() {
        if let preview = previewView, !preview.isHidden {
            preview.isHidden = true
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
