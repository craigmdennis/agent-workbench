import AppKit
import GhosttyKit
import SwiftUI

/// The AppKit view that hosts one Ghostty terminal surface, with input and IME
/// handling ported from the Ghostty macOS app's `SurfaceView` /
/// `SurfaceView_AppKit.swift` (MIT, at pinned commit cf5519b22f91). Simplified:
/// no search, splits, readonly, services or dragging.
final class TerminalSurface: NSView, ObservableObject {

    /// The raw libghostty surface. `nonisolated(unsafe)` so the nonisolated
    /// clipboard callbacks can read it; it is only ever written on the main
    /// actor.
    nonisolated(unsafe) var ghosttySurface: ghostty_surface_t?

    let tabID: UUID
    weak var delegate: GhosttyRuntimeDelegate?

    @Published private(set) var cellSize: CGSize = .zero

    private var markedText = NSMutableAttributedString()
    private var keyTextAccumulator: [String]?
    private var focused = false

    override var acceptsFirstResponder: Bool { true }
    /// Only the shown terminal is in the window's Tab order.
    private var shown = false
    override var canBecomeKeyView: Bool { shown }

    init(tabID: UUID, delegate: GhosttyRuntimeDelegate?) {
        self.tabID = tabID
        self.delegate = delegate
        super.init(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        updateTrackingAreas()
        registerForDraggedTypes(Self.dropTypes)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Size and occlusion

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        setSize(newSize)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil {
            viewDidChangeBackingProperties()
            setSize(bounds.size)
            delegate?.terminalDidMoveToWindow()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        guard let surface = ghosttySurface, window != nil else { return }
        let fbFrame = convertToBacking(frame)
        let xScale = fbFrame.size.width / max(frame.size.width, 1)
        let yScale = fbFrame.size.height / max(frame.size.height, 1)
        ghostty_surface_set_content_scale(surface, xScale, yScale)
    }

    func setSize(_ size: CGSize) {
        guard let surface = ghosttySurface, size.width > 0, size.height > 0 else { return }
        let scaled = convertToBacking(size)
        ghostty_surface_set_size(surface, UInt32(scaled.width), UInt32(scaled.height))
        let info = ghostty_surface_size(surface)
        let scale = (window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2.0)
        cellSize = CGSize(
            width: CGFloat(info.cell_width_px) / scale,
            height: CGFloat(info.cell_height_px) / scale
        )
    }

    /// Sets the surface's visibility. libghostty's `ghostty_surface_set_occlusion`
    /// takes a *visible* flag: `true` renders, `false` pauses the hidden surface.
    /// A hidden surface is also `isHidden`: SwiftUI's opacity and hit testing
    /// do not stop AppKit sending a drop to a transparent surface in another tab.
    func setVisible(_ visible: Bool) {
        shown = visible
        isHidden = !visible
        guard let surface = ghosttySurface else { return }
        ghostty_surface_set_occlusion(surface, visible)
    }

    // MARK: - Focus

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result { setFocused(true) }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result { setFocused(false) }
        return result
    }

    func setFocused(_ value: Bool) {
        guard focused != value else { return }
        focused = value
        guard let surface = ghosttySurface else { return }
        ghostty_surface_set_focus(surface, value)
    }

    // MARK: - Tracking areas (mouse moved)

    override func updateTrackingAreas() {
        for area in trackingAreas { removeTrackingArea(area) }
        addTrackingArea(
            NSTrackingArea(
                rect: bounds,
                options: [.mouseEnteredAndExited, .mouseMoved, .inVisibleRect, .activeAlways],
                owner: self,
                userInfo: nil
            )
        )
    }

    // MARK: - Mouse

    /// A press on a file's path that the program has not been sent. Releasing opens the
    /// file; dragging sends the press, so a selection can start on a path.
    private var markdownPress: (file: URL, event: NSEvent)?

    override func mouseDown(with event: NSEvent) {
        if let file = markdownFile(under: event) {
            markdownPress = (file, event)
            return
        }
        sendMouseDown(event)
    }

    private func sendMouseDown(_ event: NSEvent) {
        guard let surface = ghosttySurface else { return }
        let mods = InputSupport.ghosttyMods(event.modifierFlags)
        ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_LEFT, mods)
    }

    override func mouseUp(with event: NSEvent) {
        if let press = markdownPress {
            markdownPress = nil
            // A Markdown file opens in a Markdown tab. Any other file asks, then opens in its app.
            let action = GhosttyRuntime.linkAction(press.file.path)
            if case .preview(let file) = action {
                delegate?.ghosttyOpenMarkdown(tabID: tabID, file: file)
            } else {
                LinkConfirmation.perform(action, confirm: true, window: window)
            }
            return
        }
        guard let surface = ghosttySurface else { return }
        let mods = InputSupport.ghosttyMods(event.modifierFlags)
        ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_LEFT, mods)
    }

    override func rightMouseDown(with event: NSEvent) {
        guard let surface = ghosttySurface else { return super.rightMouseDown(with: event) }
        let mods = InputSupport.ghosttyMods(event.modifierFlags)
        if !ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_PRESS, GHOSTTY_MOUSE_RIGHT, mods) {
            super.rightMouseDown(with: event)
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        guard let surface = ghosttySurface else { return super.rightMouseUp(with: event) }
        let mods = InputSupport.ghosttyMods(event.modifierFlags)
        if !ghostty_surface_mouse_button(surface, GHOSTTY_MOUSE_RELEASE, GHOSTTY_MOUSE_RIGHT, mods) {
            super.rightMouseUp(with: event)
        }
    }

    override func mouseMoved(with event: NSEvent) {
        reportMousePosition(event)
    }

    override func mouseDragged(with event: NSEvent) {
        if let press = markdownPress {
            let start = press.event.locationInWindow
            let end = event.locationInWindow
            guard hypot(end.x - start.x, end.y - start.y) > 3 else { return }
            markdownPress = nil
            reportMousePosition(press.event)
            sendMouseDown(press.event)
        }
        reportMousePosition(event)
    }

    override func rightMouseDragged(with event: NSEvent) {
        reportMousePosition(event)
    }

    override func otherMouseDragged(with event: NSEvent) {
        reportMousePosition(event)
    }

    private func reportMousePosition(_ event: NSEvent) {
        guard let surface = ghosttySurface else { return }
        let position = convert(event.locationInWindow, from: nil)
        let mods = InputSupport.ghosttyMods(event.modifierFlags)
        ghostty_surface_mouse_pos(surface, position.x, bounds.height - position.y, mods)
    }

    /// The file whose path is under the pointer, when an agent has the mouse. libghostty
    /// sends such a click to the agent, and Claude Code opens the file in its own viewer. Shift
    /// keeps its meaning: the terminal handles the click.
    private func markdownFile(under event: NSEvent) -> URL? {
        guard let surface = ghosttySurface, ghostty_surface_mouse_captured(surface),
            event.modifierFlags.isDisjoint(with: [.shift, .control, .option]),
            let folders = delegate?.markdownClickFolders(tabID: tabID), !folders.isEmpty
        else { return nil }
        reportMousePosition(event)
        var text = ghostty_text_s()
        guard ghostty_surface_quicklook_word(surface, &text) else { return nil }
        defer { ghostty_surface_free_text(surface, &text) }
        let word = Self.string(text)
        let columns = Int(ghostty_surface_size(surface).columns)
        guard columns > 0 else { return nil }
        let start = Int(text.offset_start)
        let end = start + Int(text.offset_len)
        let row = start / columns
        // Both heights include the terminal's padding: `y` is the bottom of the cursor's row, and
        // `tl_px_y` is the word's baseline, less than one row above the bottom of its row.
        var x = 0.0
        var y = 0.0
        var width = 0.0
        var height = 0.0
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        guard height > 0 else { return nil }
        let cursorRow = row + Int(((y - text.tl_px_y) / height).rounded(.down))
        let rows = (0..<Int(ghostty_surface_size(surface).rows)).map { rowText($0) }
        guard rows.indices.contains(row), !MarkdownClick.isInput(row: row, cursorRow: cursorRow, rows: rows)
        else { return nil }
        let before = rowText(row, columns: 0..<start % columns)
        let after = rowText(row, columns: (end % columns + 1)..<columns)
        // A path broken over more than four rows either side is not joined.
        return MarkdownClick.file(
            word: word,
            above: before.allSatisfy(\.isWhitespace) ? rows[..<row].suffix(4).reversed() : [],
            below: after.allSatisfy(\.isWhitespace) ? Array(rows[(row + 1)...].prefix(4)) : [],
            folders: folders
        )
    }

    /// The text of one row of the viewport, or of some of its columns. Empty outside the viewport.
    func rowText(_ row: Int, columns: Range<Int>? = nil) -> String {
        guard let surface = ghosttySurface else { return "" }
        let size = ghostty_surface_size(surface)
        let columns = columns ?? 0..<Int(size.columns)
        guard !columns.isEmpty, (0..<Int(size.rows)).contains(row) else { return "" }
        func point(_ column: Int) -> ghostty_point_s {
            ghostty_point_s(
                tag: GHOSTTY_POINT_VIEWPORT,
                coord: GHOSTTY_POINT_COORD_EXACT,
                x: UInt32(column),
                y: UInt32(row)
            )
        }
        let selection = ghostty_selection_s(
            top_left: point(columns.lowerBound),
            bottom_right: point(columns.upperBound - 1),
            rectangle: false
        )
        var text = ghostty_text_s()
        guard ghostty_surface_read_text(surface, selection, &text) else { return "" }
        defer { ghostty_surface_free_text(surface, &text) }
        return Self.string(text)
    }

    private static func string(_ text: ghostty_text_s) -> String {
        guard let bytes = text.text else { return "" }
        return String(decoding: UnsafeRawBufferPointer(start: bytes, count: Int(text.text_len)), as: UTF8.self)
    }

    override func scrollWheel(with event: NSEvent) {
        guard let surface = ghosttySurface else { return }
        var x = event.scrollingDeltaX
        var y = event.scrollingDeltaY
        let precision = event.hasPreciseScrollingDeltas
        if precision {
            x *= 2
            y *= 2
        }
        var mods: Int32 = 0
        if precision { mods |= 1 }
        mods |= Int32(momentumValue(event.momentumPhase)) << 1
        ghostty_surface_mouse_scroll(surface, x, y, mods)
    }

    private func momentumValue(_ phase: NSEvent.Phase) -> UInt8 {
        switch phase {
        case .began: return 1
        case .stationary: return 2
        case .changed: return 3
        case .ended: return 4
        case .cancelled: return 5
        case .mayBegin: return 6
        default: return 0
        }
    }

    // MARK: - Key input

    override func keyDown(with event: NSEvent) {
        guard let surface = ghosttySurface else {
            interpretKeyEvents([event])
            return
        }

        let translationModsGhostty = InputSupport.eventModifierFlags(
            ghostty_surface_key_translation_mods(surface, InputSupport.ghosttyMods(event.modifierFlags))
        )

        var translationMods = event.modifierFlags
        for flag in [NSEvent.ModifierFlags.shift, .control, .option, .command] {
            if translationModsGhostty.contains(flag) {
                translationMods.insert(flag)
            } else {
                translationMods.remove(flag)
            }
        }

        let translationEvent: NSEvent
        if translationMods == event.modifierFlags {
            translationEvent = event
        } else {
            translationEvent =
                NSEvent.keyEvent(
                    with: event.type,
                    location: event.locationInWindow,
                    modifierFlags: translationMods,
                    timestamp: event.timestamp,
                    windowNumber: event.windowNumber,
                    context: nil,
                    characters: event.characters(byApplyingModifiers: translationMods) ?? "",
                    charactersIgnoringModifiers: event.charactersIgnoringModifiers ?? "",
                    isARepeat: event.isARepeat,
                    keyCode: event.keyCode
                ) ?? event
        }

        let action: ghostty_input_action_e = event.isARepeat ? GHOSTTY_ACTION_REPEAT : GHOSTTY_ACTION_PRESS

        keyTextAccumulator = []
        defer { keyTextAccumulator = nil }

        let markedTextBefore = markedText.length > 0
        interpretKeyEvents([translationEvent])
        syncPreedit(clearIfNeeded: markedTextBefore)

        let composing = markedText.length > 0 || markedTextBefore

        if let list = keyTextAccumulator, !list.isEmpty {
            for text in list {
                _ = keyAction(action, event: event, translationEvent: translationEvent, text: text, composing: false)
            }
        } else {
            _ = keyAction(
                action,
                event: event,
                translationEvent: translationEvent,
                text: InputSupport.ghosttyCharacters(translationEvent),
                composing: composing
            )
        }
    }

    override func keyUp(with event: NSEvent) {
        _ = keyAction(GHOSTTY_ACTION_RELEASE, event: event)
    }

    override func flagsChanged(with event: NSEvent) {
        let mod: UInt32
        switch event.keyCode {
        case 0x39: mod = GHOSTTY_MODS_CAPS.rawValue
        case 0x38, 0x3C: mod = GHOSTTY_MODS_SHIFT.rawValue
        case 0x3B, 0x3E: mod = GHOSTTY_MODS_CTRL.rawValue
        case 0x3A, 0x3D: mod = GHOSTTY_MODS_ALT.rawValue
        case 0x37, 0x36: mod = GHOSTTY_MODS_SUPER.rawValue
        default: return
        }
        if hasMarkedText() { return }
        let mods = InputSupport.ghosttyMods(event.modifierFlags)
        var action = GHOSTTY_ACTION_RELEASE
        if mods.rawValue & mod != 0 { action = GHOSTTY_ACTION_PRESS }
        _ = keyAction(action, event: event)
    }

    private func keyAction(
        _ action: ghostty_input_action_e,
        event: NSEvent,
        translationEvent: NSEvent? = nil,
        text: String? = nil,
        composing: Bool = false
    ) -> Bool {
        guard let surface = ghosttySurface else { return false }
        var keyEvent = InputSupport.keyEvent(event, action: action, translationMods: translationEvent?.modifierFlags)
        keyEvent.composing = composing
        if let text = InputSupport.keyEventText(text) {
            return text.withCString { ptr in
                keyEvent.text = ptr
                return ghostty_surface_key(surface, keyEvent)
            }
        }
        return ghostty_surface_key(surface, keyEvent)
    }

    // MARK: - NSTextInputClient

    func hasMarkedText() -> Bool { markedText.length > 0 }

    func markedRange() -> NSRange {
        guard markedText.length > 0 else { return NSRange() }
        return NSRange(location: 0, length: markedText.length)
    }

    func selectedRange() -> NSRange { NSRange() }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        switch string {
        case let value as NSAttributedString:
            markedText = NSMutableAttributedString(attributedString: value)
        case let value as String:
            markedText = NSMutableAttributedString(string: value)
        default:
            break
        }
        if keyTextAccumulator == nil {
            syncPreedit()
        }
    }

    func unmarkText() {
        if markedText.length > 0 {
            markedText.mutableString.setString("")
            syncPreedit()
        }
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        guard let surface = ghosttySurface else { return nil }
        var text = ghostty_text_s()
        guard ghostty_surface_read_selection(surface, &text) else { return nil }
        defer { ghostty_surface_free_text(surface, &text) }
        guard let cString = text.text else { return nil }
        return NSAttributedString(string: String(cString: cString))
    }

    func characterIndex(for point: NSPoint) -> Int { 0 }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let surface = ghosttySurface else {
            return NSRect(x: 0, y: 0, width: 0, height: 0)
        }
        var x: Double = 0
        var y: Double = 0
        var width: Double = cellSize.width
        var height: Double = cellSize.height
        ghostty_surface_ime_point(surface, &x, &y, &width, &height)
        let viewRect = NSRect(x: x, y: bounds.height - y, width: width, height: max(height, cellSize.height))
        let windowRect = convert(viewRect, to: nil)
        guard let window else { return windowRect }
        return window.convertToScreen(windowRect)
    }

    func insertText(_ string: Any, replacementRange: NSRange) {
        guard NSApp.currentEvent != nil else { return }
        var chars = ""
        switch string {
        case let value as NSAttributedString:
            chars = value.string
        case let value as NSString:
            chars = value as String
        case let value as String:
            chars = value
        default:
            return
        }

        unmarkText()

        if var accumulator = keyTextAccumulator {
            accumulator.append(chars)
            keyTextAccumulator = accumulator
            return
        }

        if !chars.isEmpty {
            _ = committedTextAction(chars)
        }
    }

    private func committedTextAction(_ text: String) -> Bool {
        guard let surface = ghosttySurface else { return false }
        var keyEvent = ghostty_input_key_s()
        keyEvent.action = GHOSTTY_ACTION_PRESS
        keyEvent.keycode = 0
        keyEvent.text = nil
        keyEvent.composing = false
        keyEvent.mods = GHOSTTY_MODS_NONE
        keyEvent.consumed_mods = GHOSTTY_MODS_NONE
        keyEvent.unshifted_codepoint = 0
        return text.withCString { ptr in
            keyEvent.text = ptr
            return ghostty_surface_key(surface, keyEvent)
        }
    }

    private func syncPreedit(clearIfNeeded: Bool = true) {
        guard let surface = ghosttySurface else { return }
        if markedText.length > 0 {
            let string = markedText.string
            let length = string.utf8CString.count
            if length > 0 {
                string.withCString { ptr in
                    ghostty_surface_preedit(surface, ptr, UInt(length - 1))
                }
            }
        } else if clearIfNeeded {
            ghostty_surface_preedit(surface, nil, 0)
        }
    }

    nonisolated override func doCommand(by selector: Selector) {
        // Intentionally a no-op for most selectors, to prevent NSBeep.
    }
}

extension TerminalSurface: @preconcurrency NSTextInputClient {}

// MARK: - SwiftUI wrapper

/// Wraps an existing `TerminalSurface` NSView in SwiftUI. The surface is owned
/// by the model, so `makeNSView` returns the same instance every time.
struct SurfaceRepresentable: NSViewRepresentable {
    let surface: TerminalSurface

    func makeNSView(context: Context) -> TerminalSurface {
        surface
    }

    func updateNSView(_ view: TerminalSurface, context: Context) {}
}

// MARK: - Edit menu (rule 11)

/// The Edit menu items the terminal answers, each sent to Ghostty as its
/// binding action, as Ghostty's own `SurfaceView` does. Copy needs a selection.
enum TerminalEdit: CaseIterable {
    case copy, paste, pasteAsPlainText, selectAll

    init?(_ selector: Selector?) {
        switch selector {
        case #selector(NSText.copy(_:)): self = .copy
        case #selector(NSText.paste(_:)): self = .paste
        case #selector(NSTextView.pasteAsPlainText(_:)): self = .pasteAsPlainText
        case #selector(NSText.selectAll(_:)): self = .selectAll
        default: return nil
        }
    }

    var ghosttyAction: String {
        switch self {
        case .copy: "copy_to_clipboard"
        case .paste, .pasteAsPlainText: "paste_from_clipboard"
        case .selectAll: "select_all"
        }
    }

    func isEnabled(hasSelection: Bool) -> Bool {
        self == .copy ? hasSelection : true
    }
}

// MARK: - Drop

/// A file, image or text dropped on the terminal is typed as a paste, as
/// Ghostty's own `SurfaceView` does; an image goes as a PNG path.
extension TerminalSurface {
    static let dropTypes: [NSPasteboard.PasteboardType] = [.fileURL, .URL, .string, .png, .tiff]

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        let types = Set(sender.draggingPasteboard.types ?? [])
        return types.isDisjoint(with: Self.dropTypes) ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let surface = ghosttySurface, let text = sender.draggingPasteboard.terminalDropText() else {
            return false
        }
        ghostty_surface_text(surface, text, UInt(text.utf8.count))
        window?.makeFirstResponder(self)
        return true
    }
}

extension TerminalSurface: NSMenuItemValidation {
    @IBAction func copy(_ sender: Any?) { perform(.copy) }
    @IBAction func paste(_ sender: Any?) { perform(.paste) }
    @IBAction func pasteAsPlainText(_ sender: Any?) { perform(.pasteAsPlainText) }
    @IBAction override func selectAll(_ sender: Any?) { perform(.selectAll) }

    private func perform(_ edit: TerminalEdit) {
        guard let surface = ghosttySurface else { return }
        // An image with no text pastes as the path of a PNG holding it.
        if edit != .copy, edit != .selectAll, let png = NSPasteboard.general.imageOnlyPNG,
            let path = TerminalPasteboard.imageFilePath(png: png)
        {
            ghostty_surface_text(surface, path, UInt(path.utf8.count))
            return
        }
        let action = edit.ghosttyAction
        _ = ghostty_surface_binding_action(surface, action, UInt(action.utf8.count))
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let edit = TerminalEdit(item.action) else { return true }
        return edit.isEnabled(hasSelection: ghosttySurface.map { ghostty_surface_has_selection($0) } ?? false)
    }
}
