import Cocoa

/// 候補ウインドウ用の静的な表示。リンクや画像の外部取得は行わない。
@MainActor
enum DictionaryMarkdown {
    static func render(_ source: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var inCode = false
        var paragraphBreak = false
        for line in source.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline) {
            var text = String(line)
            if text.hasPrefix("~~~") || text.hasPrefix("```") {
                inCode.toggle()
                continue
            }
            if text.isEmpty && !inCode {
                paragraphBreak = true
                continue
            }
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byCharWrapping
            style.lineSpacing = 2
            style.paragraphSpacingBefore = paragraphBreak ? 6 : 1
            paragraphBreak = false
            var size: CGFloat = 13
            var color = NSColor.labelColor
            let level = text.prefix(while: { $0 == "#" }).count
            let heading = !inCode && (1...6).contains(level) && text.dropFirst(level).first == " "
            if heading {
                text.removeFirst(level + 1)
                size = level == 1 ? 16 : 14
                style.paragraphSpacingBefore = result.length == 0 ? 0 : 7
                color = .controlAccentColor
            } else if !inCode && (text.hasPrefix("- ") || text.hasPrefix("* ") || text.hasPrefix("+ ")) {
                text = "•  " + text.dropFirst(2)
                style.headIndent = 14
            } else if !inCode && text.hasPrefix("> ") {
                text = "│ " + text.dropFirst(2)
                color = .secondaryLabelColor
                style.headIndent = 14
            }
            let parsed = inCode ? nil : try? AttributedString(markdown: text, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            let rich = parsed ?? AttributedString(text)
            if result.length > 0 { result.append(NSAttributedString(string: "\n")) }
            for run in rich.runs {
                let intent = run.inlinePresentationIntent ?? []
                let bold = heading || intent.contains(.stronglyEmphasized)
                let code = inCode || intent.contains(.code)
                var font = code ? NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
                    : NSFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
                if intent.contains(.emphasized) {
                    font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask)
                }
                var attrs: [NSAttributedString.Key: Any] = [
                    .font: font, .foregroundColor: color, .paragraphStyle: style
                ]
                if code { attrs[.backgroundColor] = NSColor.quaternaryLabelColor }
                if intent.contains(.strikethrough) { attrs[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                if run.link != nil { attrs[.foregroundColor] = NSColor.linkColor }
                result.append(NSAttributedString(string: String(rich[run.range].characters), attributes: attrs))
            }
        }
        return result
    }
}
