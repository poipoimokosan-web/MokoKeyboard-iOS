import UIKit

/// 関門3b: Android 版 MokoKeyboard（v0.9.30）と同じ配列・操作の日本語キーボード（Mozc 変換）。
///
/// - 既定は日本語 QWERTY（ローマ字入力）。モードは QWERTY / SYMBOLS / NUMERIC の 3 つ。
/// - 日本語 QWERTY の文字キーは Mozc へ 1 文字ずつ渡し、Mozc のプリエディット（かな・未確定ローマ字）と
///   候補を毎回作り直して marked text・候補バーへ反映する。英語時は直接入力。
/// - フリックは NUMERIC の @ / 0 / ． の 3 キーだけ（Android と同じ）。
/// - 複数文節の候補は先頭文節だけを確定し、残りは composing のまま続ける（moko_mozc_commit_ex）。
/// - 最上部に phys_footprint の 1 行（現在 / ピーク）を出し、App Group へ記録する。
final class KeyboardViewController: UIInputViewController {
    // MARK: - Constants

    private static let maxComposingLength = 120

    /// 英語 QWERTY のシフト状態（Android ShiftState と同じ規則）。
    /// タップで 1 文字シフト、シフト中に 0.32 秒以内の 2 回タップまたは 0.5 秒の長押しで大文字固定。
    private struct ShiftState {
        private(set) var shifted = false
        private(set) var locked = false
        private var lastTap: TimeInterval?

        mutating func tap(now: TimeInterval) {
            if locked {
                reset()
                return
            }
            if shifted, let previous = lastTap, now - previous >= 0, now - previous <= 0.32 {
                locked = true
                lastTap = nil
            } else {
                shifted.toggle()
                lastTap = shifted ? now : nil
            }
        }

        mutating func lock() {
            shifted = true
            locked = true
            lastTap = nil
        }

        func output(_ text: String) -> String {
            let scalars = text.unicodeScalars
            guard scalars.count == 1, let scalar = scalars.first, scalar.isASCII else {
                return text
            }
            let value = scalar.value
            guard (value >= 65 && value <= 90) || (value >= 97 && value <= 122) else {
                return text
            }
            return shifted ? text.uppercased() : text.lowercased()
        }

        mutating func consume() {
            if !locked {
                shifted = false
            }
            lastTap = nil
        }

        mutating func reset() {
            shifted = false
            locked = false
            lastTap = nil
        }
    }

    /// この拡張プロセスの初回表示だけを「起動時」として記録する。
    private static var hasRecordedLaunch = false

    // MARK: - State

    private let mozc = MozcEngine()
    private var agResolution: AppGroup.Resolution = AppGroup.resolve()
    private var refreshTimer: Timer?

    private var inputMode: KeyboardMode = .qwerty
    private var isJapanese: Bool = true
    private var composingText: String = ""
    private var candidates: [String] = []
    private var shiftState = ShiftState()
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

        // 数字列を含む 5 行 + 候補バーが収まる高さ（SE2 実機で確認する目安）。
        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 300)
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
        let upper = shiftState.shifted && !isJapanese
        let gridRows = KeyboardLayouts.rows(for: inputMode, japanese: isJapanese, upper: upper)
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
    }

    /// Mozc の出力（プリエディット＝かな＋未確定ローマ字、候補）を marked text と候補バーへ反映する。
    private func applyEngineOutput(_ result: MozcEngine.ConversionResult?, error: String?) {
        guard let result = result else {
            candidates = []
            let message = error ?? "不明"
            preeditLabel.text = "変換エラー: " + message
            return
        }
        composingText = result.preedit
        candidates = result.candidates
        preeditLabel.text = composingText
        if composingText.isEmpty {
            clearMarkedInDocument()
            resetComposingState()
            return
        }
        setMarkedInDocument(composingText)
        renderCandidates()
    }

    /// 日本語 QWERTY の文字キー 1 つを Mozc へ送る（ローマ字→ひらがなは Mozc 自身が変換する）。
    private func appendReading(_ text: String) {
        guard composingText.count < Self.maxComposingLength else { return }
        let (result, error) = mozc.input(text, maxCandidates: 30)
        applyEngineOutput(result, error: error)
    }

    /// 変換中の最後の 1 文字を Mozc 自身に削除させる（未確定ローマ字は 1 文字、かなは 1 文字）。
    private func deleteComposingCharacter() {
        guard !composingText.isEmpty else { return }
        let (result, error) = mozc.backspace(maxCandidates: 30)
        applyEngineOutput(result, error: error)
    }

    // MARK: - Commands

    private func handle(_ command: KeyCommand) {
        switch command {
        case .type(let text):
            handleType(text)
        case .insert(let text):
            handleInsert(text)
        case .delete:
            handleDelete()
        case .space:
            handleSpace()
        case .returnKey:
            handleReturn()
        case .toggleLanguage:
            switchLanguage(to: !isJapanese)
        case .returnToQwerty:
            returnToQwerty(wantedJapanese: nil)
        case .returnModes:
            // ABC キーは FlickKeyView が上側/下側を見て .returnEnglish / .returnJapanese を送る。
            returnToQwerty(wantedJapanese: nil)
        case .returnEnglish:
            returnToQwerty(wantedJapanese: false)
        case .returnJapanese:
            returnToQwerty(wantedJapanese: true)
        case .switchMode(let mode):
            setMode(mode)
        case .globe:
            if !composingText.isEmpty {
                commitCompositionAsIs()
            }
            advanceToNextInputMode()
        case .cursorLeft:
            handleCursorLeft()
        case .cursorRight:
            handleCursorRight()
        case .shift:
            shiftState.tap(now: ProcessInfo.processInfo.systemUptime)
            updateShiftAppearance()
        case .shiftLock:
            shiftState.lock()
            updateShiftAppearance()
        }
    }

    /// QWERTY の文字キー。日本語なら Mozc へ 1 文字入力、英語なら Shift を反映して直接入力。
    private func handleType(_ text: String) {
        if isJapanese && inputMode == .qwerty {
            appendReading(text)
            return
        }
        let output = shiftState.output(text)
        textDocumentProxy.insertText(output)
        if shiftState.shifted {
            let oneShot = !shiftState.locked
            shiftState.consume()
            if oneShot {
                updateShiftAppearance()
            }
        }
    }

    /// 記号・数字キー。Android の commitLiteral と同じく、変換中は確定してから直接挿入する。
    private func handleInsert(_ text: String) {
        if !composingText.isEmpty {
            commitCompositionAsIs()
        }
        textDocumentProxy.insertText(text)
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
            // 変換中は直前の 1 文字を取り消して変換し直す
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
        if isJapanese && inputMode == .qwerty && !composingText.isEmpty {
            // 変換: 先頭候補で確定する（候補が無ければ素の入力のまま確定）
            if !candidates.isEmpty {
                commitCandidate(at: 0)
            } else {
                commitCompositionAsIs()
            }
            return
        }
        if !composingText.isEmpty {
            commitCompositionAsIs()
        }
        textDocumentProxy.insertText(" ")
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
            preeditLabel.text = "確定エラー: " + (error ?? "不明")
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
        } else {
            resetComposingState()
        }
    }

    private func setMode(_ mode: KeyboardMode) {
        guard mode != inputMode else { return }
        inputMode = mode
        rebuildKeyboard()
    }

    /// Android switchLanguage: 変換中を確定して言語を切り替え、QWERTY に戻る。
    private func switchLanguage(to wantedJapanese: Bool) {
        if !composingText.isEmpty {
            commitCompositionAsIs()
        }
        shiftState.reset()
        isJapanese = wantedJapanese
        inputMode = .qwerty
        mozc.reset()
        rebuildKeyboard()
    }

    /// Android returnLanguage: 言語が違えば切り替え、同じなら QWERTY に戻すだけ。
    private func returnToQwerty(wantedJapanese: Bool?) {
        if let wanted = wantedJapanese, wanted != isJapanese {
            switchLanguage(to: wanted)
            return
        }
        inputMode = .qwerty
        shiftState.reset()
        rebuildKeyboard()
    }

    private func updateShiftAppearance() {
        let upper = shiftState.shifted && !isJapanese
        for key in keyViews {
            switch key.spec.command {
            case .shift:
                key.setToggled(shiftState.shifted)
            case .type(let text):
                if inputMode == .qwerty && !isJapanese && Self.isAsciiLetter(text) {
                    key.setCenterTitle(upper ? text.uppercased() : text.lowercased())
                }
            default:
                break
            }
        }
    }

    private static func isAsciiLetter(_ text: String) -> Bool {
        let scalars = text.unicodeScalars
        guard scalars.count == 1, let scalar = scalars.first, scalar.isASCII else {
            return false
        }
        let value = scalar.value
        return (value >= 65 && value <= 90) || (value >= 97 && value <= 122)
    }
}
