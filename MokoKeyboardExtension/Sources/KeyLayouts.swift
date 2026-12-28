import UIKit

/// 関門3: キーボードのモード（かな 12 キー / ABC / 123）。
enum KeyboardMode: Equatable {
    case kana
    case abc
    case numeric
}

/// 1 つのキー（またはフリック先）が実行するコマンド。
enum KeyCommand {
    /// かな入力: composing バッファへ追加して Mozc で変換し直す
    case kana(String)
    /// 直接入力: テキストをそのまま挿入する（ABC / 123 モード）
    case insert(String)
    /// 1 文字削除（押しっぱなしで連続削除）
    case delete
    /// 空白（かな入力中は先頭候補で確定＝変換）
    case space
    /// 改行（かな入力中は「確定」として素の入力を確定）
    case returnKey
    /// かな → ABC → 123 → かな の巡回
    case cycleMode
    /// 指定モードへ切り替え
    case switchMode(KeyboardMode)
    /// 次のキーボードへ（地球儀）
    case globe
    /// カーソルを左へ（かな入力中は直前の 1 文字を取り消す）
    case cursorLeft
    /// カーソルを右へ（かな入力中は素の入力を確定）
    case cursorRight
    /// 小゛゜: 直前の 1 文字を 小文字・濁点・半濁点 に巡回
    case modifier
    /// ABC のシフト
    case shift
}

/// フリックの方向。
enum FlickDirection: String {
    case none
    case left
    case up
    case right
    case down
}

/// キー 1 つ分の見た目と動作の定義。
struct KeySpec {
    enum Style: Equatable {
        /// かな・英数字の入力キー（白）
        case flick
        /// 記号・操作キー（薄いグレー）
        case control
        /// 改行・確定キー（青）
        case accent
    }

    let title: String
    let command: KeyCommand
    var left: String?
    var up: String?
    var right: String?
    var down: String?
    var style: Style
    var titleSize: CGFloat?

    init(
        title: String,
        command: KeyCommand,
        left: String? = nil,
        up: String? = nil,
        right: String? = nil,
        down: String? = nil,
        style: Style = .control,
        titleSize: CGFloat? = nil
    ) {
        self.title = title
        self.command = command
        self.left = left
        self.up = up
        self.right = right
        self.down = down
        self.style = style
        self.titleSize = titleSize
    }

    var hasFlicks: Bool {
        return left != nil || up != nil || right != nil || down != nil
    }

    func flickLabel(for direction: FlickDirection) -> String? {
        switch direction {
        case .left:
            return left
        case .up:
            return up
        case .right:
            return right
        case .down:
            return down
        case .none:
            return nil
        }
    }
}

/// 1 行分のキー定義（並びと幅の重み）。
struct GridRow {
    let specs: [KeySpec]
    let weights: [CGFloat]?
    let horizontalInset: CGFloat

    init(specs: [KeySpec], weights: [CGFloat]? = nil, horizontalInset: CGFloat = 0) {
        self.specs = specs
        self.weights = weights
        self.horizontalInset = horizontalInset
    }
}

/// 3 モード分のキー配列。
enum KeyboardLayouts {
    /// かな 12 キー: 左列 1.0 : 中央 3 列 1.45 : 右列 1.0
    private static let kanaColumnWeights: [CGFloat] = [1.0, 1.45, 1.45, 1.45, 1.0]

    // MARK: - かな（12 キー・フリック）

    static func kanaRows() -> [GridRow] {
        // フリックの向き: 左=い段 / 上=う段 / 右=え段 / 下=お段
        let row1: [KeySpec] = [
            KeySpec(title: "←", command: .cursorLeft, style: .control, titleSize: 20),
            KeySpec(title: "あ", command: .kana("あ"), left: "い", up: "う", right: "え", down: "お", style: .flick),
            KeySpec(title: "か", command: .kana("か"), left: "き", up: "く", right: "け", down: "こ", style: .flick),
            KeySpec(title: "さ", command: .kana("さ"), left: "し", up: "す", right: "せ", down: "そ", style: .flick),
            KeySpec(title: "⌫", command: .delete, style: .control, titleSize: 20)
        ]
        let row2: [KeySpec] = [
            KeySpec(title: "あ→A", command: .cycleMode, style: .control, titleSize: 13),
            KeySpec(title: "た", command: .kana("た"), left: "ち", up: "つ", right: "て", down: "と", style: .flick),
            KeySpec(title: "な", command: .kana("な"), left: "に", up: "ぬ", right: "ね", down: "の", style: .flick),
            KeySpec(title: "は", command: .kana("は"), left: "ひ", up: "ふ", right: "へ", down: "ほ", style: .flick),
            KeySpec(title: "→", command: .cursorRight, style: .control, titleSize: 20)
        ]
        let row3: [KeySpec] = [
            KeySpec(title: "🌐", command: .globe, style: .control, titleSize: 18),
            KeySpec(title: "ま", command: .kana("ま"), left: "み", up: "む", right: "め", down: "も", style: .flick),
            KeySpec(title: "や", command: .kana("や"), left: "「", up: "ゆ", right: "」", down: "よ", style: .flick),
            KeySpec(title: "ら", command: .kana("ら"), left: "り", up: "る", right: "れ", down: "ろ", style: .flick),
            KeySpec(title: "空白", command: .space, style: .control, titleSize: 14)
        ]
        let row4: [KeySpec] = [
            KeySpec(title: "記号", command: .switchMode(.numeric), style: .control, titleSize: 14),
            KeySpec(title: "小゛゜", command: .modifier, style: .flick, titleSize: 12),
            KeySpec(title: "わ", command: .kana("わ"), left: "を", up: "ん", right: "ー", down: "〜", style: .flick),
            KeySpec(title: "、", command: .kana("、"), left: "？", up: "。", right: "！", down: "・", style: .flick),
            KeySpec(title: "改行", command: .returnKey, style: .accent, titleSize: 15)
        ]
        return [
            GridRow(specs: row1, weights: kanaColumnWeights),
            GridRow(specs: row2, weights: kanaColumnWeights),
            GridRow(specs: row3, weights: kanaColumnWeights),
            GridRow(specs: row4, weights: kanaColumnWeights)
        ]
    }

    // MARK: - ABC（コンパクト QWERTY）

    static func abcRows() -> [GridRow] {
        let row1Letters = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
        let row2Letters = ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
        let row3Letters = ["z", "x", "c", "v", "b", "n", "m"]

        let row1: [KeySpec] = row1Letters.map { KeyboardLayouts.letterSpec($0) }
        let row2: [KeySpec] = row2Letters.map { KeyboardLayouts.letterSpec($0) }

        var row3: [KeySpec] = [
            KeySpec(title: "⇧", command: .shift, style: .control, titleSize: 17)
        ]
        row3.append(contentsOf: row3Letters.map { KeyboardLayouts.letterSpec($0) })
        row3.append(KeySpec(title: "⌫", command: .delete, style: .control, titleSize: 19))
        let row3Weights: [CGFloat] = [1.3, 1, 1, 1, 1, 1, 1, 1, 1.3]

        let row4: [KeySpec] = [
            KeySpec(title: "かな", command: .switchMode(.kana), style: .control, titleSize: 13),
            KeySpec(title: "123", command: .switchMode(.numeric), style: .control, titleSize: 15),
            KeySpec(title: "🌐", command: .globe, style: .control, titleSize: 17),
            KeySpec(title: "空白", command: .space, style: .control, titleSize: 14),
            KeySpec(title: "改行", command: .returnKey, style: .accent, titleSize: 15)
        ]

        return [
            GridRow(specs: row1),
            GridRow(specs: row2, horizontalInset: 0.05),
            GridRow(specs: row3, weights: row3Weights),
            GridRow(specs: row4, weights: [1.1, 0.95, 0.85, 2.1, 1.35])
        ]
    }

    private static func letterSpec(_ letter: String) -> KeySpec {
        return KeySpec(title: letter, command: .insert(letter), style: .flick, titleSize: 19)
    }

    // MARK: - 123（数字と記号）

    static func numericRows() -> [GridRow] {
        let row1Chars = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]
        let row2Chars = ["、", "。", "・", "ー", "〜", "！", "？", "（", "）", "「"]
        let row3Chars = ["」", "＠", "：", "／", "．", "−", "＋"]

        let row1: [KeySpec] = row1Chars.map { KeyboardLayouts.symbolSpec($0, size: 19) }
        let row2: [KeySpec] = row2Chars.map { KeyboardLayouts.symbolSpec($0, size: 17) }
        let row3: [KeySpec] = row3Chars.map { KeyboardLayouts.symbolSpec($0, size: 18) }

        let row4: [KeySpec] = [
            KeySpec(title: "かな", command: .switchMode(.kana), style: .control, titleSize: 13),
            KeySpec(title: "ABC", command: .switchMode(.abc), style: .control, titleSize: 14),
            KeySpec(title: "⌫", command: .delete, style: .control, titleSize: 19),
            KeySpec(title: "空白", command: .space, style: .control, titleSize: 14),
            KeySpec(title: "改行", command: .returnKey, style: .accent, titleSize: 15)
        ]

        return [
            GridRow(specs: row1),
            GridRow(specs: row2),
            GridRow(specs: row3, horizontalInset: 0.09),
            GridRow(specs: row4, weights: [1.05, 0.9, 1.0, 1.9, 1.25])
        ]
    }

    private static func symbolSpec(_ symbol: String, size: CGFloat) -> KeySpec {
        return KeySpec(title: symbol, command: .insert(symbol), style: .flick, titleSize: size)
    }

    static func rows(for mode: KeyboardMode) -> [GridRow] {
        switch mode {
        case .kana:
            return kanaRows()
        case .abc:
            return abcRows()
        case .numeric:
            return numericRows()
        }
    }
}
