import UIKit

/// 関門1の最小キーボード拡張（空殻＋最小テスト入力）。
///
/// 目的は「キーボードとして切り替わり、1文字入力できること」と
/// 「phys_footprint を App Group に記録できること」の確認だけ。
/// 関門3のローマ字QWERTY配列や Mozc 変換はここには入れない。
final class KeyboardViewController: UIInputViewController {
    private let statusLabel = UILabel()
    private var refreshTimer: Timer?

    /// この拡張プロセスの初回表示だけを「起動時」として記録する。
    private static var hasRecordedLaunch = false

    override func viewDidLoad() {
        super.viewDidLoad()
        configureView()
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

        statusLabel.translatesAutoresizingMaskIntoConstraints = false
        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabel
        statusLabel.textAlignment = .center
        statusLabel.numberOfLines = 1
        statusLabel.adjustsFontSizeToFitWidth = true
        statusLabel.minimumScaleFactor = 0.6
        statusLabel.text = "メモリ計測中…"

        let keyStack = UIStackView()
        keyStack.translatesAutoresizingMaskIntoConstraints = false
        keyStack.axis = .horizontal
        keyStack.alignment = .fill
        keyStack.distribution = .fillEqually
        keyStack.spacing = 6

        let keys: [(title: String, action: Selector)] = [
            ("あ", #selector(tapHiragana)),
            ("A", #selector(tapLatin)),
            ("削除", #selector(tapDelete)),
            ("地球儀", #selector(tapGlobe))
        ]
        for key in keys {
            let button = UIButton(type: .system)
            button.translatesAutoresizingMaskIntoConstraints = false
            button.setTitle(key.title, for: .normal)
            button.titleLabel?.font = .systemFont(ofSize: 20, weight: .medium)
            button.setTitleColor(.label, for: .normal)
            button.backgroundColor = .tertiarySystemFill
            button.layer.cornerRadius = 8
            button.addTarget(self, action: key.action, for: .touchUpInside)
            keyStack.addArrangedSubview(button)
        }

        view.addSubview(statusLabel)
        view.addSubview(keyStack)

        let heightConstraint = view.heightAnchor.constraint(equalToConstant: 112)
        heightConstraint.priority = .defaultHigh
        heightConstraint.isActive = true

        NSLayoutConstraint.activate([
            statusLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            statusLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 10),
            statusLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -10),
            keyStack.topAnchor.constraint(equalTo: statusLabel.bottomAnchor, constant: 6),
            keyStack.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            keyStack.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),
            keyStack.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -8)
        ])
    }

    // MARK: - Memory log

    private func refreshMemory(isLaunch: Bool) {
        let snapshot = MemoryProbe.current()
        guard let bytes = snapshot.primaryBytes else {
            statusLabel.text = "メモリ計測不可"
            return
        }
        let log = FootprintLogStore.recordSample(bytes: bytes, isLaunch: isLaunch, source: snapshot.source)
        let megabyte = 1_048_576.0
        statusLabel.text = String(
            format: "現在 %.1fMB / ピーク %.1fMB（起動時 %.1fMB）",
            Double(bytes) / megabyte,
            Double(log.peakBytes ?? bytes) / megabyte,
            Double(log.launchBytes ?? bytes) / megabyte
        )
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

    // MARK: - Minimal test keys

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
}
