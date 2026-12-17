import AppKit
import Foundation
import GhosttyKit
import UniformTypeIdentifiers

@MainActor
protocol GhosttyRuntimeDelegate: AnyObject {
    /// The shell of the given tab's terminal ended (S12).
    func ghosttyChildExited(tabID: UUID)
    /// Ghostty's tab actions, which the host maps to its own tabs.
    func ghosttyNewTab()
    func ghosttyCloseTab()
    func ghosttyGotoTab(_ selection: TabSelection)
    /// A terminal's view entered a window, so it can now take the keyboard.
    func terminalDidMoveToWindow()
    /// The bell, a desktop notification or a progress report from a tab's terminal.
    func ghosttyTerminalSignal(tabID: UUID, _ signal: TerminalSignal)
    /// The shell's current folder, which Ghostty's shell integration reports (OSC 7).
    func ghosttyWorkingDirectory(tabID: UUID, path: String)
    /// A link in the given tab's terminal points to a Markdown file, which opens in a Markdown tab.
    func ghosttyOpenMarkdown(tabID: UUID, file: URL)
    /// The folders that a relative Markdown path in the given tab's terminal can start from.
    /// Empty when no agent runs in the tab: a click then belongs to the program.
    func markdownClickFolders(tabID: UUID) -> [String]
}

/// What a terminal reports that can stand for an agent's status, when the
/// agent has no hooks (spec "Tab status"). New output is not among them:
/// libghostty does not report it.
enum TerminalSignal: Equatable, Sendable {
    case bell
    /// OSC 9 or 777. libghostty sends at most one a second across the app.
    case notification
    /// OSC 9;4: `true` while a progress report shows, `false` once it clears.
    case progress(active: Bool)
}

/// Hosts libghostty: initialises the library, loads the Ghostty configuration,
/// and creates one `ghostty_app_t` for the process plus one `ghostty_surface_t`
/// per tab. Modeled on the Ghostty macOS app's `Ghostty.App` and
/// `Ghostty.Config` (MIT, at pinned commit cf5519b22f91).
@MainActor
final class GhosttyRuntime {
    nonisolated(unsafe) private(set) var app: ghostty_app_t?
    nonisolated(unsafe) private(set) var config: ghostty_config_t?
    /// Each message `ghostty_config_get_diagnostic` returns, unchanged (S12).
    private(set) var diagnostics: [String] = []
    /// The terminal's background and text colours from the Ghostty configuration.
    private(set) var background: NSColor?
    private(set) var foreground: NSColor?
    private(set) var readiness: Readiness = .loading

    weak var delegate: GhosttyRuntimeDelegate?

    enum Readiness: String {
        case loading, ready, error
    }

    /// A colour option of the configuration, or nil when it cannot be read.
    private static func color(_ cfg: ghostty_config_t, _ key: String) -> NSColor? {
        var color = ghostty_config_color_s()
        guard ghostty_config_get(cfg, &color, key, UInt(key.utf8.count)) else { return nil }
        return NSColor(
            srgbRed: CGFloat(color.r) / 255,
            green: CGFloat(color.g) / 255,
            blue: CGFloat(color.b) / 255,
            alpha: 1
        )
    }

    init() {
        // Before libghostty starts: shells must not inherit CLAUDE* variables,
        // and libghostty needs the Ghostty app's resources folder for themes.
        ShellEnvironment.scrubProcessEnvironment()
        ShellEnvironment.configureGhosttyResources()

        // Initialise libghostty once per process.
        var argv: [UnsafeMutablePointer<CChar>?] = [nil]
        argv.withUnsafeMutableBufferPointer { buffer in
            _ = ghostty_init(0, buffer.baseAddress!)
        }

        // Load the same configuration files the standalone Ghostty app reads.
        guard let cfg = ghostty_config_new() else {
            readiness = .error
            return
        }
        ghostty_config_load_default_files(cfg)
        ghostty_config_load_recursive_files(cfg)
        ghostty_config_finalize(cfg)
        self.config = cfg
        self.diagnostics = (0..<ghostty_config_diagnostics_count(cfg)).map { index in
            String(cString: ghostty_config_get_diagnostic(cfg, index).message)
        }
        background = Self.color(cfg, "background")
        foreground = Self.color(cfg, "foreground")

        var runtime = ghostty_runtime_config_s(
            userdata: Unmanaged.passUnretained(self).toOpaque(),
            supports_selection_clipboard: true,
            wakeup_cb: { userdata in GhosttyRuntime.wakeup(userdata) },
            action_cb: { app, target, action in GhosttyRuntime.action(app, target: target, action: action) },
            read_clipboard_cb: { userdata, loc, state, mimes, mimesLen, list in
                GhosttyRuntime.readClipboard(
                    userdata,
                    location: loc,
                    state: state,
                    mimes: mimes,
                    mimesLen: mimesLen,
                    list: list
                )
            },
            confirm_read_clipboard_cb: { userdata, confirm, state, request in
                GhosttyRuntime.confirmReadClipboard(userdata, confirm: confirm, state: state, request: request)
            },
            write_clipboard_cb: { userdata, loc, content, len, confirm in
                GhosttyRuntime.writeClipboard(userdata, location: loc, content: content, len: len, confirm: confirm)
            },
            close_surface_cb: nil
        )

        guard let newApp = ghostty_app_new(&runtime, cfg) else {
            readiness = .error
            return
        }
        self.app = newApp
        // On macOS 26 the App struct builds AppModel before NSApplication exists, so NSApp is nil here.
        ghostty_app_set_focus(newApp, NSApp?.isActive ?? false)
        readiness = .ready
    }

    deinit {
        if let app { ghostty_app_free(app) }
        if let config { ghostty_config_free(config) }
    }

    // MARK: - Surface creation

    /// Creates a surface for `view`, starting the login shell in
    /// `workingDirectory`. `command`, when non-nil, runs in place of the login
    /// shell (used by Debug fixtures only). `initialInput`, when non-nil, is typed
    /// into the shell after it starts, so the shell stays when a program ends.
    /// `environment` adds variables to the shell's environment.
    func newSurface(
        view: TerminalSurface,
        workingDirectory: String?,
        command: String?,
        initialInput: String? = nil,
        environment: [(key: String, value: String)] = []
    ) -> ghostty_surface_t? {
        guard let app else { return nil }
        var cfg = ghostty_surface_config_new()
        cfg.userdata = Unmanaged.passUnretained(view).toOpaque()
        cfg.platform_tag = GHOSTTY_PLATFORM_MACOS
        cfg.platform = ghostty_platform_u(
            macos: ghostty_platform_macos_s(
                nsview: Unmanaged.passUnretained(view).toOpaque()
            )
        )
        cfg.scale_factor = Double((NSScreen.main ?? NSScreen.screens.first)?.backingScaleFactor ?? 2.0)
        cfg.wait_after_command = true
        cfg.context = GHOSTTY_SURFACE_CONTEXT_TAB

        // Copy the C strings with strdup so they live until ghostty_surface_new
        // returns, then free them.
        let cwd = workingDirectory.flatMap { $0.withCString { strdup($0) } }
        let cmd = command.flatMap { $0.withCString { strdup($0) } }
        let input = initialInput.flatMap { $0.withCString { strdup($0) } }
        defer {
            if let cwd { free(cwd) }
            if let cmd { free(cmd) }
            if let input { free(input) }
        }
        let variables = environment.compactMap {
            variable -> (key: UnsafeMutablePointer<CChar>, value: UnsafeMutablePointer<CChar>)? in
            guard let key = strdup(variable.key), let value = strdup(variable.value) else { return nil }
            return (key, value)
        }
        defer {
            for (key, value) in variables {
                free(key)
                free(value)
            }
        }
        cfg.initial_input = input.map { UnsafePointer($0) }
        cfg.working_directory = cwd.map { UnsafePointer($0) }
        cfg.command = cmd.map { UnsafePointer($0) }
        var cVariables = variables.map { ghostty_env_var_s(key: $0.key, value: $0.value) }
        return cVariables.withUnsafeMutableBufferPointer { buffer in
            cfg.env_vars = buffer.baseAddress
            cfg.env_var_count = buffer.count
            return ghostty_surface_new(app, &cfg)
        }
    }

    func appTick() {
        guard let app else { return }
        ghostty_app_tick(app)
    }

    // MARK: - Callbacks (called from libghostty on arbitrary threads)

    private static func wakeup(_ userdata: UnsafeMutableRawPointer?) {
        guard let userdata else { return }
        let runtime = Unmanaged<GhosttyRuntime>.fromOpaque(userdata).takeUnretainedValue()
        DispatchQueue.main.async { runtime.appTick() }
    }

    private static func action(_ app: ghostty_app_t, target: ghostty_target_s, action: ghostty_action_s) -> Bool {
        switch action.tag {
        case GHOSTTY_ACTION_SHOW_CHILD_EXITED:
            guard target.tag == GHOSTTY_TARGET_SURFACE, let surface = target.target.surface else { return false }
            let surfacePtr = surface
            Task { @MainActor in
                guard let userdata = ghostty_surface_userdata(surfacePtr) else { return }
                let view = Unmanaged<TerminalSurface>.fromOpaque(userdata).takeUnretainedValue()
                view.delegate?.ghosttyChildExited(tabID: view.tabID)
            }
            return true

        case GHOSTTY_ACTION_NEW_TAB:
            Task { @MainActor in delegateOf(app)?.ghosttyNewTab() }
            return true

        case GHOSTTY_ACTION_CLOSE_TAB:
            // Only "this tab"; Workbench has no "other tabs" or "tabs to the right" commands.
            guard action.action.close_tab_mode == GHOSTTY_ACTION_CLOSE_TAB_MODE_THIS else { return false }
            Task { @MainActor in delegateOf(app)?.ghosttyCloseTab() }
            return true

        case GHOSTTY_ACTION_GOTO_TAB:
            let selection: TabSelection
            switch action.action.goto_tab {
            case GHOSTTY_GOTO_TAB_PREVIOUS: selection = .previous
            case GHOSTTY_GOTO_TAB_NEXT: selection = .next
            case GHOSTTY_GOTO_TAB_LAST: selection = .last
            default: selection = .number(Int(action.action.goto_tab.rawValue))
            }
            Task { @MainActor in delegateOf(app)?.ghosttyGotoTab(selection) }
            return true

        case GHOSTTY_ACTION_RING_BELL:
            return forward(.bell, from: target)

        case GHOSTTY_ACTION_DESKTOP_NOTIFICATION:
            // Workbench posts its own notifications; the agent's only says its turn ended.
            return forward(.notification, from: target)

        case GHOSTTY_ACTION_PROGRESS_REPORT:
            return forward(
                .progress(active: action.action.progress_report.state != GHOSTTY_PROGRESS_STATE_REMOVE),
                from: target
            )

        case GHOSTTY_ACTION_OPEN_URL:
            // The string is only valid during this call, so copy it before the hop to the main actor.
            let link = action.action.open_url
            guard
                let text = String(bytes: UnsafeRawBufferPointer(start: link.url, count: Int(link.len)), encoding: .utf8)
            else { return false }
            let action = linkAction(text)
            let confirm = linkNeedsConfirmation(action, osc8: link.kind == GHOSTTY_ACTION_OPEN_URL_KIND_OSC8)
            let surface = target.tag == GHOSTTY_TARGET_SURFACE ? target.target.surface : nil
            Task { @MainActor in
                let view = surface.flatMap { surfaceView(from: ghostty_surface_userdata($0)) }
                if case .preview(let file) = action, let view {
                    view.delegate?.ghosttyOpenMarkdown(tabID: view.tabID, file: file)
                } else {
                    LinkConfirmation.perform(action, confirm: confirm, window: view?.window ?? NSApp.keyWindow)
                }
            }
            return true

        case GHOSTTY_ACTION_SET_TITLE:
            return false

        case GHOSTTY_ACTION_PWD:
            // The string is only valid during this call, so copy it before the hop to the main actor.
            guard target.tag == GHOSTTY_TARGET_SURFACE, let surface = target.target.surface else { return false }
            let path = String(cString: action.action.pwd.pwd)
            Task { @MainActor in
                guard let view = surfaceView(from: ghostty_surface_userdata(surface)) else { return }
                view.delegate?.ghosttyWorkingDirectory(tabID: view.tabID, path: path)
            }
            return true

        default:
            return false
        }
    }

    /// The URL a clicked link opens. A link with no scheme is a file path, as in Ghostty's app.
    nonisolated static func linkURL(_ text: String) -> URL {
        URL(string: text).flatMap { $0.scheme == nil ? nil : $0 }
            ?? URL(fileURLWithPath: NSString(string: text).standardizingPath)
    }

    enum LinkAction: Equatable {
        case open(URL)
        /// A Markdown file, which opens in a read-only Markdown tab.
        case preview(URL)
        case reveal(URL)
        case ignore
    }

    /// File types a click opens. A file of any other type is revealed in Finder.
    nonisolated private static let openableTypes: [UTType] = [.text, .image, .pdf, .audiovisualContent]
    /// Types that run code, or open an app that acts on the file, though they conform to an
    /// openable type. Any app can declare an XML type, such as a profile or a Java app.
    nonisolated private static let launchingTypes: [UTType] = [
        .script, .executable, .html, .application, .xml, .contact, .calendarEvent,
    ]
    /// Extensions of the files a Markdown tab shows, from a terminal link or from Finder.
    nonisolated static let markdownExtensions: Set<String> = ["md", "markdown", "mdown", "mkd", "mkdn"]
    /// Extensions that launch something, checked as well, since an installed app sets an extension's type.
    nonisolated private static let launchingExtensions: Set<String> = [
        "command", "tool", "terminal", "webloc", "inetloc", "fileloc", "url", "rdp", "vnc", "ovpn",
        "mobileconfig", "jnlp", "ics", "vcf", "m3u", "m3u8", "pls",
    ]

    /// What a click on a link does. Terminal output sets a link's target, and an OSC 8 link
    /// can show text that differs from its target, so a link never launches anything:
    /// web and mail links open, a Markdown file opens in a Markdown tab, a folder or a
    /// text, image, PDF or media file opens, any other file is revealed in Finder, and any
    /// other scheme is ignored.
    nonisolated static func linkAction(_ text: String) -> LinkAction {
        let url = linkURL(text)
        switch url.scheme?.lowercased() {
        case "http", "https", "mailto":
            return .open(url)
        case "file":
            let file = url.resolvingSymlinksInPath()
            let values = try? file.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .isExecutableKey])
            if values?.isDirectory == true {
                return values?.isPackage == true ? .reveal(file) : .open(file)
            }
            guard values?.isExecutable != true,
                !launchingExtensions.contains(file.pathExtension.lowercased()),
                let type = UTType(filenameExtension: file.pathExtension),
                openableTypes.contains(where: type.conforms(to:)),
                !launchingTypes.contains(where: type.conforms(to:))
            else { return .reveal(file) }
            return markdownExtensions.contains(file.pathExtension.lowercased()) ? .preview(file) : .open(file)
        default:
            return .ignore
        }
    }

    /// Whether a click asks first. A web link Ghostty found in the visible text opens at once.
    /// An OSC 8 link asks, since terminal output sets its target and Workbench cannot read
    /// its visible text, and so does every link that is not an http or https link. A Markdown
    /// file opens in a Markdown tab without asking, since the tab runs nothing; it asks
    /// only when no tab can show it and it opens in its app.
    nonisolated static func linkNeedsConfirmation(_ action: LinkAction, osc8: Bool) -> Bool {
        switch action {
        case .ignore: return false
        case .reveal, .preview: return true
        case .open(let url): return osc8 || !["http", "https"].contains(url.scheme?.lowercased() ?? "")
        }
    }

    /// Hands a terminal's signal to the delegate, on the main actor.
    private static func forward(_ signal: TerminalSignal, from target: ghostty_target_s) -> Bool {
        guard target.tag == GHOSTTY_TARGET_SURFACE, let surface = target.target.surface else { return false }
        Task { @MainActor in
            guard let view = surfaceView(from: ghostty_surface_userdata(surface)) else { return }
            view.delegate?.ghosttyTerminalSignal(tabID: view.tabID, signal)
        }
        return true
    }

    /// The runtime's delegate, from the app's userdata. Main actor only.
    @MainActor
    private static func delegateOf(_ app: ghostty_app_t) -> GhosttyRuntimeDelegate? {
        guard let userdata = ghostty_app_userdata(app) else { return nil }
        return Unmanaged<GhosttyRuntime>.fromOpaque(userdata).takeUnretainedValue().delegate
    }

    private static func surfaceView(from userdata: UnsafeMutableRawPointer?) -> TerminalSurface? {
        guard let userdata else { return nil }
        return Unmanaged<TerminalSurface>.fromOpaque(userdata).takeUnretainedValue()
    }

    private static func readClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        location: ghostty_clipboard_e,
        state: UnsafeMutableRawPointer,
        mimes: UnsafePointer<UnsafePointer<CChar>>,
        mimesLen: Int,
        list: Bool
    ) -> ghostty_clipboard_read_result_e {
        guard let view = surfaceView(from: userdata), let surface = view.ghosttySurface else {
            return GHOSTTY_CLIPBOARD_READ_UNSUPPORTED
        }
        let pasteboard = NSPasteboard.general

        // Each requested MIME type the pasteboard serves, once, as Ghostty's app does.
        var contents: [(mime: String, data: Data)] = []
        for i in 0..<mimesLen {
            let mime = String(cString: mimes[i])
            guard !contents.contains(where: { $0.mime == mime }),
                let data = pasteboard.terminalData(forMime: mime)
            else { continue }
            contents.append((mime, data))
        }

        let available = list ? pasteboard.terminalMimes() : []

        if contents.isEmpty && !list {
            return GHOSTTY_CLIPBOARD_READ_UNAVAILABLE
        }

        completeClipboardRequest(surface: surface, contents: contents, available: available, state: state)
        return GHOSTTY_CLIPBOARD_READ_STARTED
    }

    private static func confirmReadClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        confirm: UnsafePointer<ghostty_clipboard_confirm_s>,
        state: UnsafeMutableRawPointer,
        request: ghostty_clipboard_request_e
    ) {
        guard let view = surfaceView(from: userdata), let surface = view.ghosttySurface else { return }
        ghostty_surface_deny_clipboard_request(surface, state)
    }

    private static func writeClipboard(
        _ userdata: UnsafeMutableRawPointer?,
        location: ghostty_clipboard_e,
        content: UnsafePointer<ghostty_clipboard_content_s>,
        len: Int,
        confirm: Bool
    ) {
        guard len > 0 else { return }
        let pasteboard = NSPasteboard.general
        for i in 0..<len {
            let entry = content[i]
            let mime = String(cString: entry.mime)
            guard mime.hasPrefix("text/plain") else { continue }
            let data = Data(bytes: entry.data, count: Int(entry.len))
            guard let string = String(data: data, encoding: .utf8) else { continue }
            pasteboard.clearContents()
            pasteboard.setString(string, forType: .string)
            break
        }
    }

    private static func completeClipboardRequest(
        surface: ghostty_surface_t,
        contents: [(mime: String, data: Data)],
        available: [String],
        state: UnsafeMutableRawPointer
    ) {
        var cStrings: [UnsafeMutablePointer<CChar>] = []
        var cDatas: [UnsafeMutableRawPointer] = []
        var cContents: [ghostty_clipboard_content_s] = []

        for entry in contents {
            guard let mime = strdup(entry.mime) else { continue }
            cStrings.append(mime)
            let buffer = UnsafeMutableRawPointer.allocate(byteCount: max(entry.data.count, 1), alignment: 1)
            cDatas.append(buffer)
            entry.data.withUnsafeBytes { src in
                if let base = src.baseAddress {
                    buffer.copyMemory(from: base, byteCount: src.count)
                }
            }
            cContents.append(
                ghostty_clipboard_content_s(
                    mime: mime,
                    data: buffer.assumingMemoryBound(to: CChar.self),
                    len: entry.data.count
                )
            )
        }

        var cAvailable: [UnsafePointer<CChar>] = []
        for mime in available {
            guard let string = strdup(mime) else { continue }
            cStrings.append(string)
            cAvailable.append(UnsafePointer(string))
        }

        defer {
            for string in cStrings { free(string) }
            for data in cDatas { data.deallocate() }
        }

        cContents.withUnsafeBufferPointer { contentsBuffer in
            cAvailable.withUnsafeBufferPointer { availableBuffer in
                var complete = ghostty_clipboard_complete_s(
                    contents: contentsBuffer.baseAddress,
                    contents_len: contentsBuffer.count,
                    available: availableBuffer.baseAddress,
                    available_len: availableBuffer.count,
                    confirmed: false,
                    remember: false
                )
                ghostty_surface_complete_clipboard_request(surface, &complete, state)
            }
        }
    }
}
