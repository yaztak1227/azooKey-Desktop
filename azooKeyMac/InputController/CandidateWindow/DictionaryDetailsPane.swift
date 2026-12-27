import Cocoa

/// 候補一覧の行数や位置を変えず、入力先にフォーカスを残したまま詳細を表示する。
@MainActor
final class DictionaryDetailsPane: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let heading = NSTextField(labelWithString: "")
    private let icon = NSImageView()
    private let separator = NSBox()
    let scrollView = NSScrollView()
    private let body = NSTextField(wrappingLabelWithString: "")
    private var renderedMarkdown: String?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: true)
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isOpaque = false
        hasShadow = true
        backgroundColor = .clear
        let surface = NSVisualEffectView()
        surface.material = .popover
        surface.state = .active
        surface.wantsLayer = true
        surface.layer?.cornerRadius = 12
        surface.layer?.masksToBounds = true
        contentView = surface
        icon.image = NSImage(systemSymbolName: "book", accessibilityDescription: "辞書の詳細")
        icon.contentTintColor = .secondaryLabelColor
        heading.font = .systemFont(ofSize: 14, weight: .semibold)
        heading.lineBreakMode = .byTruncatingTail
        separator.boxType = .separator
        scrollView.hasVerticalScroller = true
        scrollView.scrollerStyle = .overlay
        scrollView.drawsBackground = false
        scrollView.documentView = body
        body.lineBreakMode = .byCharWrapping
        body.setAccessibilityLabel("辞書の詳細")
        surface.subviews = [icon, heading, separator, scrollView]
    }

    static func placement(beside anchor: CGRect, screen: CGRect, height: CGFloat) -> CGRect {
        let gap: CGFloat = 6
        let preferredWidth: CGFloat = 360
        let right = screen.maxX - anchor.maxX - gap
        let left = anchor.minX - screen.minX - gap
        let onRight = right >= preferredWidth || right >= left
        let width = max(0, min(preferredWidth, onRight ? right : left))
        let height = min(height, screen.height)
        return CGRect(x: onRight ? anchor.maxX + gap : anchor.minX - gap - width,
                      y: max(screen.minY, min(anchor.maxY, screen.maxY) - height),
                      width: width, height: height)
    }

    func show(markdown: String, word: String, beside anchor: NSWindow, screen: CGRect) {
        let width = Self.placement(beside: anchor.frame, screen: screen, height: 0).width
        guard width > 48 else { dismiss(); return }
        let changed = renderedMarkdown != markdown || heading.stringValue != word
        if changed {
            renderedMarkdown = markdown
            heading.stringValue = word
            body.attributedStringValue = DictionaryMarkdown.render(markdown)
        }
        let inner = width - 30
        let bounds = NSRect(x: 0, y: 0, width: inner, height: CGFloat.greatestFiniteMagnitude)
        let textHeight = ceil(body.cell?.cellSize(forBounds: bounds).height ?? 0)
        guard textHeight > 0 else { dismiss(); return }
        let target = Self.placement(beside: anchor.frame, screen: screen, height: min(320, textHeight + 58))
        if parent !== anchor {
            parent?.removeChildWindow(self)
            level = anchor.level
            setFrame(target, display: false)
            anchor.addChildWindow(self, ordered: .above)
        } else if frame != target {
            setFrame(target, display: false)
        }
        let height = target.height
        icon.frame = CGRect(x: 14, y: height - 27, width: 16, height: 16)
        heading.frame = CGRect(x: 36, y: height - 29, width: width - 48, height: 20)
        separator.frame = CGRect(x: 14, y: height - 38, width: width - 28, height: 1)
        scrollView.frame = CGRect(x: 13, y: 10, width: width - 18, height: max(1, height - 58))
        body.frame = CGRect(x: 0, y: 0, width: inner, height: textHeight)
        if changed { body.scroll(.zero) }
        if !isVisible { orderFront(nil) }
    }

    func scroll(pages: Int) {
        guard isVisible else { return }
        let clip = scrollView.contentView
        let amount = max(1, clip.bounds.height - 18) * CGFloat(pages)
        let target = clip.bounds.minY + amount
        let last = max(0, body.frame.height - clip.bounds.height)
        clip.scroll(to: NSPoint(x: 0, y: min(last, max(0, target))))
        scrollView.reflectScrolledClipView(clip)
    }

    func dismiss() {
        parent?.removeChildWindow(self)
        orderOut(nil)
        renderedMarkdown = nil
        heading.stringValue = ""
        body.stringValue = ""
    }
}
