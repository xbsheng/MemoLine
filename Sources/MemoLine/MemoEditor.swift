import AppKit
import SwiftUI

/// The little window a memo is written in. It hangs just under the line, on
/// the card it belongs to, and saves on every keystroke: closing it any way
/// at all keeps the text.
final class MemoEditor: NSObject, NSWindowDelegate {
    static let shared = MemoEditor()

    private static let size = NSSize(width: 340, height: 250)

    private var window: NSWindow?
    private var session: UUID?
    private var close: (() -> Void)?
    private weak var textView: MemoInputView?

    /// Opens the editor under the line. `top` is the bottom edge of the line
    /// panel, `centerX` the middle of the card, both in screen coordinates.
    func edit(_ memo: Memo, line: Line, top: CGFloat, centerX: CGFloat, screen: NSRect,
              commit: @escaping (String) -> Void,
              paper: @escaping (Paper) -> Void,
              close: @escaping () -> Void) {
        textView?.unmarkText()
        let session = UUID()
        self.session = session
        self.close = close

        let host = NSHostingView(rootView: EditorView(
            line: line,
            text: memo.text,
            paper: memo.paper,
            onCommit: { [weak self] text in
                guard self?.session == session else { return }
                commit(text)
            },
            onPaper: { [weak self] choice in
                guard self?.session == session else { return }
                paper(choice)
            },
            onInstall: { [weak self] textView in
                guard self?.session == session else { return }
                self?.textView = textView
            },
            onClose: { [weak self] in
                guard self?.session == session else { return }
                self?.closeFromInside()
            }))
        host.frame = NSRect(origin: .zero, size: Self.size)

        let window = self.window ?? makeWindow()
        window.setContentSize(Self.size)
        window.contentView = host
        self.window = window

        place(top: top, centerX: centerX, screen: screen)
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    func place(top: CGFloat, centerX: CGFloat, screen: NSRect) {
        guard let window else { return }
        let inset = screen.insetBy(dx: 12, dy: 12)
        let x = max(inset.minX, min(centerX - window.frame.width / 2, inset.maxX - window.frame.width))
        let y = max(inset.minY, min(top - 12 - window.frame.height, inset.maxY - window.frame.height))
        window.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func finishComposition() {
        textView?.unmarkText()
    }

    /// The Done button and Escape both come here.
    func closeFromInside() {
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window, (notification.object as? NSWindow) === window else { return }
        textView?.unmarkText()
        textView = nil
        let close = self.close
        self.close = nil
        session = nil
        window.contentView = nil
        close?()
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: Self.size),
                              styleMask: [.titled, .closable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.title = L("Memo")
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.delegate = self
        return window
    }
}

/// A sheet of paper with the text on it, and the palette along the bottom.
private struct EditorView: View {
    @ObservedObject var line: Line
    let text: String
    @State private var paper: Paper
    let onCommit: (String) -> Void
    let onPaper: (Paper) -> Void
    let onClose: () -> Void
    let onInstall: (MemoInputView) -> Void

    init(line: Line, text: String, paper: Paper,
         onCommit: @escaping (String) -> Void,
         onPaper: @escaping (Paper) -> Void,
         onInstall: @escaping (MemoInputView) -> Void, onClose: @escaping () -> Void) {
        self.line = line
        self.text = text
        _paper = State(initialValue: paper)
        self.onCommit = onCommit
        self.onPaper = onPaper
        self.onClose = onClose
        self.onInstall = onInstall
    }

    var body: some View {
        VStack(spacing: 0) {
            MemoTextView(text: text, onCommit: onCommit, onDone: onClose, onInstall: onInstall)
                .padding(.horizontal, 8)
                .padding(.top, 6)

            HStack(spacing: 8) {
                ForEach(Paper.allCases) { choice in
                    Button { paper = choice; onPaper(choice) } label: {
                        Circle()
                            .fill(choice.color)
                            .frame(width: 17, height: 17)
                            .overlay(Circle().strokeBorder(Color.black.opacity(0.18), lineWidth: 0.5))
                            .overlay {
                                if paper == choice {
                                    Circle().strokeBorder(Color.primary.opacity(0.65), lineWidth: 1.5)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .help(choice.name)
                }

                Spacer(minLength: 8)

                Text(line.storageStatus == .ready ? L("Saved as you type") : L("Changes are not saved"))
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                Button(L("Done")) { onClose() }
                    .keyboardShortcut(.return, modifiers: .command)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.045))
        }
        .background(paper.color)
        .onExitCommand { onClose() }
    }
}

/// The text itself, hand-built. SwiftUI's `TextEditor` insists on the system
/// scroll bar with its light trough, which reads as a stray stripe down the
/// paper. Here the trough is transparent and only the thin knob is left.
private struct MemoTextView: NSViewRepresentable {
    let text: String
    let onCommit: (String) -> Void
    let onDone: () -> Void
    let onInstall: (MemoInputView) -> Void

    static let font = NSFont.systemFont(ofSize: 14)
    static let ink = NSColor(srgbRed: 0.16, green: 0.15, blue: 0.14, alpha: 1)

    func makeCoordinator() -> Coordinator {
        Coordinator(onDone: onDone)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 190))
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        // The system default draws a light trough. Overlay leaves the thin
        // knob floating over the paper and nothing else.
        scrollView.scrollerStyle = .overlay

        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 4

        let textView = MemoInputView(frame: scrollView.contentView.bounds)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.font = Self.font
        textView.textColor = Self.ink
        textView.textContainerInset = NSSize(width: 4, height: 8)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.defaultParagraphStyle = paragraph
        textView.typingAttributes = [.font: Self.font, .foregroundColor: Self.ink, .paragraphStyle: paragraph]
        textView.string = text
        textView.delegate = context.coordinator
        textView.onCommit = onCommit
        onInstall(textView)
        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? MemoInputView else { return }
        textView.onCommit = onCommit
        context.coordinator.onDone = onDone
        // The initial text belongs to this host. Palette updates must leave
        // the live text, selection, undo history, and marked text intact.
        context.coordinator.focus(textView)
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var onDone: () -> Void
        private var focused = false

        init(onDone: @escaping () -> Void) {
            self.onDone = onDone
        }

        /// The caret is waiting in the memo the moment the window appears.
        func focus(_ textView: NSTextView) {
            guard !focused else { return }
            focused = true
            DispatchQueue.main.async { [weak self, weak textView] in
                guard let self, let textView, let window = textView.window else {
                    self?.focused = false
                    return
                }
                self.focused = window.makeFirstResponder(textView)
            }
        }

        /// Escape closes the editor, as it does in any other small window.
        func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            guard selector == #selector(NSResponder.cancelOperation(_:)), !textView.hasMarkedText() else { return false }
            onDone()
            return true
        }
    }
}

/// The backing string temporarily contains input-method candidates. Publish it
/// only when AppKit has finished changing the marked range.
final class MemoInputView: NSTextView {
    var onCommit: ((String) -> Void)? {
        didSet { if oldValue == nil { lastCommittedText = string } }
    }
    private var inputUpdateDepth = 0
    private var lastCommittedText: String?

    override func didChangeText() {
        super.didChangeText()
        publishCommittedText()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        updateInput { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
    }

    override func insertText(_ string: Any, replacementRange: NSRange) {
        updateInput { super.insertText(string, replacementRange: replacementRange) }
    }

    override func unmarkText() {
        updateInput { super.unmarkText() }
    }

    private func updateInput(_ update: () -> Void) {
        inputUpdateDepth += 1
        update()
        inputUpdateDepth -= 1
        publishCommittedText()
    }

    private func publishCommittedText() {
        guard inputUpdateDepth == 0, !hasMarkedText(), let onCommit, lastCommittedText != string else { return }
        lastCommittedText = string
        onCommit(string)
    }
}
