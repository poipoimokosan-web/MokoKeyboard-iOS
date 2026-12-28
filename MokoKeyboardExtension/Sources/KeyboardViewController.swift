import UIKit

/// 関門2の最小キーボード拡張。
///
/// - phys_footprint（現在／ピーク／起動時）を計測して App Group に記録する
/// - 拡張側から解決した App Group ID・Entitlements の一致状態・書き込み可否を表示する
/// - Mozc（libMozcEngine.a + mozc.data）の読み込み状態と短文／長文変換のテストを行う
final class KeyboardViewController: UIInputViewController {
    private let memoryLabel = UILabel()
    private let diagnosticsLabel = UILabel()
    private let preeditLabel = UILabel()
    private let candidateScroll = UIScrollView()
    private let candidateStack = UIStackView()
    private let mozc = MozcEngine()

    private var refreshTimer: Timer?
    private var agResolution: AppGroup.Resolution = AppGroup.resolve()
    private var lastWriteOK = false

    /// この拡張プロセスの初回表示だけを「起動時」として記録する。
    private static var hasRecordedLaunch = false

    private let shortReading = "せってい"
    private let longReading = "きょうはいいてんきですね。あしたはともだちといっしょにこうえんへでかけて、おべんとうをたべてから、しゃしんをたくさんとって、ゆうがたにはいえにかえって、よるはおんがくをききながらほんをよむよていです。たのしみです。"

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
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
    }

    deinit {
        refreshTimer?.invalidate()
    }

    // MARK: - Layout

    private func configureView() {
        view.backgroundColor = .secondarySystemBackground

        memoryLabel.translatesAutoresizingMaskIntoConstraints = false
        memoryLabel.font = .monospacedDigitSystemFont(ofSize: 10, weight: .regular)
        memoryLabel.textColor = .secondaryLabel
        memoryLabel.textAlignment = .center
        memoryLabel.numberOfLines = 1
        memoryLabel.adjustsFontSizeToFitWidth = true
        memoryLabel.minimumScaleFactor = 0.6
        memoryLabel.text = "メモリ計測中…"

        diagnosticsLabel.translatesAutoresizingMaskIntoConstraints = false
        diagnosticsLabel.font = .monospacedSystemFont(ofSize: 9, weight: .regular)
        diagnosticsLabel.textColor = .secondaryLabel
        diagnosticsLabel.textAlignment = .center
        diagnosticsLabel.numberOfLines = 2
        diagnosticsLabel.adjustsFontSizeToFitWidth = true
        diagnosticsLabel.minimumScaleFactor = 0.6
        diagnosticsLabel.text = "AG: —\nMozc: —"

        preeditLabel.translatesAutoresizingMaskIntoConstraints = false
        preeditLabel.font = .systemFont(ofSize: 11, weight: .regular)
        preeditLabel.textColor = .label
        preeditLabel.textAlignment = .center
        preeditLabel.numberOfLines = 1
        preeditLabel.adjustsFontSizeToFitWidth = true
        preeditLabel.minimumScaleFactor = 0.6
        preeditLabel.text = "短文／長文で変換テスト"

        candidateScroll.translatesAutoresizingMaskIntoConstraints = false
        candidateScroll.showsHorizontalScrollIndicator = false
        candidateScroll.alwaysBounceHorizontal = true

        candidateStack.translatesAutoresizingMaskIntoConstraints = false
        candidateStack.axis = .horizontal
        candidateStack.alignment = .fill
        candidateStack.spacing = 4

        candidateScroll.addSubview(candidateStack)

        let row1Keys: [(title: String, action: Selector)] = [
            ("あ", #selector(tapHiragana)),
            ("A", #selector(tapLatin)),
            ("削除", #selector(tapDelete)),
            ("地球儀", #selector(tapGlobe))
        ]
        let row2Keys: [(title: String, action: Selector)] = [
            ("短文", #selector(tapShortConversion)),
            ("長文", #selector(tapLongConversion)),
            ("連続10", #selector(tapRepeatTen)),
            ("リセット", #selector(tapReset))
        ]
        let row1 = makeKeyRow(row1Keys, fontSize: 18)
        let row2 = makeKeyRow(row2Keys, fontSize: 15)

        view.addSubview(memoryLabel)
        view.addSubview(diagnosticsLabel)
        view.addSubview(preeditLabel)
        view.addSubview(candidateScroll)
        view.addSubview(row1)
        view.addSubview(row2)

        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 212)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true

        NSLayoutConstraint.activate([
            memoryLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 4),
            memoryLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            memoryLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),

            diagnosticsLabel.topAnchor.constraint(equalTo: memoryLabel.bottomAnchor, constant: 1),
            diagnosticsLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            diagnosticsLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),

            preeditLabel.topAnchor.constraint(equalTo: diagnosticsLabel.bottomAnchor, constant: 1),
            preeditLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            preeditLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),

            candidateScroll.topAnchor.constraint(equalTo: preeditLabel.bottomAnchor, constant: 2),
            candidateScroll.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            candidateScroll.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            candidateScroll.heightAnchor.constraint(equalToConstant: 30),

            candidateStack.topAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.topAnchor),
            candidateStack.bottomAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.bottomAnchor),
            candidateStack.leadingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.leadingAnchor),
            candidateStack.trailingAnchor.constraint(equalTo: candidateScroll.contentLayoutGuide.trailingAnchor),
            candidateStack.heightAnchor.constraint(equalTo: candidateScroll.frameLayoutGuide.heightAnchor),

            row1.topAnchor.constraint(equalTo: candidateScroll.bottomAnchor, constant: 4),
            row1.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            row1.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            row1.heightAnchor.constraint(equalToConstant: 44),

            row2.topAnchor.constraint(equalTo: row1.bottomAnchor, constant: 4),
            row2.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 6),
            row2.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -6),
            row2.heightAnchor.constraint(equalToConstant: 44),
            row2.bottomAnchor.constraint(lessThanOrEqualTo: view.bottomAnchor, constant: -4)
        ])
    }

    private func makeKeyRow(_ keys: [(title: String, action: Selector)], fontSize: CGFloat) -> UIStackView {
        let stack = UIStackView()
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.axis = .horizontal
        stack.alignment = .fill
        stack.distribution = .fillEqually
        stack.spacing = 5
        for key in keys {
            let button = UIButton(type: .system)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setTitle(key.title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: fontSize, weight: .medium)
            button.setTitleColor(.label, for: .normal)
            button.backgroundColor = .tertiarySystemFill
            button.layer.cornerRadius = 7
            button.addTarget(self, action: key.action, for: .touchUpInside)
            stack.addArrangedSubview(button)
        }
        return stack
    }

    // MARK: - Memory / diagnostics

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
        lastWriteOK = sample.wrote
        let megabyte = 1_048_576.0
        memoryLabel.text = String(
            format: "現在 %.1fMB / ピーク %.1fMB（起動時 %.1fMB）",
            Double(bytes) / megabyte,
            Double(sample.log.peakBytes ?? bytes) / megabyte,
            Double(sample.log.launchBytes ?? bytes) / megabyte
        )
        updateDiagnosticsText()
    }

    private func updateDiagnosticsText() {
        let match = agResolution.entitlementStatus.shortText
        let write = lastWriteOK ? "OK" : "NG"
        let agLine = "AG: \(agResolution.identifier) [\(match)] 書込:\(write)"
        diagnosticsLabel.text = agLine + "\n" + mozc.statusText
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

    // MARK: - Candidates

    private func showCandidates(_ candidates: [String]) {
        for arranged in candidateStack.arrangedSubviews {
            candidateStack.removeArrangedSubview(arranged)
            arranged.removeFromSuperview()
        }
        if candidates.isEmpty {
            let label = UILabel()
            label.font = .systemFont(ofSize: 11, weight: .regular)
            label.textColor = .secondaryLabel
            label.text = "候補: なし"
            candidateStack.addArrangedSubview(label)
        } else {
            for (index, candidate) in candidates.enumerated() {
                let button = UIButton(type: .system)
                button.setTitle(candidate, for: .normal)
                button.titleLabel?.font = .systemFont(ofSize: 14, weight: .regular)
                button.setTitleColor(.label, for: .normal)
                button.backgroundColor = .secondarySystemFill
                button.layer.cornerRadius = 6
                button.contentEdgeInsets = UIEdgeInsets(top: 3, left: 8, bottom: 3, right: 8)
                button.tag = index
                button.addTarget(self, action: #selector(tapCandidate(_:)), for: .touchUpInside)
                candidateStack.addArrangedSubview(button)
            }
        }
        candidateScroll.setContentOffset(.zero, animated: false)
    }

    private func runConversion(_ reading: String, maxCandidates: Int32 = 30) {
        let (result, error) = mozc.convert(reading, maxCandidates: maxCandidates)
        if let result = result {
            showCandidates(result.candidates)
            let preview = result.preedit.isEmpty ? "（プリエディットなし）" : result.preedit
            preeditLabel.text = "入力: \(preview)"
        } else {
            showCandidates([])
            let message = error ?? "不明"
            preeditLabel.text = "変換エラー: \(message)"
        }
        refreshMemory(isLaunch: false)
    }

    // MARK: - Test keys

    @objc private func tapHiragana() {
        textDocumentProxy.insertText("あ")
        refreshMemory(isLaunch: false)
    }

    @objc private func tapLatin() {
        textDocumentProxy.insertText("A")
        refreshMemory(isLaunch: false)
    }

    @objc private func tapDelete() {
        textDocumentProxy.deleteBackward()
        refreshMemory(isLaunch: false)
    }

    @objc private func tapGlobe() {
        advanceToNextInputMode()
    }

    @objc private func tapShortConversion() {
        runConversion(shortReading)
    }

    @objc private func tapLongConversion() {
        runConversion(longReading, maxCandidates: 40)
    }

    @objc private func tapRepeatTen() {
        for _ in 0..<9 {
            _ = mozc.convert(shortReading, maxCandidates: 30)
        }
        runConversion(shortReading)
    }

    @objc private func tapReset() {
        mozc.reset()
        showCandidates([])
        preeditLabel.text = "短文／長文で変換テスト"
        refreshMemory(isLaunch: false)
    }

    @objc private func tapCandidate(_ sender: UIButton) {
        let index = sender.tag
        let (text, error) = mozc.commitCandidate(at: index)
        if let text = text {
            textDocumentProxy.insertText(text)
            preeditLabel.text = "確定: \(text)"
        } else {
            let message = error ?? "不明"
            preeditLabel.text = "確定エラー: \(message)"
        }
        showCandidates([])
        refreshMemory(isLaunch: false)
    }
}
