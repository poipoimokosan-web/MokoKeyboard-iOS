import UIKit

/// 関門3b + v0.4: Android 版 MokoKeyboard（v0.9.30）と同じ配列・操作の日本語キーボード（Mozc 変換）。
///
/// - 既定は日本語 QWERTY（ローマ字入力）。モードは QWERTY / SYMBOLS / NUMERIC の 3 つ。
/// - 日本語 QWERTY の文字キーは Mozc へ 1 文字ずつ渡し、Mozc のプリエディット（かな・未確定ローマ字）と
///   候補を毎回作り直して marked text・候補バーへ反映する。英語時は直接入力。
/// - フリックは NUMERIC の @ / 0 / ． の 3 キーだけ（Android と同じ）。
/// - 複数文節の候補は先頭文節だけを確定し、残りは composing のまま続ける（moko_mozc_commit_ex）。
/// - 最上部に phys_footprint の 1 行（現在 / ピーク）を出し、App Group へ記録する。
/// - v0.4: 見た目は Android の SAKURA テーマ（淡いパステルピンクのグラデーション・ミルキーホワイトのキー・
///   ローズピンクのコード描画アイコン）。応答は候補チップの再利用・候補描画の差分更新・
///   メモリ計測のバックグラウンド化と書き込み間引きで速くしている。
final class KeyboardViewController: UIInputViewController {
    // MARK: - Constants

    private static let maxComposingLength = 120
    /// 1 打鍵ごとに Mozc から受け取る候補の上限（候補バーの表示と文字列確保を軽くする）。
    private static let candidateLimit: Int32 = 16
    /// App Group へのメモリ記録の書き込み間隔（秒）。画面表示は 2 秒ごとに更新しつつ、書き込みは間引く。
    private static let memoryPersistInterval: TimeInterval = 10.0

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
    private let memoryQueue = DispatchQueue(label: "jp.moko.keyboard.ios.memory", qos: .utility)
    private var memoryRefreshInFlight = false

    private var inputMode: KeyboardMode = .qwerty
    private var isJapanese: Bool = true
    private var composingText: String = ""
    private var candidates: [String] = []
    private var shiftState = ShiftState()
    private var hasMarkedTextInDocument = false
    private var markedTextCache: String = ""
    private var renderedCandidates: [String] = []
    private var renderedPreedit: String = ""
    private var rebuildScheduled = false

    // MARK: - Views

    private let backgroundGradient = CAGradientLayer()
    private let memoryLabel = UILabel()
    private let candidateBar = UIView()
    private let preeditLabel = UILabel()
    private let candidateScroll = UIScrollView()
    private let candidateStack = UIStackView()
    private var candidateButtons: [UIButton] = []
    private let keyGridView = KeyGridView()
    private var keyViews: [FlickKeyView] = []

    // MARK: - v0.6.0: 音声入力（オンデバイス音声認識。音声用の Web ビューは初回のマイク押下時だけ遅延生成し、待機中は再利用）
    private let dictation = DictationManager()
    private let dictationMicButton = UIButton(type: .custom)
    private let dictationMicGlyph = KeyGlyphView()
    private let dictationLabel = UILabel()
    private var dictationInsertedText = ""
    private var dictationCapabilityChecked = false
    private var dictationStatusSummary = "待機"

    // MARK: - Lifecycle

    override func viewDidLoad() {
        super.viewDidLoad()
        overrideUserInterfaceStyle = .light
        configureLayout()
        configureDictation()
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
        refreshDictationCapability()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        // 画面非表示は即座に音声入力を止めて音声用の Web ビューを破棄する（通常キー入力に持ち越さない）。
        dictation.cancel()
        stopRefreshTimer()
        // 消える前に最新値を 1 回だけ確実に書き込む。
        refreshMemory(isLaunch: false, forcePersist: true)
        commitCompositionAsIs()
        mozc.reset()
    }

    override func didReceiveMemoryWarning() {
        super.didReceiveMemoryWarning()
        // v0.6.0: メモリ警告時は待機中の音声用 Web ビューも含めて完全破棄する。
        dictation.cancel()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        backgroundGradient.frame = view.bounds
        CATransaction.commit()
    }

    deinit {
        refreshTimer?.invalidate()
        dictation.cancel()
    }

    // MARK: - Layout

    private func configureLayout() {
        view.backgroundColor = MokoTheme.backgroundTop
        backgroundGradient.colors = [
            MokoTheme.backgroundTop.cgColor,
            MokoTheme.backgroundMid.cgColor,
            MokoTheme.backgroundBottom.cgColor
        ]
        backgroundGradient.locations = [0.0, 0.45, 1.0]
        backgroundGradient.startPoint = CGPoint(x: 0.2, y: 0.0)
        backgroundGradient.endPoint = CGPoint(x: 0.8, y: 1.0)
        view.layer.insertSublayer(backgroundGradient, at: 0)

        memoryLabel.translatesAutoresizingMaskIntoConstraints = false
        memoryLabel.font = .monospacedDigitSystemFont(ofSize: 8.5, weight: .medium)
        memoryLabel.textColor = MokoTheme.memoryText
        memoryLabel.textAlignment = .left
        memoryLabel.numberOfLines = 1
        memoryLabel.adjustsFontSizeToFitWidth = true
        memoryLabel.minimumScaleFactor = 0.7
        memoryLabel.text = "メモリ計測中…"

        candidateBar.translatesAutoresizingMaskIntoConstraints = false
        candidateBar.backgroundColor = MokoTheme.candidateBarBackground
        candidateBar.layer.cornerRadius = 12
        candidateBar.layer.cornerCurve = .continuous
        candidateBar.layer.borderWidth = 0.8
        candidateBar.layer.borderColor = MokoTheme.candidateBarBorder.cgColor
        candidateBar.clipsToBounds = true

        preeditLabel.translatesAutoresizingMaskIntoConstraints = false
        preeditLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        preeditLabel.textColor = MokoTheme.ink
        preeditLabel.textAlignment = .left
        preeditLabel.numberOfLines = 1
        preeditLabel.adjustsFontSizeToFitWidth = true
        preeditLabel.minimumScaleFactor = 0.6
        preeditLabel.text = ""
        preeditLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        preeditLabel.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)

        candidateScroll.translatesAutoresizingMaskIntoConstraints = false
        candidateScroll.showsHorizontalScrollIndicator = false
        candidateScroll.alwaysBounceHorizontal = false
        candidateScroll.delaysContentTouches = false
        candidateScroll.canCancelContentTouches = true
        candidateScroll.isDirectionalLockEnabled = true

        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        candidateStack.axis = .horizontal
        candidateStack.alignment = .fill
        candidateStack.spacing = 5
        candidateScroll.addSubview(candidateStack)

        keyGridView.translatesAutoresizingMaskIntoConstraints = false
        keyGridView.backgroundColor = .clear

        dictationLabel.translatesAutoresizingMaskIntoConstraints = false
        dictationMicButton.translatesAutoresizingMaskIntoConstraints = false
        dictationMicGlyph.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(memoryLabel)
        view.addSubview(dictationLabel)
        view.addSubview(candidateBar)
        candidateBar.addSubview(preeditLabel)
        candidateBar.addSubview(candidateScroll)
        candidateBar.addSubview(dictationMicButton)
        dictationMicButton.addSubview(dictationMicGlyph)
        view.addSubview(keyGridView)

        // 数字列を含む 5 行 + 候補バーが収まる高さ（SE2 実機で確認する目安）。
        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 300)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true

        let preeditMaxWidth = preeditLabel.widthAnchor.constraint(
            lessThanOrEqualTo: candidateBar.widthAnchor,
            multiplier: 0.42
        )
        // 音声入力の状態・判定材料の案内（上部右側の 2 行）。
        let dictationLabelMaxWidth = dictationLabel.widthAnchor.constraint(
            lessThanOrEqualTo: view.widthAnchor,
            multiplier: 0.58
        )

        NSLayoutConstraint.activate([
            memoryLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 5),
            memoryLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            memoryLabel.trailingAnchor.constraint(equalTo: dictationLabel.leadingAnchor, constant: -4),
            memoryLabel.heightAnchor.constraint(equalToConstant: 11),

            dictationLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 1),
            dictationLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            dictationLabel.heightAnchor.constraint(equalToConstant: 22),
            dictationLabelMaxWidth,

            candidateBar.topAnchor.constraint(equalTo: dictationLabel.bottomAnchor, constant: 1),
            candidateBar.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 5),
            candidateBar.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -5),
            candidateBar.heightAnchor.constraint(equalToConstant: 34),

            preeditLabel.leadingAnchor.constraint(equalTo: candidateBar.leadingAnchor, constant: 10),
            preeditLabel.centerYAnchor.constraint(equalTo: candidateBar.centerYAnchor),
            preeditMaxWidth,

            dictationMicButton.trailingAnchor.constraint(equalTo: candidateBar.trailingAnchor, constant: -4),
            dictationMicButton.centerYAnchor.constraint(equalTo: candidateBar.centerYAnchor),
            dictationMicButton.widthAnchor.constraint(equalToConstant: 30),
            dictationMicButton.heightAnchor.constraint(equalToConstant: 26),

            dictationMicGlyph.centerXAnchor.constraint(equalTo: dictationMicButton.centerXAnchor),
            dictationMicGlyph.centerYAnchor.constraint(equalTo: dictationMicButton.centerYAnchor),
            dictationMicGlyph.widthAnchor.constraint(equalToConstant: 18),
            dictationMicGlyph.heightAnchor.constraint(equalToConstant: 18),

            candidateScroll.leadingAnchor.constraint(equalTo: preeditLabel.trailingAnchor, constant: 4),
            candidateScroll.trailingAnchor.constraint(equalTo: dictationMicButton.leadingAnchor, constant: -4),
            candidateScroll.topAnchor.constraint(equalTo: candidateBar.topAnchor, constant: 3),
            candidateScroll.bottomAnchor.constraint(equalTo: candidateBar.bottomAnchor, constant: -3),

            candidateStack.topAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.topAnchor),
            candidateStack.bottomAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.bottomAnchor),
            candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.leadingAnchor),
            candidateStack.trailingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.trailingAnchor),
            candidateStack.heightAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.heightAnchor),

            keyGridView.topAnchor.constraint(equalTo: candidateBar.bottomAnchor, constant: 3),
            keyGridView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 4),
            keyGridView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -4),
            keyGridView.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -4)
        ])
    }

    /// キー入力のコマンドから呼ばれる再構築は次の RunLoop ターンへ回す。
    /// 押しているキー自身の touchesBegan の途中でビューを解放せずに済み、
    /// 連続でモードを切り替えても 1 回だけ作り直す。
    private func scheduleRebuildKeyboard() {
        guard !rebuildScheduled else { return }
        rebuildScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.rebuildScheduled = false
            self.rebuildKeyboard()
        }
    }

    private func rebuildKeyboard() {
        let upper = shiftState.shifted && !isJapanese
        let gridRows = KeyboardLayouts.rows(for: inputMode, japanese: isJapanese, upper: upper)
        // 旧キーを先に外して解放してから新キーを作る（モード切替時の瞬間ピークを下げる）。
        keyGridView.setRows([])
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

    /// メモリ計測（task_info）と App Group への書き込みはバックグラウンドの直列キューで行う。
    /// メインスレッド（キー入力）を詰まらせないよう、画面のラベル更新だけを main に戻す。
    private func refreshMemory(isLaunch: Bool, forcePersist: Bool = false) {
        if memoryRefreshInFlight && !forcePersist {
            return
        }
        memoryRefreshInFlight = true
        let resolution = agResolution
        let mozcStatus = mozc.statusText
        let mozcReady = mozc.isReady
        let dictationStatus = dictationStatusSummary
        let persistInterval: TimeInterval = (isLaunch || forcePersist) ? 0 : Self.memoryPersistInterval
        memoryQueue.async { [weak self] in
            let snapshot = MemoryProbe.current()
            let labelText: String
            if let bytes = snapshot.primaryBytes {
                let info = FootprintLogStore.ExtensionInfo(
                    groupIdentifier: resolution.identifier,
                    entitledGroups: resolution.entitledGroups,
                    mozcStatus: mozcStatus,
                    dictationStatus: dictationStatus
                )
                let sample = FootprintLogStore.recordSample(
                    bytes: bytes,
                    isLaunch: isLaunch,
                    source: snapshot.source,
                    extensionInfo: info,
                    minPersistInterval: persistInterval
                )
                let megabyte = 1_048_576.0
                let peakBytes = sample.log.peakBytes ?? bytes
                var text = String(
                    format: "現在 %.1fMB / ピーク %.1fMB",
                    Double(bytes) / megabyte,
                    Double(peakBytes) / megabyte
                )
                if !mozcReady {
                    text += " / Mozc NG"
                }
                labelText = text
            } else {
                labelText = "メモリ計測不可"
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                if self.memoryLabel.text != labelText {
                    self.memoryLabel.text = labelText
                }
                self.memoryRefreshInFlight = false
            }
        }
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

    // MARK: - v0.6.0: 音声入力（オンデバイス音声認識）

    private func configureDictation() {
        dictationLabel.font = .systemFont(ofSize: 7.0, weight: .semibold)
        dictationLabel.textColor = MokoTheme.inkSoft
        dictationLabel.textAlignment = .right
        dictationLabel.numberOfLines = 2
        dictationLabel.lineBreakMode = .byCharWrapping
        dictationLabel.text = "音声: 待機"

        dictationMicButton.backgroundColor = MokoTheme.controlKeyFace
        dictationMicButton.layer.cornerRadius = 8
        dictationMicButton.layer.cornerCurve = .continuous
        dictationMicButton.layer.borderWidth = 0.9
        dictationMicButton.layer.borderColor = MokoTheme.controlKeyBorder.cgColor
        dictationMicButton.isExclusiveTouch = false
        dictationMicButton.addTarget(self, action: #selector(tapDictationMic), for: .touchUpInside)

        dictationMicGlyph.glyph = .microphone
        dictationMicGlyph.tint = MokoTheme.icon
        dictationMicGlyph.isUserInteractionEnabled = false

        dictation.onPhaseChange = { [weak self] phase in
            self?.dictationPhaseChanged(phase)
        }
        dictation.onTextChange = { [weak self] text in
            self?.applyDictationText(text)
        }
        dictation.onRecognitionEnded = { [weak self] in
            self?.dictationInsertedText = ""
        }
        refreshDictationCapability()
    }

    /// 判定材料（ja-JP recognizer / supportsOnDeviceRecognition / 音声認識・マイクの許可）を
    /// バックグラウンドで確認し、上部の小さな案内に出す。
    private func refreshDictationCapability() {
        memoryQueue.async { [weak self] in
            let snapshot = DictationCapability.snapshot()
            let guide = DictationCapability.compactGuide(for: snapshot)
            let blocking = DictationCapability.blockingReason(for: snapshot)
            let summary = blocking.map { "利用不可（\($0)）" } ?? "待機（v0.6.0・オンデバイス対応）"
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.dictationCapabilityChecked = true
                guard self.dictation.phase == .idle else { return }
                if self.dictationLabel.text != guide {
                    self.dictationLabel.text = guide
                }
                let changed = self.dictationStatusSummary != summary
                self.dictationStatusSummary = summary
                if changed {
                    self.persistDictationStatus()
                }
            }
        }
    }

    @objc private func tapDictationMic() {
        switch dictation.phase {
        case .preparing, .recording:
            dictation.stop()
        case .finishing:
            return
        case .idle, .unavailable:
            startDictation()
        }
    }

    private func startDictation() {
        if !composingText.isEmpty {
            commitCompositionAsIs()
        }
        dictationInsertedText = ""
        let snapshot = DictationCapability.snapshot()
        dictationCapabilityChecked = true
        if let reason = DictationCapability.blockingReason(for: snapshot) {
            // オンデバイス非対応・許可なしはサーバーへフォールバックせず、ここで失敗させる。
            dictationLabel.text = DictationCapability.compactGuide(for: snapshot)
            dictationStatusSummary = "利用不可（\(reason)）"
            persistDictationStatus()
            return
        }
        dictation.start(in: view)
    }

    private func dictationPhaseChanged(_ phase: DictationManager.Phase) {
        switch phase {
        case .idle:
            setDictationMicActive(false)
            dictationStatusSummary = "待機"
            if dictationCapabilityChecked {
                let snapshot = DictationCapability.snapshot()
                if DictationCapability.blockingReason(for: snapshot) == nil {
                    dictationStatusSummary = "待機（v0.6.0・オンデバイス対応）"
                } else {
                    dictationStatusSummary = "利用不可（\(DictationCapability.blockingReason(for: snapshot) ?? "不明")）"
                }
                dictationLabel.text = DictationCapability.compactGuide(for: snapshot)
            } else {
                dictationLabel.text = "音声: 待機"
            }
        case .preparing:
            setDictationMicActive(true)
            dictationLabel.text = "音声: 準備中…"
            dictationStatusSummary = dictationStatusWithDiagnostics("準備中")
        case .recording:
            setDictationMicActive(true)
            dictationLabel.text = "音声: 録音中（話し終えると自動停止）\nタップでも停止・オンデバイス認識・通信なし"
            dictationStatusSummary = dictationStatusWithDiagnostics("録音中（オンデバイス認識・話し終えると自動停止）")
        case .finishing:
            setDictationMicActive(false)
            dictationLabel.text = "音声: 確定中…"
            dictationStatusSummary = dictationStatusWithDiagnostics("確定中")
        case .unavailable(let reason):
            setDictationMicActive(false)
            dictationLabel.text = "音声: 利用不可（\(reason)）\n標準キーボードの地球儀→マイクを使ってください"
            dictationStatusSummary = dictationStatusWithDiagnostics("利用不可（\(reason)）")
        }
        persistDictationStatus()
    }

    /// v0.6.0: start() 時点の .appex 側 speechAuth / mic 生値を dictationStatus に添える。
    private func dictationStatusWithDiagnostics(_ base: String) -> String {
        let diagnostics = dictation.startDiagnostics
        return diagnostics.isEmpty ? base : "\(base) / \(diagnostics)"
    }

    private func setDictationMicActive(_ active: Bool) {
        dictationMicButton.backgroundColor = active ? MokoTheme.toggledFace : MokoTheme.controlKeyFace
        dictationMicButton.layer.borderColor = (active ? MokoTheme.toggledBorder : MokoTheme.controlKeyBorder).cgColor
        dictationMicGlyph.isActive = active
    }

    private func persistDictationStatus() {
        refreshMemory(isLaunch: false, forcePersist: true)
    }

    /// 音声入力の認識テキストを確定テキストとして挿入する（marked text は使わない）。
    /// 前回挿入分との共通接頭辞より後ろだけを削除・再挿入し、部分認識の重複挿入を防ぐ。
    private func applyDictationText(_ text: String) {
        guard dictation.isActive else { return }
        let oldChars = Array(dictationInsertedText)
        let newChars = Array(text)
        if oldChars == newChars { return }
        var common = 0
        let limit = min(oldChars.count, newChars.count)
        while common < limit && oldChars[common] == newChars[common] {
            common += 1
        }
        let deleteCount = oldChars.count - common
        if deleteCount > 0 {
            for _ in 0..<deleteCount {
                textDocumentProxy.deleteBackward()
            }
        }
        if common < newChars.count {
            textDocumentProxy.insertText(String(newChars[common...]))
        }
        dictationInsertedText = text
    }

    // MARK: - Candidate bar

    /// 候補チップのボタンは使い回す（毎打鍵で全 subview を作り直さない）。
    private func candidateButton(at index: Int) -> UIButton {
        while candidateButtons.count <= index {
            let button = UIButton(type: .system)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.titleLabel?.font = .systemFont(ofSize: 15, weight: .medium)
            button.setTitleColor(MokoTheme.ink, for: .normal)
            button.contentEdgeInsets = UIEdgeInsets(top: 0, left: 11, bottom: 0, right: 11)
            button.layer.cornerRadius = 8
            button.layer.cornerCurve = .continuous
            button.layer.borderWidth = 0.9
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.addTarget(self, action: #selector(tapCandidate(_:)), for: .touchUpInside)
            candidateButtons.append(button)
            candidateStack.addArrangedSubview(button)
        }
        return candidateButtons[index]
    }

    private func styleCandidate(_ button: UIButton, text: String, highlighted: Bool) {
        button.setTitle(text, for: .normal)
        button.titleLabel?.font = .systemFont(ofSize: 15, weight: highlighted ? .bold : .medium)
        button.setTitleColor(MokoTheme.ink, for: .normal)
        button.backgroundColor = highlighted ? MokoTheme.chipFirstFace : MokoTheme.chipFace
        button.layer.borderColor = (highlighted ? MokoTheme.chipFirstBorder : MokoTheme.chipBorder).cgColor
    }

    private func renderCandidates() {
        if candidates == renderedCandidates && composingText == renderedPreedit {
            return
        }
        renderedCandidates = candidates
        renderedPreedit = composingText
        if preeditLabel.text != composingText {
            preeditLabel.text = composingText
        }
        UIView.performWithoutAnimation {
            var poolIndex = 0
            for (index, text) in candidates.enumerated() where !text.isEmpty {
                let button = candidateButton(at: poolIndex)
                styleCandidate(button, text: text, highlighted: index == 0)
                button.tag = index
                if button.isHidden {
                    button.isHidden = false
                }
                poolIndex += 1
            }
            while poolIndex < candidateButtons.count {
                let button = candidateButtons[poolIndex]
                if !button.isHidden {
                    button.isHidden = true
                }
                poolIndex += 1
            }
        }
        if candidateScroll.contentOffset.x != 0 {
            candidateScroll.setContentOffset(.zero, animated: false)
        }
    }

    @objc private func tapCandidate(_ sender: UIButton) {
        if dictation.isActive {
            dictation.cancel()
        }
        commitCandidate(at: sender.tag)
    }

    // MARK: - Marked text / composing buffer

    private func setMarkedInDocument(_ text: String) {
        if hasMarkedTextInDocument && markedTextCache == text {
            return
        }
        let length = (text as NSString).length
        textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: length, length: 0))
        hasMarkedTextInDocument = true
        markedTextCache = text
    }

    private func clearMarkedInDocument() {
        guard hasMarkedTextInDocument else { return }
        textDocumentProxy.setMarkedText("", selectedRange: NSRange(location: 0, length: 0))
        hasMarkedTextInDocument = false
        markedTextCache = ""
    }

    /// marked（下線付き）の入力を確定テキストへ置き換える。
    private func insertCommittedText(_ text: String) {
        guard !text.isEmpty else { return }
        if hasMarkedTextInDocument {
            let length = (text as NSString).length
            textDocumentProxy.setMarkedText(text, selectedRange: NSRange(location: length, length: 0))
            textDocumentProxy.unmarkText()
            hasMarkedTextInDocument = false
            markedTextCache = ""
        } else {
            textDocumentProxy.insertText(text)
        }
    }

    private func resetComposingState() {
        composingText = ""
        candidates = []
        renderCandidates()
    }

    private func hideCandidateButtons() {
        for button in candidateButtons where !button.isHidden {
            button.isHidden = true
        }
    }

    /// Mozc の出力（プリエディット＝かな＋未確定ローマ字、候補）を marked text と候補バーへ反映する。
    private func applyEngineOutput(_ result: MozcEngine.ConversionResult?, error: String?) {
        guard let result = result else {
            composingText = ""
            candidates = []
            renderedCandidates = []
            renderedPreedit = "\u{0}"
            preeditLabel.text = "変換エラー: " + (error ?? "不明")
            clearMarkedInDocument()
            hideCandidateButtons()
            return
        }
        composingText = result.preedit
        candidates = result.candidates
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
        let (result, error) = mozc.input(text, maxCandidates: Self.candidateLimit)
        applyEngineOutput(result, error: error)
    }

    /// 変換中の最後の 1 文字を Mozc 自身に削除させる（未確定ローマ字は 1 文字、かなは 1 文字）。
    private func deleteComposingCharacter() {
        guard !composingText.isEmpty else { return }
        let (result, error) = mozc.backspace(maxCandidates: Self.candidateLimit)
        applyEngineOutput(result, error: error)
    }

    // MARK: - Commands

    private func handle(_ command: KeyCommand) {
        if dictation.isActive {
            // 音声入力中に通常キーが押されたら、即座に音声入力を止めてからキーを処理する。
            dictation.cancel()
        }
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
            // ブリッジは最大 30 件返すので、候補バーは通常時と同じ 16 件に絞る
            // （候補チップのプールが増え続けないようにする）。
            composingText = outcome.remainingPreedit
            candidates = Array(outcome.remainingCandidates.prefix(Int(Self.candidateLimit)))
            setMarkedInDocument(composingText)
            renderCandidates()
        } else {
            resetComposingState()
        }
    }

    private func setMode(_ mode: KeyboardMode) {
        guard mode != inputMode else { return }
        inputMode = mode
        scheduleRebuildKeyboard()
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
        scheduleRebuildKeyboard()
    }

    /// Android returnLanguage: 言語が違えば切り替え、同じなら QWERTY に戻すだけ。
    private func returnToQwerty(wantedJapanese: Bool?) {
        if let wanted = wantedJapanese, wanted != isJapanese {
            switchLanguage(to: wanted)
            return
        }
        inputMode = .qwerty
        shiftState.reset()
        scheduleRebuildKeyboard()
    }

    private func updateShiftAppearance() {
        let upper = shiftState.shifted && !isJapanese
        for key in keyViews {
            if key.spec.title == "あA" {
                key.setLanguageIndicator(japanese: isJapanese)
            }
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
