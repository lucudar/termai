import SwiftUI
import TermCore
import UIKit

/// A file open for editing from Files: the text, what it was when opened, and where it is saved.
@MainActor
@Observable
final class EditorDocument: Identifiable {
    let id = UUID()
    let path: String
    /// What the file held when it was opened, or last saved: Save checks the file still holds it.
    var original: String
    var text: String
    var saving = false
    var message: String?
    var conflict = false
    let context: BrowserContext?

    init(path: String, text: String, context: BrowserContext?) {
        self.path = path
        self.original = text
        self.text = text
        self.context = context
    }

    var name: String { (path as NSString).lastPathComponent }
    var isDirty: Bool { text != original }
    var language: Syntax.Language? { Syntax.language(forFileName: path) }

    /// Writes the file. Unless `force`, it first reads it again and stops if someone else (the agent, a
    /// deploy, another editor) changed it since it was opened.
    func save(force: Bool = false, model: AppModel) async -> Bool {
        guard !saving else { return false }
        if model.isDemoMode {
            original = text
            message = "Saved"
            return true
        }
        guard let context else {
            message = "Not connected to the folder"
            return false
        }
        saving = true
        defer { saving = false }
        do {
            if !force {
                let current = try await context.files.snapshot(path, maxBytes: RemoteFiles.maxFileBytes)
                if current.exists, let disk = current.text, disk != original {
                    conflict = true
                    return false
                }
            }
            try await context.files.save(path, text: text)
            original = text
            conflict = false
            message = "Saved"
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            return true
        } catch {
            message = "Not saved: " + error.localizedDescription
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            return false
        }
    }
}

/// The editor, full screen over Files: line numbers, colours by language, a row of keys a phone keyboard
/// lacks (tab, brackets, quotes), find and replace, undo.
struct FileEditorScreen: View {
    @Environment(AppModel.self) var model
    @Environment(\.dismiss) var dismiss
    let document: EditorDocument
    @State var confirmClose = false
    @State var showFind = false

    var body: some View {
        let palette = model.palette
        NavigationStack {
            CodeTextView(document: document, palette: palette, showFind: $showFind)
                .ignoresSafeArea(.container, edges: .bottom)
                .background(palette.background)
                .navigationTitle(document.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Close") {
                            if document.isDirty { confirmClose = true } else { dismiss() }
                        }
                    }
                    ToolbarItem(placement: .principal) {
                        VStack(spacing: 1) {
                            Text(document.name).font(palette.title).foregroundStyle(palette.text).lineLimit(1)
                            Text(subtitle).font(.caption2).foregroundStyle(document.message?.hasPrefix("Not") == true ? palette.error : palette.faint)
                                .lineLimit(1)
                        }
                    }
                    ToolbarItemGroup(placement: .primaryAction) {
                        Button {
                            showFind = true
                        } label: {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel("Find and replace")
                        Button {
                            Task { await document.save(model: model) }
                        } label: {
                            if document.saving { ProgressView() } else { Text("Save").bold() }
                        }
                        .disabled(!document.isDirty || document.saving)
                        .keyboardShortcut("s", modifiers: .command)
                    }
                }
                .confirmationDialog("Discard your changes to \(document.name)?", isPresented: $confirmClose, titleVisibility: .visible) {
                    Button("Save and close") {
                        Task { if await document.save(model: model) { dismiss() } }
                    }
                    Button("Discard changes", role: .destructive) { dismiss() }
                    Button("Keep editing", role: .cancel) {}
                }
                .alert("Changed on the server", isPresented: Binding(
                    get: { document.conflict }, set: { if !$0 { document.conflict = false } })) {
                        Button("Overwrite", role: .destructive) {
                            Task { await document.save(force: true, model: model) }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("\(document.name) changed since you opened it. Saving replaces those changes with yours.")
                    }
        }
        .interactiveDismissDisabled(document.isDirty)
    }

    private var subtitle: String {
        if let message = document.message, !document.isDirty || message.hasPrefix("Not") { return message }
        let lines = document.text.reduce(into: 1) { count, character in if character == "\n" { count += 1 } }
        let kind = document.language?.name ?? "Text"
        return (document.isDirty ? "Edited · " : "") + kind + " · \(lines) lines"
    }
}

/// The text view: TextKit 1, so line numbers can be drawn from the layout manager's line fragments.
struct CodeTextView: UIViewRepresentable {
    let document: EditorDocument
    let palette: Palette
    @Binding var showFind: Bool

    func makeCoordinator() -> Coordinator { Coordinator(document: document) }

    func makeUIView(context: Context) -> LineNumberTextView {
        let view = LineNumberTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.autocapitalizationType = .none
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.keyboardType = .asciiCapable
        view.alwaysBounceVertical = true
        view.keyboardDismissMode = .interactive
        view.isFindInteractionEnabled = true
        view.font = context.coordinator.font(palette)
        view.text = document.text
        view.inputAccessoryView = KeyRow.make(for: view, palette: palette)
        context.coordinator.textView = view
        context.coordinator.apply(palette, to: view)
        context.coordinator.highlight(now: true)
        return view
    }

    func updateUIView(_ view: LineNumberTextView, context: Context) {
        context.coordinator.apply(palette, to: view)
        if showFind {
            DispatchQueue.main.async {
                showFind = false
                view.findInteraction?.presentFindNavigator(showingReplace: true)
            }
        }
    }

    @MainActor
    final class Coordinator: NSObject, UITextViewDelegate {
        let document: EditorDocument
        weak var textView: LineNumberTextView?
        var palette: Palette?
        var pending: DispatchWorkItem?

        init(document: EditorDocument) {
            self.document = document
        }

        func font(_ palette: Palette) -> UIFont {
            UIFont.monospacedSystemFont(ofSize: UIFontMetrics(forTextStyle: .body).scaledValue(for: 14), weight: .regular)
        }

        func apply(_ palette: Palette, to view: LineNumberTextView) {
            let changed = self.palette?.theme.id != palette.theme.id
            self.palette = palette
            view.backgroundColor = UIColor(palette.background)
            view.tintColor = UIColor(palette.accent)
            view.numberColor = UIColor(palette.faint)
            view.gutterColor = UIColor(palette.code)
            view.keyboardAppearance = palette.theme.isDark ? .dark : .light
            view.typingAttributes = baseAttributes(palette)
            if changed { highlight(now: true) }
        }

        func baseAttributes(_ palette: Palette) -> [NSAttributedString.Key: Any] {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = 2
            return [.font: font(palette), .foregroundColor: UIColor(palette.text), .paragraphStyle: paragraph]
        }

        func textViewDidChange(_ textView: UITextView) {
            document.text = textView.text
            document.message = nil
            (textView as? LineNumberTextView)?.textChanged()
            highlight(now: false)
        }

        func scrollViewDidScroll(_ scrollView: UIScrollView) {
            scrollView.setNeedsDisplay()
        }

        /// Colours the text a moment after typing stops, not on every key.
        func highlight(now: Bool) {
            pending?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated { self?.recolour() }
            }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + (now ? 0 : 0.3), execute: work)
        }

        private func recolour() {
            guard let view = textView, let palette, view.markedTextRange == nil else { return }
            let storage = view.textStorage
            let full = NSRange(location: 0, length: storage.length)
            let tokens = document.language.map { Syntax.tokens(in: storage.string, language: $0) } ?? []
            storage.beginEditing()
            storage.setAttributes(baseAttributes(palette), range: full)
            for token in tokens where token.location + token.length <= storage.length {
                storage.addAttribute(.foregroundColor, value: color(token.kind, palette),
                                     range: NSRange(location: token.location, length: token.length))
            }
            storage.endEditing()
            view.setNeedsDisplay()
        }

        private func color(_ kind: Syntax.Kind, _ palette: Palette) -> UIColor {
            let dark = palette.theme.isDark
            switch kind {
            case .comment: return UIColor(palette.faint)
            case .string: return dark ? UIColor(red: 0.62, green: 0.80, blue: 0.55, alpha: 1) : UIColor(red: 0.25, green: 0.49, blue: 0.29, alpha: 1)
            case .number: return dark ? UIColor(red: 0.85, green: 0.65, blue: 0.95, alpha: 1) : UIColor(red: 0.55, green: 0.30, blue: 0.65, alpha: 1)
            case .keyword: return UIColor(palette.accent)
            case .type, .tag: return dark ? UIColor(red: 0.50, green: 0.75, blue: 0.90, alpha: 1) : UIColor(red: 0.16, green: 0.43, blue: 0.62, alpha: 1)
            case .key: return dark ? UIColor(red: 0.90, green: 0.76, blue: 0.48, alpha: 1) : UIColor(red: 0.60, green: 0.38, blue: 0.05, alpha: 1)
            }
        }
    }
}

/// A text view with line numbers in a gutter on the left, drawn under the text from the layout manager.
final class LineNumberTextView: UITextView {
    var numberColor: UIColor = .secondaryLabel { didSet { setNeedsDisplay() } }
    var gutterColor: UIColor = .clear { didSet { setNeedsDisplay() } }
    /// Where each line starts, in UTF-16 offsets, so a fragment's line number is a binary search.
    private var lineStarts: [Int] = [0]
    private var gutterWidth: CGFloat = 40

    override var text: String! {
        didSet { textChanged() }
    }

    func textChanged() {
        let source = (text ?? "") as NSString
        var starts = [0]
        var index = 0
        while index < source.length {
            let range = source.range(of: "\n", options: .literal, range: NSRange(location: index, length: source.length - index))
            guard range.location != NSNotFound else { break }
            starts.append(range.location + 1)
            index = range.location + 1
        }
        lineStarts = starts
        let digits = max(2, String(starts.count).count)
        let width = CGFloat(digits) * (font?.pointSize ?? 14) * 0.62 + 18
        if abs(width - gutterWidth) > 0.5 || textContainerInset.left != width + 6 {
            gutterWidth = width
            textContainerInset = UIEdgeInsets(top: 10, left: width + 6, bottom: 120, right: 10)
        }
        setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        setNeedsDisplay()
    }

    private func line(forCharacter index: Int) -> Int {
        var low = 0
        var high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= index { low = mid } else { high = mid - 1 }
        }
        return low + 1
    }

    override func draw(_ rect: CGRect) {
        super.draw(rect)
        gutterColor.setFill()
        UIRectFill(CGRect(x: bounds.minX, y: bounds.minY, width: gutterWidth, height: bounds.height))
        let attributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.monospacedDigitSystemFont(ofSize: max(10, (font?.pointSize ?? 14) - 3), weight: .regular),
            .foregroundColor: numberColor,
        ]
        let manager = layoutManager
        let visible = CGRect(x: 0, y: bounds.minY - textContainerInset.top, width: bounds.width, height: bounds.height)
        let glyphs = manager.glyphRange(forBoundingRect: visible, in: textContainer)
        let source = (text ?? "") as NSString
        var drawnLine = -1
        manager.enumerateLineFragments(forGlyphRange: glyphs) { fragment, _, _, glyphRange, _ in
            let characters = manager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            let number = self.line(forCharacter: characters.location)
            // A wrapped line gets its number once, on its first fragment.
            guard number != drawnLine else { return }
            drawnLine = number
            let label = "\(number)" as NSString
            let size = label.size(withAttributes: attributes)
            let y = fragment.minY + self.textContainerInset.top + (fragment.height - size.height) / 2 - 1
            label.draw(at: CGPoint(x: self.gutterWidth - size.width - 8, y: y), withAttributes: attributes)
        }
        // The empty last line after a final newline has no fragment of its own; number it too.
        if source.length == 0 || source.hasSuffix("\n") {
            let extra = manager.extraLineFragmentRect
            if !extra.isEmpty {
                let label = "\(lineStarts.count)" as NSString
                let size = label.size(withAttributes: attributes)
                label.draw(at: CGPoint(x: gutterWidth - size.width - 8, y: extra.minY + textContainerInset.top), withAttributes: attributes)
            }
        }
    }
}

/// The keys over the keyboard a phone lacks for code: tab, brackets, quotes and the usual operators, and a
/// key that puts the keyboard away. Scrolls sideways.
enum KeyRow {
    static let keys = ["⇥", "{", "}", "(", ")", "[", "]", "<", ">", "=", ":", ";", "\"", "'", "`", "/", "\\", "|",
                       "&", "$", "#", "_", "-", "+", "*", "!", "?", "~", "%"]

    @MainActor
    static func make(for textView: UITextView, palette: Palette) -> UIView {
        let bar = UIInputView(frame: CGRect(x: 0, y: 0, width: 320, height: 46), inputViewStyle: .keyboard)
        bar.allowsSelfSizing = true
        let scroll = UIScrollView()
        scroll.showsHorizontalScrollIndicator = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.spacing = 6
        stack.translatesAutoresizingMaskIntoConstraints = false
        for key in keys {
            stack.addArrangedSubview(button(key) { [weak textView] in
                textView?.insertText(key == "⇥" ? "    " : key)
            })
        }
        scroll.addSubview(stack)
        let undo = button("↶") { [weak textView] in textView?.undoManager?.undo() }
        let hide = button("⌄") { [weak textView] in _ = textView?.resignFirstResponder() }
        hide.accessibilityLabel = "Hide keyboard"
        undo.accessibilityLabel = "Undo"
        let trailing = UIStackView(arrangedSubviews: [undo, hide])
        trailing.spacing = 6
        trailing.translatesAutoresizingMaskIntoConstraints = false
        bar.addSubview(scroll)
        bar.addSubview(trailing)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 6),
            scroll.trailingAnchor.constraint(equalTo: trailing.leadingAnchor, constant: -6),
            scroll.topAnchor.constraint(equalTo: bar.topAnchor, constant: 5),
            scroll.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -5),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            trailing.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -6),
            trailing.topAnchor.constraint(equalTo: bar.topAnchor, constant: 5),
            trailing.bottomAnchor.constraint(equalTo: bar.bottomAnchor, constant: -5),
        ])
        _ = palette
        return bar
    }

    @MainActor
    private static func button(_ title: String, action: @escaping () -> Void) -> UIButton {
        var configuration = UIButton.Configuration.gray()
        configuration.title = title
        configuration.baseForegroundColor = .label
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 4, leading: 10, bottom: 4, trailing: 10)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = UIFont.monospacedSystemFont(ofSize: 16, weight: .medium)
            return outgoing
        }
        let button = UIButton(configuration: configuration, primaryAction: UIAction { _ in
            UIDevice.current.playInputClick()
            action()
        })
        button.widthAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
        return button
    }
}

@MainActor
extension AppModel {
    /// Opens `path` in the editor over Files.
    func edit(path: String, text: String, context: BrowserContext?) {
        editorDocument = EditorDocument(path: path, text: text, context: context)
    }
}
