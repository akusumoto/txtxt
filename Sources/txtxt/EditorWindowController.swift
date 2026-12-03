import AppKit
import WebKit

/// One document window (= one native tab): the editor, a Markdown preview
/// over it, and a status bar.
final class EditorWindowController: NSWindowController, NSWindowDelegate, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate,
    NSToolbarDelegate, NSMenuItemValidation, WKNavigationDelegate, NSSearchFieldDelegate
{
    static let defaultFontSize: CGFloat = 12
    static let fontSizes: ClosedRange<CGFloat> = 8...48

    private var grid: MonospaceGrid
    private let layoutDelegate: GridLayoutManagerDelegate
    private let scrollView: NSScrollView
    private let lineNumbers: LineNumberRulerView
    private var textView: NSTextView { scrollView.documentView as! NSTextView }
    private let imageHandler = LocalImageSchemeHandler()
    private lazy var preview: WKWebView = {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(imageHandler, forURLScheme: LocalImageSchemeHandler.scheme)
        return WKWebView(frame: .zero, configuration: configuration)
    }()
    private let findField = NSSearchField()
    private let findBar = NSVisualEffectView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let modeControl = NSSegmentedControl(
        images: [
            NSImage(systemSymbolName: "pencil", accessibilityDescription: "Edit")!,
            NSImage(systemSymbolName: "eye", accessibilityDescription: "Preview")!,
        ],
        trackingMode: .selectOne,
        target: nil,
        action: nil
    )
    private static let modeItem = NSToolbarItem.Identifier("txtxt.mode")

    private var isPreviewing = false {
        didSet { updateMode() }
    }

    private var txtxtDocument: Document? { document as? Document }

    var text: String {
        get { textView.string }
        set {
            guard newValue != textView.string else { return }
            textView.string = newValue
            textDidChange()
        }
    }

    /// What File > Print prints: always the source text.
    var printableView: NSView { textView }

    init() {
        grid = MonospaceGrid(fontSize: Self.defaultFontSize)
        layoutDelegate = GridLayoutManagerDelegate(grid: grid)
        scrollView = grid.makeScrollableTextView(layoutDelegate: layoutDelegate)
        lineNumbers = LineNumberRulerView(scrollView: scrollView, grid: grid)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 820, height: 620),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        // txtxt is a single-window app: every document opens as a tab,
        // regardless of the system-wide "Prefer tabs" setting.
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "txtxt.document"
        window.toolbarStyle = .unified
        window.minSize = NSSize(width: 480, height: 320)
        super.init(window: window)
        window.delegate = self
        shouldCascadeWindows = true
        windowFrameAutosaveName = "txtxt.document"

        configureTextView()
        buildContent(in: window)
        buildToolbar(in: window)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    override var document: AnyObject? {
        didSet {
            guard let txtxtDocument else { return }
            text = txtxtDocument.storedText
            // Existing Markdown files open in Preview.
            isPreviewing = txtxtDocument.isMarkdown
            fileURLDidChange()
        }
    }

    /// Save As can turn a plain-text document into a Markdown one (or back).
    func fileURLDidChange() {
        let isMarkdown = txtxtDocument?.isMarkdown ?? false
        window?.toolbar?.items.first { $0.itemIdentifier == Self.modeItem }?.isHidden = !isMarkdown
        if !isMarkdown && isPreviewing {
            isPreviewing = false
        }
    }

    // MARK: Layout

    private func configureTextView() {
        let textView = textView
        textView.allowsUndo = true
        textView.usesFindBar = true
        textView.isIncrementalSearchingEnabled = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.textContainerInset = NSSize(width: 14, height: 14)
        textView.delegate = self
        textView.textStorage?.delegate = self
        // The ruler is ours; keep NSTextView from managing it.
        textView.usesRuler = false

        scrollView.verticalRulerView = lineNumbers
        scrollView.hasVerticalRuler = true
        scrollView.rulersVisible = true
    }

    private func buildContent(in window: NSWindow) {
        preview.navigationDelegate = self
        preview.isHidden = true

        findField.placeholderString = "Find"
        findField.delegate = self
        findBar.material = .popover
        findBar.blendingMode = .withinWindow
        findBar.wantsLayer = true
        findBar.layer?.cornerRadius = 8
        findBar.isHidden = true
        findField.translatesAutoresizingMaskIntoConstraints = false
        findBar.translatesAutoresizingMaskIntoConstraints = false
        findBar.addSubview(findField)

        statusLabel.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        statusLabel.textColor = .secondaryLabelColor

        let statusBar = NSVisualEffectView()
        statusBar.material = .titlebar
        statusBar.blendingMode = .withinWindow
        let separator = NSBox()
        separator.boxType = .separator

        let content = NSView()
        for view in [scrollView, preview, separator, statusBar, statusLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        statusBar.addSubview(statusLabel)
        for view in [scrollView, preview, separator, statusBar, findBar] as [NSView] {
            content.addSubview(view)
        }

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: content.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: separator.topAnchor),

            preview.topAnchor.constraint(equalTo: scrollView.topAnchor),
            preview.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            preview.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            preview.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),

            findBar.topAnchor.constraint(equalTo: preview.topAnchor, constant: 8),
            findBar.trailingAnchor.constraint(equalTo: preview.trailingAnchor, constant: -16),
            findBar.widthAnchor.constraint(equalToConstant: 260),
            findField.topAnchor.constraint(equalTo: findBar.topAnchor, constant: 6),
            findField.bottomAnchor.constraint(equalTo: findBar.bottomAnchor, constant: -6),
            findField.leadingAnchor.constraint(equalTo: findBar.leadingAnchor, constant: 6),
            findField.trailingAnchor.constraint(equalTo: findBar.trailingAnchor, constant: -6),

            separator.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: statusBar.topAnchor),

            statusBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            statusBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            statusBar.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            statusBar.heightAnchor.constraint(equalToConstant: 24),

            statusLabel.leadingAnchor.constraint(equalTo: statusBar.leadingAnchor, constant: 12),
            statusLabel.trailingAnchor.constraint(lessThanOrEqualTo: statusBar.trailingAnchor, constant: -12),
            statusLabel.centerYAnchor.constraint(equalTo: statusBar.centerYAnchor),
        ])
        window.contentView = content
    }

    private func buildToolbar(in window: NSWindow) {
        modeControl.target = self
        modeControl.action = #selector(modeControlChanged(_:))
        modeControl.setToolTip("Edit", forSegment: 0)
        modeControl.setToolTip("Preview", forSegment: 1)

        let toolbar = NSToolbar(identifier: "txtxt.toolbar")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        toolbar.allowsUserCustomization = false
        window.toolbar = toolbar
    }

    func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        [.flexibleSpace, Self.modeItem]
    }

    func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar)
    }

    func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier itemIdentifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        guard itemIdentifier == Self.modeItem else { return nil }
        let item = NSToolbarItem(itemIdentifier: itemIdentifier)
        item.label = "Mode"
        item.toolTip = "Switch between editing and the rendered preview"
        item.view = modeControl
        item.isHidden = !(txtxtDocument?.isMarkdown ?? false)
        return item
    }

    // MARK: Preview

    @objc func togglePreview(_ sender: Any?) {
        isPreviewing.toggle()
    }

    @objc private func modeControlChanged(_ sender: NSSegmentedControl) {
        isPreviewing = sender.selectedSegment == 1
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(togglePreview(_:)):
            menuItem.state = isPreviewing ? .on : .off
            return txtxtDocument?.isMarkdown ?? false
        case #selector(zoomIn(_:)):
            return grid.fontSize < Self.fontSizes.upperBound
        case #selector(zoomOut(_:)):
            return grid.fontSize > Self.fontSizes.lowerBound
        default:
            return true
        }
    }

    private func updateMode() {
        modeControl.selectedSegment = isPreviewing ? 1 : 0
        preview.isHidden = !isPreviewing
        if !isPreviewing { findBar.isHidden = true }
        if isPreviewing {
            imageHandler.directory = txtxtDocument?.fileURL?.deletingLastPathComponent()
            preview.loadHTMLString(MarkdownRenderer.page(from: text), baseURL: LocalImageSchemeHandler.baseURL)
            window?.makeFirstResponder(preview)
        } else {
            window?.makeFirstResponder(textView)
        }
    }

    /// Links open in the browser rather than replacing the preview.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard navigationAction.navigationType == .linkActivated, let url = navigationAction.request.url else {
            return .allow
        }
        NSWorkspace.shared.open(url)
        return .cancel
    }

    // MARK: Find

    /// The text view handles Find itself; the preview (a web view, which has
    /// no find UI on macOS) gets a small search field over its top corner.
    @objc func performFindPanelAction(_ sender: Any?) {
        guard isPreviewing else { return }
        let tag = (sender as? NSMenuItem)?.tag ?? NSTextFinder.Action.showFindInterface.rawValue
        switch NSTextFinder.Action(rawValue: tag) {
        case .nextMatch: findInPreview(backwards: false)
        case .previousMatch: findInPreview(backwards: true)
        default: showFindField()
        }
    }

    private func showFindField() {
        findBar.isHidden = false
        window?.makeFirstResponder(findField)
        findField.selectText(nil)
    }

    private func hideFindField() {
        findBar.isHidden = true
        preview.evaluateJavaScript("window.getSelection().removeAllRanges()")
        window?.makeFirstResponder(preview)
    }

    private func findInPreview(backwards: Bool) {
        let query = findField.stringValue
        guard !query.isEmpty else { return }
        let configuration = WKFindConfiguration()
        configuration.backwards = backwards
        configuration.wraps = true
        configuration.caseSensitive = false
        preview.find(query, configuration: configuration) { result in
            if !result.matchFound { NSSound.beep() }
        }
    }

    func controlTextDidChange(_ notification: Notification) {
        findInPreview(backwards: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard control === findField else { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            findInPreview(backwards: NSApp.currentEvent?.modifierFlags.contains(.shift) ?? false)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            hideFindField()
            return true
        default:
            return false
        }
    }

    // MARK: Zoom

    @objc func zoomIn(_ sender: Any?) {
        setFontSize(grid.fontSize + 1)
    }

    @objc func zoomOut(_ sender: Any?) {
        setFontSize(grid.fontSize - 1)
    }

    /// Per tab, like a browser's zoom; the preview scales along.
    private func setFontSize(_ size: CGFloat) {
        let size = min(max(size, Self.fontSizes.lowerBound), Self.fontSizes.upperBound)
        guard size != grid.fontSize else { return }
        grid = MonospaceGrid(fontSize: size)
        layoutDelegate.grid = grid
        lineNumbers.grid = grid

        let textView = textView
        textView.font = grid.baseFont
        textView.typingAttributes = grid.baseAttributes
        if let storage = textView.textStorage, let layoutManager = textView.layoutManager {
            let all = NSRange(location: 0, length: storage.length)
            // Attribute edits don't go through the undo manager, so the
            // document isn't marked edited.
            storage.beginEditing()
            grid.apply(to: storage, in: all)
            storage.endEditing()
            // Line heights come from the layout delegate, which the
            // attribute change alone doesn't cover (e.g. an empty document).
            layoutManager.invalidateLayout(forCharacterRange: all, actualCharacterRange: nil)
        }
        preview.pageZoom = size / Self.defaultFontSize
    }

    // MARK: Editing

    /// Route the text view's undo actions to the document's undo manager,
    /// which is what marks the document as edited (and lets Revert clear
    /// them).
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        txtxtDocument?.undoManager
    }

    func textDidChange(_ notification: Notification) {
        textDidChange()
    }

    private func textDidChange() {
        statusLabel.stringValue = TextStats(textView.string).summary
        lineNumbers.textDidChange()
        if isPreviewing { updateMode() }
    }

    /// Highlights the current line's number.
    func textViewDidChangeSelection(_ notification: Notification) {
        lineNumbers.redraw()
    }

    func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        // Attribute-only edits too: while composing with an IME, AppKit
        // follows each marked-text change with one that resets the font to
        // the typing attributes, which would leave the marked text in the
        // smaller fallback font until it's committed.
        grid.apply(to: textStorage, in: editedRange)
    }
}

/// The status bar's counts.
struct TextStats {
    let lines: Int
    let characters: Int

    init(_ text: String) {
        // Like most editors, a trailing newline doesn't start another line.
        let newlines = text.utf8.reduce(0) { $0 + ($1 == UInt8(ascii: "\n") ? 1 : 0) }
        lines = max(1, newlines + (text.isEmpty || text.hasSuffix("\n") ? 0 : 1))
        characters = text.count
    }

    var summary: String {
        "\(lines) \(lines == 1 ? "line" : "lines"), \(characters) \(characters == 1 ? "char" : "chars")"
    }
}

