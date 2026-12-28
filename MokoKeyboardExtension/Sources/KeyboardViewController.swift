import UIKit

/// 関門3: 12 キーフリック日本語キーボード（Mozc 変換）。
///
/// - かな 12 キー（フリック + 方向プレビュー）、ABC、123 の 3 モード
/// - composingText（かなバッファ）を毎回 Mozc で変換し、候補バーへ表示・タップで確定
/// - 複数文節の候補は先頭文節だけを確定し、残りは composing のまま続ける
/// - 最上部に phys_footprint の 1 行（現在 / ピーク）を出し、App Group へ記録する
final class KeyboardViewController: UIInputViewController {
    // MARK: - Constants

    private static let maxComposingLength = 120

    /// 小゛゜ キー: 同じグループ内を 元 → 小文字 → 濁点 → 半濁点 → 元 の順に巡回する。
    private static let modifierGroups: [[Character]] = [
        ["あ", "ぁ"], ["い", "ぃ"], ["う", "ぅ", "ゔ"], ["え", "ぇ"], ["お", "ぉ"],
        ["か", "が"], ["き", "ぎ"], ["く", "ぐ"], ["け", "げ"], ["こ", "ご"],
        ["さ", "ざ"], ["し", "じ"], ["す", "ず"], ["せ", "ぜ"], ["そ", "ぞ"],
        ["た", "だ"], ["ち", "ぢ"], ["つ", "っ", "づ"], ["て", "で"], ["と", "ど"],
        ["は", "ば", "ぱ"], ["ひ", "び", "ぴ"], ["ふ", "ぶ", "ぷ"], ["へ", "べ", "ぺ"], ["ほ", "ぼ", "ぽ"],
        ["や", "ゃ"], ["ゆ", "ゅ"], ["よ", "ょ"],
        ["わ", "ゎ"]
    ]

    private static let modifierNext: [Character: Character] = {
        var map: [Character: Character] = [:]
        for group in KeyboardViewController.modifierGroups {
            for (index, character) in group.enumerated() {
                map[character] = group[(index + 1) % group.count]
            }
        }
        return map
    }()

    /// この拡張プロセスの初回表示だけを「起動時」として記録する。
    private static var hasRecordedLaunch = false

    // MARK: - State

    private let mozc = MozcEngine()
    private var agResolution: AppGroup.Resolution = AppGroup.resolve()
    private var refreshTimer: Timer?

    private var inputMode: KeyboardMode = .kana
    private var composingText: String = ""
    private var candidates: [String] = []
    private var isShifted = false
    private var hasMarkedTextInDocument = false

    // MARK: - Views

    private let memoryLabel = UILabel()
    private let preeditLabel = UILabel()
    private let candidateScroll = UIScrollView()
    private let candidateStack = UIStackView()
    private let keyGridView = KeyGridView()
    private var keyViews: [FlickKeyView] = []

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        configureLayout()
        rebuildKeyboard()
        agResolution = AppGroup.resolve()
        mozc.loadFromBundle()
        refreshMemory(isLaunch: !Self.hasRecordedLaunch)
        Self.hasRecordedLaunch = true
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        refreshMemory(isLaunch: false)
        startRefreshTimer()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopRefreshTimer()
        commitCompositionAsIs()
        mozc.reset()
    }

    deinit {
        refreshTimer?.invalidate()
    }

    // MARK: - Layout

    private func configureLayout() {
        view.backgroundColor = .secondarySystemBackground

        memoryLabel.translatesAutoresizingMaskIntoConstraints = false
        memoryLabel.font = .monospacedDigitSystemFont(ofSize: 9, weight: .regular)
        memoryLabel.textColor = .tertiaryLabel
        memoryLabel.textAlignment = .center
        memoryLabel.numberOfLines = 1
        memoryLabel.adjustsFontSizeToFitWidth = true
        memoryLabel.minimumScaleFactor = 0.6
        memoryLabel.text = "メモリ計測中…"

        preeditLabel.translatesAutoresizingMaskIntoConstraints = false
        preeditLabel.font = .systemFont(ofSize: 12, weight: .medium)
        preeditLabel.textColor = .label
        preeditLabel.textAlignment = .center
        preeditLabel.numberOfLines = 1
        preeditLabel.adjustsFontSizeToFitWidth = true
        preeditLabel.minimumScaleFactor = 0.7
        preeditLabel.text = ""

        candidateScroll.translatesAutoresizingMaskIntoConstraints = false
        candidateScroll.showsHorizontalScrollIndicator = false
        candidateScroll.alwaysBounceHorizontal = true

        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        candidateStack.axis = .horizontal
        candidateStack.alignment = .fill
        candidateStack.spacing = 4
        candidateScroll.addSubview(candidateStack)

        keyGridView.translatesAutoresizingMaskIntoConstraints = false
        keyGridView.backgroundColor = .clear

        view.addSubview(memoryLabel)
        view.addSubview(preeditLabel)
        view.addSubview(candidateScroll)
        view.addSubview(keyGridView)

        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 270)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true

        NSLayoutConstraint.activate([
            memoryLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 2),
            memoryLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            memoryLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),

            preeditLabel.topAnchor.constraint(equalTo: memoryLabel.bottomAnchor, constant: 1),
            preeditLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            preeditLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),

            candidateScroll.topAnchor.constraint(equalTo: preeditLabel.bottomAnchor, constant: 2),
            candidateScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            candidateScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            candidateScroll.heightAnchor.constraint(equalToConstant: 30),

            candidateStack.topAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.topAnchor),
            candidateStack.bottomAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.bottomAnchor),
            candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.leadingAnchor),
            candidateStack.trailingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.trailingAnchor),
            candidateStack.heightAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.heightAnchor),

            keyGridView.topAnchor.constraint(equalTo: candidateScroll.bottomAnchor, constant: 3),
            keyGridView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 3),
            keyGridView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -3),
            keyGridView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -3)
        ])
    }

    private func rebuildKeyboard() {
        let gridRows = KeyboardLayouts.rows(for: inputMode)
        keyViews.removeAll()
        var rows: [KeyGridView.Row] = []
        for gridRow in gridRows {
            var keys: [FlickKeyView] = []
            for spec in gridRow.specs {
                let key = FlickKeyView(spec: spec)
                key.onCommand = { [weak self] command in
                    self?.handle(command)
                }
                keyViews.append(key)
                keys.append(key)
            }
            rows.append(KeyGridView.Row(
                keys: keys,
                weights: gridRow.weights,
                horizontalInset: gridRow.horizontalInset
            ))
        }
        keyGridView.setRows(rows)
        updateShiftAppearance()
        updateReturnKeyTitle()
    }

    // MARK: - Memory strip

    private func refreshMemory(isLaunch: Bool) {
        let snapshot = MemoryProbe.current()
        guard let bytes = snapshot.primaryBytes else {
            memoryLabel.text = "メモリ計測不可"
            return
        }
        let info = FootprintLogStore.ExtensionInfo(
            groupIdentifier: agResolution.identifier,
            entitledGroups: agResolution.entitledGroups,
            mozcStatus: mozc.statusText
        )
        let sample = FootprintLogStore.recordSample(
            bytes: bytes,
            isLaunch: isLaunch,
            source: snapshot.source,
            extensionInfo: info
        )
        let megabyte = 1_048_576.0
        let peakBytes = sample.log.peakBytes ?? bytes
        var text = String(
            format: "現在 %.1fMB / ピーク %.1fMB",
            Double(bytes) / megabyte,
            Double(peakBytes) / megabyte
        )
        if !mozc.isReady {
            text += " / Mozc NG"
        }
        memoryLabel.text = text
    }

    private func startRefreshTimer() {
        guard refreshTimer == nil else { return }
        let timer = Timer(timeInterval: 2.0, repeats: true) { [weak self] _ in
            self?.refreshMemory(isLaunch: false)
        }
        RunLoop.main.add(timer, forMode: .common)
        refreshTimer = timer
    }

    private func stopRefreshTimer() {
        refreshTimer?.invalidate()
        refreshTimer = nil
    }

    // MARK: - Candidate bar

    private func renderCandidates() {
        for arranged in candidateStack.arrangedSubviews {
            candidateStack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        for (index, text) in candidates.enumerated() where !text.isEmpty {
            let button = UIButton(type: .system)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setTitle(text, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 15, weight: .regular)
            button.setTitleColor(.label, for: .normal)
            button.backgroundColor = .secondarySystemFill
            button.layer.cornerRadius = 6
            button.contentEdgeInsets = UIEdgeInsets(top: 2, left: 10, bottom: 2, right: 10)
            button.tag = index
            button.addTarget(self, action: #selector(tapCandidate(_:)), for: .touchUpInside)
            candidateStack.addArrangedSubview(button)
        }
        candidateScroll.setContentOffset(.zero, animated: false)
    }

    @objc private func tapCandidate(_ sender: UIButton) {
        commitCandidate(at: sender.tag)
    }

    // MARK: - Marked text / composing buffer

    private func setMarkedInDocument(_ text: String) {
        let length = (text as NSString).length
        textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: length, length: 0))
        hasMarkedTextInDocument = true
    }

    private func clearMarkedInDocument() {
        guard hasMarkedTextInDocument else { return }
        textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        hasMarkedTextInDocument = false
    }

    /// marked（下線付き）の入力を確定テキストへ置き換える。
    private func insertCommittedText(_ text: String) {
        guard !text.isEmpty else { return }
        if hasMarkedTextInDocument {
            let length = (text as NSString).length
            textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: length, length: 0))
            textDocumentProxy.unmarkText()
            hasMarkedTextInDocument = false
        } else {
            textDocumentProxy.insertText(text)
        }
    }

    private func resetComposingState() {
        composingText = ""
        candidates = []
        preeditLabel.text = ""
        renderCandidates()
        updateReturnKeyTitle()
    }

    /// composingText を marked text と Mozc の変換結果へ反映する。
    private func updateComposition() {
        guard !composingText.isEmpty else {
            clearMarkedInDocument()
            mozc.reset()
            resetComposingState()
            return
        }
        setMarkedInDocument(composingText)
        let (result, error) = mozc.convert(composingText, maxCandidates: 30)
        if let result = result {
            candidates = result.candidates
            preeditLabel.text = composingText
        } else {
            candidates = []
            let message = error ?? "不明"
            preeditLabel.text = "変換エラー: " + message
        }
        renderCandidates()
        updateReturnKeyTitle()
    }

    private func appendKana(_ text: String) {
        guard composingText.count < Self.maxComposingLength else { return }
        composingText += text
        updateComposition()
    }

    /// 小゛゜: 直前の 1 文字をグループ内で巡回させる（例: か→が→か, は→ば→ぱ→は, つ→っ→づ→つ）。
    private func applyModifierCycle() {
        guard !composingText.isEmpty else { return }
        var characters = Array(composingText)
        guard let last = characters.last else { return }
        guard let cycled = Self.modifierNext[last] else { return }
        characters[characters.count - 1] = cycled
        composingText = String(characters)
        updateComposition()
    }

    private func deleteComposingCharacter() {
        guard !composingText.isEmpty else { return }
        composingText.removeLast()
        if composingText.isEmpty {
            clearMarkedInDocument()
            mozc.reset()
            resetComposingState()
        } else {
            updateComposition()
        }
    }

    // MARK: - Commands

    private func handle(_ command: KeyCommand) {
        switch command {
        case .kana(let text):
            appendKana(text)
        case .insert(let text):
            if !composingText.isEmpty {
                commitCompositionAsIs()
            }
            if inputMode == .abc && isShifted {
                textDocumentProxy.insertText(text.uppercased())
                isShifted = false
                updateShiftAppearance()
            } else {
                textDocumentProxy.insertText(text)
            }
        case .delete:
            handleDelete()
        case .space:
            handleSpace()
        case .returnKey:
            handleReturn()
        case .cycleMode:
            cycleMode()
        case .switchMode(let mode):
            if mode != inputMode {
                switchMode(to: mode)
            }
        case .globe:
            if !composingText.isEmpty {
                commitCompositionAsIs()
            }
            advanceToNextInputMode()
        case .cursorLeft:
            handleCursorLeft()
        case .cursorRight:
            handleCursorRight()
        case .modifier:
            applyModifierCycle()
        case .shift:
            isShifted.toggle()
            updateShiftAppearance()
        }
    }

    private func handleDelete() {
        if !composingText.isEmpty {
            deleteComposingCharacter()
        } else {
            textDocumentProxy.deleteBackward()
        }
    }

    private func handleCursorLeft() {
        if !composingText.isEmpty {
            // かな入力中は直前の 1 文字を取り消す（入力のやり直し）
            deleteComposingCharacter()
        } else {
            textDocumentProxy.adjustTextPosition(byCharacterOffset: -1)
        }
    }

    private func handleCursorRight() {
        if !composingText.isEmpty {
            commitCompositionAsIs()
        } else {
            textDocumentProxy.adjustTextPosition(byCharacterOffset: 1)
        }
    }

    private func handleSpace() {
        if inputMode == .kana {
            if !composingText.isEmpty {
                // 変換: 先頭候補で確定する（候補が無ければ素の入力のまま確定）
                if !candidates.isEmpty {
                    commitCandidate(at: 0)
                } else {
                    commitCompositionAsIs()
                }
            } else {
                textDocumentProxy.insertText("　")
            }
        } else {
            textDocumentProxy.insertText(" ")
        }
    }

    private func handleReturn() {
        if !composingText.isEmpty {
            commitCompositionAsIs()
        } else {
            textDocumentProxy.insertText("\n")
        }
    }

    /// composingText（プリエディット）をそのまま確定する。
    private func commitCompositionAsIs() {
        guard !composingText.isEmpty else { return }
        let text = composingText
        insertCommittedText(text)
        mozc.reset()
        resetComposingState()
    }

    /// 候補をタップで確定する。複数文節なら先頭文節だけが確定し、残りは composing のまま続く。
    private func commitCandidate(at index: Int) {
        guard index >= 0, index < candidates.count else { return }
        let (outcome, error) = mozc.commitCandidate(at: index)
        guard let outcome = outcome else {
            let message = error ?? "不明"
            preeditLabel.text = "確定エラー: " + message
            return
        }
        insertCommittedText(outcome.text)
        if outcome.hasRemaining {
            // 残りの composing は Mozc のコンテキストにそのまま残っている。
            composingText = outcome.remainingPreedit
            candidates = outcome.remainingCandidates
            setMarkedInDocument(composingText)
            preeditLabel.text = composingText
            renderCandidates()
            updateReturnKeyTitle()
        } else {
            resetComposingState()
        }
    }

    private func switchMode(to mode: KeyboardMode) {
        if !composingText.isEmpty {
            commitCompositionAsIs()
        }
        inputMode = mode
        isShifted = false
        rebuildKeyboard()
    }

    private func cycleMode() {
        let next: KeyboardMode
        switch inputMode {
        case .kana:
            next = .abc
        case .abc:
            next = .numeric
        case .numeric:
            next = .kana
        }
        switchMode(to: next)
    }

    private func updateShiftAppearance() {
        for key in keyViews {
            switch key.spec.command {
            case .shift:
                key.setToggled(isShifted)
            case .insert(let text):
                if inputMode == .abc, text.count == 1, let character = text.first, character.isLetter {
                    key.setCenterTitle(isShifted ? String(character).uppercased() : text)
                }
            default:
                break
            }
        }
    }

    private func updateReturnKeyTitle() {
        let title = composingText.isEmpty ? "改行" : "確定"
        for key in keyViews {
            if case .returnKey = key.spec.command {
                key.setCenterTitle(title)
            }
        }
    }
}
