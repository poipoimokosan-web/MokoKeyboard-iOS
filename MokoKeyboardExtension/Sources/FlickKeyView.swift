import UIKit

/// 関門3b: Android 版 MokoKeyboard のキー 1 つ分のビュー。
///
/// - タップで spec.command を実行する
/// - NUMERIC の @ / 0 / ． の 3 キーだけはフリック（4 方向）に反応し、
///   押下中はキーの上にフローティングのプレビューを出す
/// - ⌫ は押しっぱなしで連続削除する
/// - ⇧ は長押しで大文字固定（Caps Lock）
/// - return_modes（ABC）は上側タップで英語、下側タップで日本語の QWERTY へ戻る
final class FlickKeyView: UIView {
    let spec: KeySpec
    var onCommand: ((KeyCommand) -> Void)?

    private let centerLabel = UILabel()
    private let previewView = UIView()
    private let previewLabel = UILabel()
    private var guideLabels: [UILabel] = []

    private var touchStart: CGPoint = .zero
    private var currentDirection: FlickDirection = .none
    private var isPressed = false
    private var isToggled = false

    private var repeatTimer: Timer?
    private var shiftHoldTimer: Timer?
    private var holdFired = false
    private let selectionFeedback = UISelectionFeedbackGenerator()

    /// これ以上指を動かしたらフリックとみなす距離（pt）。
    private let flickThreshold: CGFloat = 10

    init(spec: KeySpec) {
        self.spec = spec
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
        layer.cornerRadius = 6

        centerLabel.translatesAutoresizingMaskIntoConstraints = false
        centerLabel.text = spec.title
        centerLabel.textAlignment = .center
        centerLabel.numberOfLines = 1
        centerLabel.adjustsFontSizeToFitWidth = true
        centerLabel.minimumScaleFactor = 0.5
        centerLabel.isUserInteractionEnabled = false
        centerLabel.font = .systemFont(ofSize: resolvedTitleSize(), weight: .regular)
        addSubview(centerLabel)

        NSLayoutConstraint.activate([
            centerLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            centerLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: spec.hasFlicks ? 1 : 0),
            centerLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            centerLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2)
        ])

        if spec.hasFlicks {
            addGuideLabels()
        }

        previewView.isHidden = true
        previewView.isUserInteractionEnabled = false
        previewView.backgroundColor = .systemBackground
        previewView.layer.cornerRadius = 10
        previewView.layer.borderWidth = 1.5
        previewView.layer.borderColor = UIColor.systemBlue.cgColor
        previewView.layer.shadowColor = UIColor.black.cgColor
        previewView.layer.shadowOpacity = 0.22
        previewView.layer.shadowRadius = 6
        previewView.layer.shadowOffset = CGSize(width: 0, height: 3)
        addSubview(previewView)

        previewLabel.translatesAutoresizingMaskIntoConstraints = false
        previewLabel.textColor = .label
        previewLabel.textAlignment = .center
        previewLabel.adjustsFontSizeToFitWidth = true
        previewLabel.minimumScaleFactor = 0.5
        previewLabel.font = .systemFont(ofSize: 24, weight: .medium)
        previewView.addSubview(previewLabel)

        NSLayoutConstraint.activate([
            previewLabel.centerXAnchor.constraint(equalTo: previewView.centerXAnchor),
            previewLabel.centerYAnchor.constraint(equalTo: previewView.centerYAnchor),
            previewLabel.leadingAnchor.constraint(equalTo: previewView.leadingAnchor, constant: 3),
            previewLabel.trailingAnchor.constraint(equalTo: previewView.trailingAnchor, constant: -3)
        ])

        updateColors()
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
            addSubview(label)
            NSLayoutConstraint.activate([
                label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
                label.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        if let up = spec.up {
            let label = makeGuideLabel(up)
            addSubview(label)
            NSLayoutConstraint.activate([
                label.topAnchor.constraint(equalTo: topAnchor, constant: 2),
                label.centerXAnchor.constraint(equalTo: centerXAnchor)
            ])
        }
        if let right = spec.right {
            let label = makeGuideLabel(right)
            addSubview(label)
            NSLayoutConstraint.activate([
                label.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
                label.centerYAnchor.constraint(equalTo: centerYAnchor)
            ])
        }
        if let down = spec.down {
            let label = makeGuideLabel(down)
            addSubview(label)
            NSLayoutConstraint.activate([
                label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -2),
                label.centerXAnchor.constraint(equalTo: centerXAnchor)
            ])
        }
    }

    private func makeGuideLabel(_ text: String) -> UILabel {
        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = text
        label.font = .systemFont(ofSize: 9, weight: .regular)
        label.textColor = .secondaryLabel
        label.textAlignment = .center
        label.isUserInteractionEnabled = false
        guideLabels.append(label)
        return label
    }

    // MARK: - State updates

    /// シフトで大文字表示に切り替えるときなど、中央のタイトルを更新する。
    func setCenterTitle(_ text: String) {
        centerLabel.text = text
    }

    /// シフト ON のような切り替え状態の見た目にする。
    func setToggled(_ on: Bool) {
        isToggled = on
        updateColors()
    }

    private func updateColors() {
        if isPressed {
            backgroundColor = .systemGray4
        } else if isToggled {
            backgroundColor = .systemBlue
        } else {
            switch spec.style {
            case .text:
                backgroundColor = .systemBackground
            case .control:
                backgroundColor = .tertiarySystemFill
            case .accent:
                backgroundColor = .systemBlue
            }
        }
        if spec.style == .accent || isToggled {
            centerLabel.textColor = .white
        } else {
            centerLabel.textColor = .label
        }
    }

    // MARK: - Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first else { return }
        touchStart = touch.location(in: self)
        currentDirection = .none
        holdFired = false
        isPressed = true
        superview?.bringSubviewToFront(self)
        updateColors()

        if case .delete = spec.command {
            startRepeatDelete()
            return
        }
        if case .shift = spec.command {
            // Android と同じく 0.5 秒の長押しで大文字固定（Caps Lock）。
            shiftHoldTimer?.invalidate()
            let timer = Timer(timeInterval: 0.5, repeats: false) { [weak self] _ in
                guard let self = self, self.isPressed else { return }
                self.holdFired = true
                self.onCommand?(.shiftLock)
            }
            RunLoop.main.add(timer, forMode: .common)
            shiftHoldTimer = timer
        }
        if spec.hasFlicks {
            selectionFeedback.prepare()
            showPreview(spec.title)
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard let touch = touches.first, spec.hasFlicks else { return }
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
            if let label = spec.flickLabel(for: direction) {
                previewLabel.text = label
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        let wasPressed = isPressed
        let direction = currentDirection
        let command = spec.command
        let flicked = spec.flickLabel(for: direction)
        let releasePoint = touches.first?.location(in: self) ?? .zero
        let didHold = holdFired
        endTouch()

        guard wasPressed else { return }
        if case .delete = command {
            // touchesBegan で 1 回削除済み（連続削除はタイマー側で実行）
            return
        }
        if didHold {
            // 長押しで実行済み（⇧ の Caps Lock）
            return
        }
        if direction != .none {
            if let label = flicked {
                onCommand?(.insert(label))
            }
            return
        }
        if case .returnModes = command {
            // Android の return_modes: 上側タップ=英語、下側タップ=日本語で QWERTY へ。
            onCommand?(releasePoint.y < bounds.height / 2 ? .returnEnglish : .returnJapanese)
            return
        }
        onCommand?(command)
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        endTouch()
    }

    private func endTouch() {
        isPressed = false
        currentDirection = .none
        holdFired = false
        shiftHoldTimer?.invalidate()
        shiftHoldTimer = nil
        stopRepeatDelete()
        hidePreview()
        updateColors()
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
        let side: CGFloat = 48
        previewView.frame = CGRect(
            x: (bounds.width - side) / 2,
            y: (bounds.height - side) / 2 - 2,
            width: side,
            height: side
        )
        previewView.isHidden = false
    }

    private func hidePreview() {
        previewView.isHidden = true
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
