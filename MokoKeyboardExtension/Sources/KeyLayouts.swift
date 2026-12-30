import UIKit

/// 関門3b: Android 版 MokoKeyboard（v0.9.30）の KeyboardMode と同じ 3 モード。
enum KeyboardMode: Equatable {
    /// 日本語ローマ字 / 英語の QWERTY（Android KeyboardMode.QWERTY・既定）
    case qwerty
    /// 記号（Android KeyboardMode.SYMBOLS）
    case symbols
    /// 数字キーパッド（Android KeyboardMode.NUMERIC）
    case numeric
}

/// 1 つのキーが実行するコマンド。
enum KeyCommand {
    /// QWERTY の文字キー: 日本語なら Mozc へ 1 文字入力、英語なら直接入力（Shift 反映）
    case type(String)
    /// 記号・数字キー: 変換中があれば確定してから文字をそのまま挿入する
    case insert(String)
    /// 1 文字削除（押しっぱなしで連続削除）
    case delete
    /// 空白（日本語 QWERTY で変換中は先頭候補で確定、それ以外は半角スペース）
    case space
    /// 改行（変換中はプリエディットをそのまま確定）
    case returnKey
    /// あA: 日本語と英語を切り替えて QWERTY に戻る（Android switchLanguage）
    case toggleLanguage
    /// QWERTY へ戻る（言語はそのまま。Android RETURN_QWERTY_KEEP_LANGUAGE）
    case returnToQwerty
    /// return_modes キー: 上側は英語、下側は日本語で QWERTY へ（Android returnLanguage）
    case returnModes
    /// return_modes の上側（英語 QWERTY へ）
    case returnEnglish
    /// return_modes の下側（日本語 QWERTY へ）
    case returnJapanese
    /// 指定モードへ切り替え
    case switchMode(KeyboardMode)
    /// 次のキーボードへ（地球儀）
    case globe
    /// カーソルを左へ（変換中は直前の 1 文字を取り消す）
    case cursorLeft
    /// カーソルを右へ（変換中はプリエディットをそのまま確定）
    case cursorRight
    /// 英語 QWERTY のシフト（タップで 1 文字、2 回タップで大文字固定）
    case shift
    /// シフト長押し: 大文字固定（Caps Lock）
    case shiftLock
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
        /// 文字・数字・記号の入力キー（白）
        case text
        /// 操作キー（薄いグレー）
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

/// Android 版 KeyboardLayout.kt（v0.9.30 通常版）と同じ 3 モードのキー配列。
enum KeyboardLayouts {
    // MARK: - 共通

    private static let digitTitles = ["1", "2", "3", "4", "5", "6", "7", "8", "9", "0"]

    private static func letterSpec(_ letter: String, upper: Bool = false, size: CGFloat = 20) -> KeySpec {
        return KeySpec(
            title: upper ? letter.uppercased() : letter,
            command: .type(letter),
            style: .text,
            titleSize: size
        )
    }

    private static func symbolSpec(_ symbol: String, size: CGFloat = 18) -> KeySpec {
        return KeySpec(title: symbol, command: .insert(symbol), style: .text, titleSize: size)
    }

    /// v0.6.1: PC(QWERTY) 上段の数字 1〜0 も記号・数字キーと同じ .insert 経路にする。
    /// 日本語入力中でも変換中があれば確定して半角数字を確実に直接挿入する。
    private static func digitSpecs(size: CGFloat) -> [KeySpec] {
        return digitTitles.map { KeySpec(title: $0, command: .insert($0), style: .text, titleSize: size) }
    }

    // MARK: - QWERTY（Android KeyboardMode.QWERTY）

    static func qwertyRows(japanese: Bool, upper: Bool) -> [GridRow] {
        let row1: [KeySpec] = digitSpecs(size: 19)

        let row2Letters = ["q", "w", "e", "r", "t", "y", "u", "i", "o", "p"]
        let row2: [KeySpec] = row2Letters.map { letterSpec($0, upper: upper) }

        let row3Letters = ["a", "s", "d", "f", "g", "h", "j", "k", "l"]
        var row3: [KeySpec] = row3Letters.map { letterSpec($0, upper: upper) }
        row3.append(japanese
            ? KeySpec(title: "ー", command: .type("ー"), style: .text, titleSize: 18)
            : KeySpec(title: "-", command: .type("-"), style: .text, titleSize: 20))

        let row4Letters = ["z", "x", "c", "v", "b", "n", "m"]
        var row4: [KeySpec] = [
            KeySpec(title: "123", command: .switchMode(.numeric), style: .control, titleSize: 15)
        ]
        row4.append(contentsOf: row4Letters.map { letterSpec($0, upper: upper) })
        row4.append(KeySpec(title: "⌫", command: .delete, style: .control, titleSize: 19))
        let row4Weights: [CGFloat] = [1.3, 1, 1, 1, 1, 1, 1, 1, 1.3]

        // Android の日本語 2 番目は「貼付」（クリップボード）。iOS 未実装のため、
        // iOS で必須の地球儀キーをここに置く。英語側は Android どおり「⇧」。
        let secondKey: KeySpec = japanese
            ? KeySpec(title: "🌐", command: .globe, style: .control, titleSize: 17)
            : KeySpec(title: "⇧", command: .shift, style: .control, titleSize: 19)
        let row5: [KeySpec] = [
            KeySpec(title: "あA", command: .toggleLanguage, style: .control, titleSize: 15),
            secondKey,
            japanese
                ? KeySpec(title: "、", command: .type("、"), style: .text, titleSize: 18)
                : KeySpec(title: ",", command: .type(","), style: .text, titleSize: 20),
            KeySpec(title: "␣", command: .space, style: .control, titleSize: 20),
            japanese
                ? KeySpec(title: "。", command: .type("。"), style: .text, titleSize: 18)
                : KeySpec(title: ".", command: .type("."), style: .text, titleSize: 20),
            KeySpec(title: "←", command: .cursorLeft, style: .control, titleSize: 18),
            KeySpec(title: "→", command: .cursorRight, style: .control, titleSize: 18),
            KeySpec(title: "↵", command: .returnKey, style: .accent, titleSize: 18)
        ]
        let row5Weights: [CGFloat] = [1.3, 1, 1, 1.7, 1, 1, 1, 1.3]

        return [
            GridRow(specs: row1),
            GridRow(specs: row2),
            GridRow(specs: row3),
            GridRow(specs: row4, weights: row4Weights),
            GridRow(specs: row5, weights: row5Weights)
        ]
    }

    // MARK: - SYMBOLS（Android KeyboardMode.SYMBOLS）

    static func symbolsRows() -> [GridRow] {
        let row1: [KeySpec] = digitTitles.map { symbolSpec($0, size: 19) }

        let row2Symbols = ["@", "#", "$", "%", "&", "*", "-", "+", "(", ")"]
        let row2: [KeySpec] = row2Symbols.map { symbolSpec($0) }

        let row3Symbols = ["!", "?", ":", ";", "'", "\"", "/", "_", "="]
        var row3: [KeySpec] = row3Symbols.map { symbolSpec($0) }
        row3.append(KeySpec(title: "⌫", command: .delete, style: .control, titleSize: 19))

        let row4Symbols = ["[", "]", "{", "}", "<", ">", "\\", "|", "~"]
        var row4: [KeySpec] = row4Symbols.map { symbolSpec($0) }
        row4.append(KeySpec(title: "↵", command: .returnKey, style: .accent, titleSize: 18))

        // Android の「⋯」（ツールメニュー）は未実装のため、iOS 必須の地球儀キーを置く。
        let row5: [KeySpec] = [
            KeySpec(title: "ABC", command: .returnModes, style: .control, titleSize: 14),
            KeySpec(title: "123", command: .switchMode(.numeric), style: .control, titleSize: 15),
            symbolSpec(","),
            KeySpec(title: "␣", command: .space, style: .control, titleSize: 20),
            symbolSpec("."),
            KeySpec(title: "←", command: .cursorLeft, style: .control, titleSize: 18),
            KeySpec(title: "→", command: .cursorRight, style: .control, titleSize: 18),
            KeySpec(title: "🌐", command: .globe, style: .control, titleSize: 17)
        ]
        let row5Weights: [CGFloat] = [1.3, 1, 1, 1.7, 1, 1, 1, 1.3]

        return [
            GridRow(specs: row1),
            GridRow(specs: row2),
            GridRow(specs: row3),
            GridRow(specs: row4),
            GridRow(specs: row5, weights: row5Weights)
        ]
    }

    // MARK: - NUMERIC（Android KeyboardMode.NUMERIC）

    static func numericRows() -> [GridRow] {
        let row1: [KeySpec] = [
            KeySpec(title: "記号", command: .switchMode(.symbols), style: .control, titleSize: 14),
            symbolSpec("1", size: 22),
            symbolSpec("2", size: 22),
            symbolSpec("3", size: 22),
            KeySpec(title: "⌫", command: .delete, style: .control, titleSize: 19)
        ]
        let row2: [KeySpec] = [
            symbolSpec(":", size: 20),
            symbolSpec("4", size: 22),
            symbolSpec("5", size: 22),
            symbolSpec("6", size: 22),
            symbolSpec("-", size: 20)
        ]
        let row3: [KeySpec] = [
            KeySpec(title: "ABC", command: .returnModes, style: .control, titleSize: 14),
            symbolSpec("7", size: 22),
            symbolSpec("8", size: 22),
            symbolSpec("9", size: 22),
            KeySpec(title: "␣", command: .space, style: .control, titleSize: 20)
        ]
        // Android と同じくフリックはこの 3 キー（@ / 0 / ．）だけ。
        let row4: [KeySpec] = [
            KeySpec(title: "あA", command: .returnToQwerty, style: .control, titleSize: 15),
            KeySpec(title: "@", command: .insert("@"), left: "&", up: "~", right: "…", down: "_", style: .text, titleSize: 19),
            KeySpec(title: "0", command: .insert("0"), left: "+", up: "=", right: "%", down: "/", style: .text, titleSize: 22),
            KeySpec(title: "．", command: .insert("."), left: ",", up: "^", right: "#", down: "?", style: .text, titleSize: 19),
            KeySpec(title: "↵", command: .returnKey, style: .accent, titleSize: 18)
        ]
        return [
            GridRow(specs: row1),
            GridRow(specs: row2),
            GridRow(specs: row3),
            GridRow(specs: row4)
        ]
    }

    // MARK: - エントリ

    static func rows(for mode: KeyboardMode, japanese: Bool, upper: Bool = false) -> [GridRow] {
        switch mode {
        case .qwerty:
            return qwertyRows(japanese: japanese, upper: upper)
        case .symbols:
            return symbolsRows()
        case .numeric:
            return numericRows()
        }
    }
}
