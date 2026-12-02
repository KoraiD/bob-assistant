import AppKit
import Foundation

public enum HelperMode {
    /// Normal operation: connect to the core at this socket path.
    case connect(socketPath: String)
    /// Compatibility spike: observe the focused field for `seconds` and print per-event findings.
    case probe(seconds: Double)
    /// Standalone demo: show a ghost chip at the caret in any app.
}

/// Wires the observer, the chip and the socket together. Not unit-tested (needs a window server and
/// permissions); its pieces are tested individually and the whole is covered by the manual matrix.
/// State is only touched on the main thread; background callbacks (transcriber, capture) hop back with
/// `DispatchQueue.main.async`, hence `@unchecked Sendable`.
public final class HelperRuntime: @unchecked Sendable {
    private let mode: HelperMode
    private let observer = FocusObserver()
    private let chip = ChipPanel()
    private let keyTap = KeyTap()
    private let screen = ScreenContext()
    private let hotkeys = HotkeyCenter()
    private let menu = ActionMenuPanel()
    /// Copied text for the optional clipboard context (off unless the core turns it on).
    private let clipboardWatcher = ClipboardWatcher()
    /// The app whose selection the menu is working on (SA-7: replacement only goes there).
    private var selectionPID: pid_t = 0
    // Voice Dictation: audio and transcription stay in this process (VD-8).
    private let orb = OrbPanel()
    /// The Wisp (optional floating assistant). While it is on it draws the dictation state instead of the orb.
    private let wisp = WispPanel()
    private var wispOn = false
    private let wispMenu = WispMenuPanel()
    private var wispHotkey: Hotkey?
    private var status: StatusSurface { wispOn ? wisp : orb }
    private let recorder = AudioRecorder(testAudioFile: TestHooks.audioFile)
    /// The chip text on screen; written on the main thread, read by the key tap's thread (code review GT-14).
    private let shownChip = Locked<String?>(nil)
    private let transcriber = Transcriber()
    private var dictationModel: String?
    private var dictationLanguage = ""
    /// Vocabulary hint passed to whisper (custom words).
    private var dictationPrompt: String?
    /// Last known caret (AX coordinates), to place the orb.
    private var lastCaret: Rect?
    private var client: SocketClient?
    private var lastAccessibility = false
    private var lastScreenRecording = false
    /// Last `context_state` sent, so unchanged surroundings are not re-sent on every keystroke.
    private var lastContext: NativeEvent?
    private var permissionTimer: Timer?
    /// The text last checked for a typo (re-reads of the same text are not checked again).
    private var lastTypoCheck = ""

    public init(mode: HelperMode) { self.mode = mode }

    /// Never returns: runs the AppKit main loop.
    public func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)  // no Dock icon, never steals focus

        switch mode {
        case let .connect(path): startConnected(path: path)
        case let .probe(seconds): startProbe(seconds: seconds)
        }
        app.run()
        exit(0)
    }

    // MARK: connected mode

    /// The app delegate (NSApplication keeps it weakly): quit requests go to the core (code review SUP-04).
    private var quitForwarder: QuitForwarder?

    private func startConnected(path: String) {
        do {
            let client = try SocketClient.connect(path: path)
            self.client = client
            client.startReading(
                onCommand: { [weak self] cmd in DispatchQueue.main.async { self?.handle(cmd) } },
                onClose: { [weak self] in self?.exitCleanly(0) ?? exit(0) }  // the core went away (NB-5)
            )
            try client.send(NativeEvent.hello(version: BobNativeInfo.protocolVersion,
                                              pid: Int(ProcessInfo.processInfo.processIdentifier)))
            let forwarder = QuitForwarder { [weak self] in try? self?.client?.send(NativeEvent.quitRequested) }
            quitForwarder = forwarder
            NSApplication.shared.delegate = forwarder
        } catch {
            FileHandle.standardError.write(Data("bob-native: cannot connect to core: \(error)\n".utf8))
            exit(2)
        }
    }

    private func handle(_ command: CoreCommand) {
        switch command {
        case .helloAck:
            sendPermissions()
            startObserving()
            // Re-check permissions periodically: the user may grant them while we run (NB-6).
            permissionTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                self?.permissionTick()
            }
        case let .reject(reason):
            FileHandle.standardError.write(Data("bob-native: rejected by core: \(reason)\n".utf8))
            exit(3)
        case let .showChip(text, anchor):
            chip.show(text: text, caretAX: anchor)
            shownChip.value = chip.isVisible ? text : nil
        case .hideChip:
            chip.hide()
            shownChip.value = nil
        case let .insertText(text):
            // VD-9 / GT-3: never type into a secure field, whoever asked. Fails closed (code review SEC-09).
            if let refusal = InsertGuard.check() {
                try? client?.send(NativeEvent.insertRefused(reason: refusal.rawValue))
                break
            }
            // The Wisp's panel may be the key window (the user typed a question): close it so the text goes to the app
            // behind it, as the Insert button does.
            if wispMenu.isOpen {
                closeWispMenu()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { TextInserter.insert(text) }
            } else {
                TextInserter.insert(text)
            }
        case let .postKey(key):
            TextInserter.post(key, bindings: keyTap.currentBindings)
        case let .captureKeys(active):
            keyTap.isCapturing = active
            // While a suggestion is visible, re-check the field a few times a second: some apps (Chrome,
            // Slack) skip change notifications, which left a stale or frozen chip.
            observer.setWatching(active)
            if !active {
                chip.hide()
                shownChip.value = nil
            }
        case .requestPermissions:
            _ = Permissions.accessibilityTrusted(prompt: true)
            Permissions.requestMicrophoneIfPossible { [weak self] _ in
                DispatchQueue.main.async { self?.sendPermissions() }
            }
            sendPermissions()
        case let .setContextMode(scope, exclude, clipboard):
            screen.configure(scope: scope, exclude: exclude)
            clipboardWatcher.exclude = Set(exclude)
            clipboardWatcher.setEnabled(clipboard)
        case .requestScreenRecording:
            ScreenContext.requestPermission()
            sendPermissions()
        case let .showMenu(title, items, anchor, preview):
            menu.showMenu(title: title, items: items, anchorAX: anchor, preview: preview)
            keyTap.isMenuOpen = true
        case let .menuStatus(text, busy, error):
            keyTap.isMenuOpen = false
            menu.showStatus(text, busy: busy, error: error)
        case .hideMenu:
            keyTap.isMenuOpen = false
            menu.hideMenu()
        case let .replaceSelection(expected, text):
            SelectionIO.replace(expected: expected, text: text, pid: selectionPID) { [weak self] ok, method, error in
                try? self?.client?.send(NativeEvent.replaceResult(ok: ok, method: method, error: error))
            }
        case let .replaceBeforeCaret(expected, text):
            // Only if the text before the caret is still what the fix was made for, and never in a password field.
            // Accessibility can still show the misspelled word after the user typed on (Electron apps), so a
            // key that reached the app since the Tab cancels the fix (code review GT-09).
            guard TypoFixGuard.unchanged(keysAtTab: keyTap.passedKeysAtLastSwallow, keysNow: keyTap.passedKeys) else { break }
            if let refusal = InsertGuard.check() {
                try? client?.send(NativeEvent.insertRefused(reason: refusal.rawValue))
                break
            }
            guard let focused = AXReader.focusedElement() else { break }
            let snap = AXReader.snapshot(of: focused)
            guard TypoFix.applies(secure: snap.secure, beforeCaret: snap.beforeCaret, expected: expected) else { break }
            TextInserter.deleteBackward(expected.count)
            TextInserter.insert(text)
        case let .copyText(text):
            ClipboardWatcher.ignoreChanges(for: 2)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        case let .setDictation(hotkey, modelPath, language, prompt, sounds):
            dictationPrompt = prompt
            DictationSounds.enabled = sounds
            configureDictation(hotkey: hotkey, modelPath: modelPath, language: language)
        case .startRecording:
            startRecording()
        case let .stopRecording(transcribe):
            stopRecording(transcribe: transcribe)
        case let .orb(state, text):
            status.show(state, text: text, caretAX: lastCaret)
        case let .setWisp(enabled, hideForSharing, voiceFunction, hotkey, positions, switches, assistant):
            if wispOn && !enabled { wisp.hideOrb() }
            if !enabled {
                orb.hideOrb()
                closeWispMenu()
            }
            wispOn = enabled
            wispMenu.model.switches = switches
            wispMenu.model.assistant = assistant
            wispMenu.model.voiceFunction = voiceFunction
            wispHotkey = hotkey
            wispMenu.model.shortcutHint = enabled ? HotkeyLabel.hint(for: hotkey) : ""
            if enabled, let hotkey {
                if !hotkeys.register(hotkey, slot: .wisp) {
                    try? client?.send(NativeEvent.error(message: "the Wisp shortcut is taken by another app"))
                }
            } else {
                hotkeys.unregister(.wisp)
            }
            wisp.configure(enabled: enabled, hideForSharing: hideForSharing, positions: positions)
        case let .setHotkey(hotkey):
            // Nil turns the Selection shortcut off: nothing is registered and nothing is swallowed.
            guard let hotkey else {
                hotkeys.unregister(.selection)
                break
            }
            if !hotkeys.register(hotkey) {
                try? client?.send(NativeEvent.error(message: "hotkey unavailable"))
                hotkeys.register(HotkeyCenter.defaultHotkey)
            }
        case let .setGhostKeys(acceptWord, acceptAll, dismiss):
            keyTap.setBindings(GhostKeyBindings(acceptWord: acceptWord, acceptAll: acceptAll, dismiss: dismiss))
        case let .setActionHotkeys(list):
            let failed = hotkeys.registerActions(list)
            if !failed.isEmpty {
                let names = failed.map(String.init).joined(separator: ",")
                try? client?.send(NativeEvent.error(message: "action shortcut unavailable: \(names)"))
            }
        case let .assistantSubmit(id, text):
            wispAssistantSubmit(id: id, text: text)
        case let .assistantRead(id, call, what):
            wispRead(id: id, call: call, what: what)
        case let .assistantStep(id, text):
            wispMenu.model.addStep(id: id, text)
        case let .assistantConfirm(id, call, title, detail, warning):
            wispMenu.model.askConfirm(id: id, call: call, title: title, detail: detail, warning: warning)
            updateWispTask()
        case let .assistantAnswer(id, state, text):
            wispMenu.model.showAnswer(id: id, state: state, text: text)
            updateWispTask()
        case .quit:
            exitCleanly(0)
        case .unknown:
            break
        }
    }

    private func sendPermissions() {
        let ax = Permissions.accessibilityTrusted()
        let screenRecording = ScreenContext.permitted
        lastAccessibility = ax
        lastScreenRecording = screenRecording
        try? client?.send(NativeEvent.permissions(accessibility: ax, microphone: Permissions.microphoneStatus(),
                                                  screenRecording: screenRecording))
    }

    private func permissionTick() {
        let ax = Permissions.accessibilityTrusted()
        if ax != lastAccessibility || ScreenContext.permitted != lastScreenRecording {
            sendPermissions()
            if ax { observer.stop(); startObserving() }  // observers cannot attach while untrusted
        }
    }

    /// Test hook (`TestHooks.mainStallMs`, hooks builds only): block the main thread every 2.5 s, to stand in for a
    /// slow Accessibility read (an app that is busy or not responding). Used to prove typing never waits for it.
    private func startStallTestIfRequested() {
        guard let ms = TestHooks.mainStallMs else { return }
        FileHandle.standardError.write(Data("bob-native: test stall of \(ms) ms every 2.5 s is on\n".utf8))
        Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { _ in usleep(useconds_t(ms) * 1000) }
    }

    private func startObserving() {
        startStallTestIfRequested()
        AXReader.limitMessagingTimeout()
        observeWake()
        observer.onSnapshot = { [weak self] snap, reason in self?.forward(snap, reason) }
        observer.start()
        keyTap.onKey = { [weak self] key in
            try? self?.client?.send(NativeEvent.key(key, shown: self?.shownChip.value))
        }
        // Typed text travels like `text_state` (never logged), only while a chip is shown.
        keyTap.onEdit = { [weak self] kind, text in
            try? self?.client?.send(NativeEvent.edit(kind: kind, text: text))
        }
        hotkeys.onPress = { [weak self] slot in
            switch slot {
            case .selection: self?.selectionHotkey()
            case .dictation: try? self?.client?.send(NativeEvent.dictationKey(pressed: true))
            case .wisp: self?.toggleWispMenu()
            default: if let i = slot.actionIndex { self?.selectionHotkey(action: i) }
            }
        }
        hotkeys.onRelease = { [weak self] slot in
            if slot == .dictation { try? self?.client?.send(NativeEvent.dictationKey(pressed: false)) }
        }
        hotkeys.register(HotkeyCenter.defaultHotkey, slot: .selection)
        recorder.onLevel = { [weak self] level in self?.status.setLevel(level) }
        wisp.onClick = { [weak self] in self?.toggleWispMenu() }
        wisp.onClose = { [weak self] in
            // Gone at once; the core turns the setting off and confirms with set_wisp.
            self?.closeWispMenu()
            self?.wisp.configure(enabled: false, hideForSharing: false, positions: [])
            self?.wispOn = false
            try? self?.client?.send(NativeEvent.wispAction(kind: "turn_off", value: nil))
        }
        wispMenu.model.send = { [weak self] kind, value in
            try? self?.client?.send(NativeEvent.wispAction(kind: kind, value: value))
        }
        wispMenu.onClose = { [weak self] in self?.keyTap.isWispOpen = false }
        wispMenu.model.onAsk = { [weak self] id, question, chips, target in
            self?.wispAsk(id: id, question: question, chips: chips, target: target)
            self?.updateWispTask()
        }
        wispMenu.model.onTask = { [weak self] id, text, kind, target in
            self?.wispTask(id: id, text: text, kind: kind, target: target)
            self?.updateWispTask()
        }
        wispMenu.model.sendConfirm = { [weak self] id, call, allow in
            try? self?.client?.send(NativeEvent.assistantConfirmed(id: id, call: call, allow: allow))
            self?.updateWispTask()
        }
        wispMenu.model.sendAssistant = { [weak self] id, kind in
            guard let self else { return }
            guard kind == "insert" else {
                try? self.client?.send(NativeEvent.assistantAction(id: id, kind: kind))
                if kind == "stop" { self.updateWispTask() }
                return
            }
            // The text goes to the app behind the panel: close the panel first so that app has the keyboard.
            self.keyTap.isWispOpen = false
            self.wispMenu.dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                try? self.client?.send(NativeEvent.assistantAction(id: id, kind: "insert"))
            }
        }
        wisp.onMoved = { [weak self] position in
            try? self?.client?.send(NativeEvent.wispMoved(display: position.display, x: position.x, y: position.y))
        }
        keyTap.onMenuKey = { [weak self] key in self?.menuKey(key) }
        menu.onClick = { [weak self] i in self?.chooseMenu(i) }
        clipboardWatcher.onText = { [weak self] text in try? self?.client?.send(NativeEvent.clipboardText(text: text)) }
        screen.onText = { [weak self] scope, app, text, ms in
            try? self?.client?.send(NativeEvent.screenText(scope: scope, appBundleId: app, text: text, ms: ms))
        }
        if !keyTap.install() {
            FileHandle.standardError.write(Data("bob-native: key tap unavailable (Accessibility not granted yet)\n".utf8))
        }
    }

    /// Exit after releasing the whisper model (see `Transcriber.shutdown`).
    func exitCleanly(_ code: Int32) -> Never {
        _ = recorder.stop(keep: false)
        transcriber.shutdown()
        exit(code)
    }

    // MARK: Voice Dictation

    private func configureDictation(hotkey: Hotkey?, modelPath: String?, language: String) {
        dictationLanguage = language
        if let hotkey {
            if !hotkeys.register(hotkey, slot: .dictation) {
                try? client?.send(NativeEvent.dictationError(reason: "the dictation hotkey is taken by another app"))
            }
        } else {
            hotkeys.unregister(.dictation)
        }
        guard modelPath != dictationModel else { return }
        dictationModel = modelPath
        transcriber.setModel(path: modelPath) { [weak self] failure in
            guard let self else { return }
            if failure == nil, modelPath != nil {
                // Warm up Metal so the first real dictation is not the slow one (measured: ~590 vs ~260 ms).
                self.transcriber.transcribe([Float](repeating: 0, count: 16_000), language: "en") { _ in }
            }
            DispatchQueue.main.async {
                try? self.client?.send(NativeEvent.dictationStatus(modelLoaded: failure == nil && modelPath != nil,
                                                                   error: failure.map { "\($0)" }))
            }
        }
    }

    private func startRecording() {
        if Permissions.microphoneStatus() == .undetermined {
            Permissions.requestMicrophoneIfPossible { [weak self] _ in
                DispatchQueue.main.async { self?.sendPermissions() }
            }
        }
        // Voice edit: if text is selected (Accessibility only, never the clipboard while a key is held),
        // the spoken words become an instruction for it. The replacement goes to this app.
        if let element = AXReader.focusedElement(),
           let selected = VoiceEdit.selection(
               secure: AXReader.string(element, kAXSubroleAttribute) == (kAXSecureTextFieldSubrole as String),
               selected: AXReader.string(element, kAXSelectedTextAttribute)),
           let front = NSWorkspace.shared.frontmostApplication {
            selectionPID = front.processIdentifier
            try? client?.send(NativeEvent.dictationSelection(appBundleId: front.bundleIdentifier ?? "", text: selected))
        }
        DictationSounds.play(.start)
        do {
            try recorder.start()
        } catch let failure as AudioRecorder.Failure {
            try? client?.send(NativeEvent.dictationError(reason: "\(failure)"))
        } catch {
            try? client?.send(NativeEvent.dictationError(reason: "the microphone could not start"))
        }
    }

    private func stopRecording(transcribe: Bool) {
        var samples = recorder.stop(keep: transcribe)
        guard transcribe else { return }
        DictationSounds.play(.stop)
        // The start cue may be in the first few hundred samples; it is not speech.
        if DictationSounds.enabled { samples = Array(samples.dropFirst(16 * DictationSounds.startCueMs)) }
        let audioMs = samples.count / 16
        guard SpeechGate.hasSpeech(samples) else {
            try? client?.send(NativeEvent.transcript(text: "", language: nil, speech: false, audioMs: audioMs, transcribeMs: 0))
            return
        }
        let language = dictationLanguage.isEmpty ? nil : dictationLanguage
        transcriber.transcribe(samples, language: language, prompt: dictationPrompt) { [weak self] result in
            DispatchQueue.main.async {
                switch result {
                case let .success(r):
                    try? self?.client?.send(NativeEvent.transcript(text: r.text, language: r.language, speech: true,
                                                                   audioMs: audioMs, transcribeMs: r.ms))
                case .failure(.noModel):
                    try? self?.client?.send(NativeEvent.dictationError(reason: "no_model"))
                case let .failure(f):
                    try? self?.client?.send(NativeEvent.dictationError(reason: "\(f)"))
                }
            }
        }
    }

    // MARK: Wake from sleep

    /// After sleep, models may have been paged out and the first suggestion or dictation would be slow: tell
    /// the core (it warms the built-in brain) and warm the speech model here. Waits a moment for the GPU and
    /// disks to settle first.
    private func observeWake() {
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(2)) {
                guard let self else { return }
                try? self.client?.send(NativeEvent.woke)
                self.transcriber.warmUp { ms in
                    if let ms { FileHandle.standardError.write(Data("bob-native: woke; speech model warmed up in \(ms) ms\n".utf8)) }
                }
            }
        }
    }

    // MARK: Selection Actions

    /// `action`: the custom action whose own shortcut was pressed (it runs without the menu).
    private func selectionHotkey(action: Int? = nil) {
        SelectionIO.read { [weak self] capture in
            guard let self else { return }
            self.selectionPID = capture.pid
            try? self.client?.send(NativeEvent.selection(
                appBundleId: capture.appBundleId, text: capture.text, secure: capture.secure,
                source: capture.source, anchor: capture.anchor, action: action))
        }
    }

    /// Open or close the Wisp's panel (click on the ghost, or its shortcut).
    private func toggleWispMenu() {
        guard wispOn else { return }
        if wispMenu.isOpen {
            closeWispMenu()
        } else {
            openWispMenu()
        }
    }

    /// Open the panel and read what is in front of the user (Accessibility only, nothing from quiet apps). The chat
    /// stays as it was: a question that was running while the panel was closed is still there.
    private func openWispMenu() {
        guard wispOn else { return }
        wispMenu.model.target = AssistantReader.read(exclude: screen.policy.exclude)
        wispMenu.model.chips = AssistantChips()
        wispMenu.open(near: wisp.ghostFrame)
        keyTap.isWispOpen = true
        updateWispTask()
    }

    /// Closing the panel hides it; a question that is still running keeps running and the ghost shows it.
    private func closeWispMenu() {
        keyTap.isWispOpen = false
        wispMenu.dismiss()
        updateWispTask()
    }

    /// What the ghost shows about the assistant: working, an answer waiting, or a failure waiting.
    private func updateWispTask() {
        let model = wispMenu.model
        if model.pendingConfirm {
            wisp.setTask(.attention)
        } else if model.working {
            wisp.setTask(.working)
        } else if model.unseen {
            wisp.setTask(model.unseenFailed ? .failed : .ready)
        } else {
            wisp.setTask(.none)
        }
    }

    /// A question to send: capture screen text when the user attached it, then hand everything to the core.
    private func wispAsk(id: Int, question: String, chips: AssistantChips, target: AssistantTarget) {
        guard let text = AssistantContextBuilder.question(question) else { return }
        guard let scopeName = chips.screen else {
            sendAssistantAsk(id: id, text: text, context: AssistantContextBuilder.context(target: target, chips: chips, screen: nil))
            return
        }
        guard ScreenContext.permitted else {
            ScreenContext.requestPermission()
            wispMenu.model.showAnswer(id: id, state: .error, text: "Allow Screen Recording for BOB in System Settings > "
                + "Privacy & Security, then ask again. Nothing was sent.")
            return
        }
        let scope: ContextScope = scopeName == "all_windows" ? .allScreens : .activeWindow
        let exclude = screen.policy.exclude
        let pid = target.pid
        Task.detached(priority: .userInitiated) { [weak self] in
            let recognized = (try? await ScreenContext.assistantCapture(scope: scope, pid: pid, exclude: exclude)) ?? ""
            DispatchQueue.main.async {
                guard let self else { return }
                let context = AssistantContextBuilder.context(target: target, chips: chips, screen: recognized)
                self.sendAssistantAsk(id: id, text: text, context: context, screenAsked: true)
            }
        }
    }

    /// The window a watch looks at: the app the user was in when they started it.
    private var watchPid: pid_t?

    /// Start a task or a watch from the Tasks tab (phase 4). A watch needs the window it was started from, Screen
    /// Recording, and an app that is not quiet.
    private func wispTask(id: Int, text: String, kind: String, target: AssistantTarget) {
        if kind == "watch" {
            guard target.pid != 0, !screen.policy.exclude.contains(target.app) else {
                wispMenu.model.failTask(id: id, "BOB cannot watch this window. Open the Wisp from the window you want to watch.")
                return
            }
            guard ScreenContext.permitted else {
                ScreenContext.requestPermission()
                wispMenu.model.failTask(id: id, "Allow Screen Recording for BOB in System Settings > Privacy & Security, "
                    + "then start the watch again. Nothing was read.")
                return
            }
            watchPid = target.pid
        }
        try? client?.send(NativeEvent.assistantTask(id: id, text: text, kind: kind))
    }

    /// The watched window's text, or `WatchGuard.hidden` when it may not be read right now.
    private func readWatch(reply: @escaping (String) -> Void) {
        let exclude = screen.policy.exclude
        guard let pid = watchPid, ScreenContext.permitted else { return reply(WatchGuard.hidden) }
        let onScreen = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []).compactMap { window -> pid_t? in
                (window[kCGWindowLayer as String] as? Int) == 0 ? (window[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) : nil
            }
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
        guard WatchGuard.mayRead(bundle: bundle, pid: pid, exclude: exclude, own: ScreenContext.ownBundleIds,
                                 onScreen: onScreen) else { return reply(WatchGuard.hidden) }
        Task.detached(priority: .utility) {
            let text = (try? await ScreenContext.assistantCapture(scope: .activeWindow, pid: pid, exclude: exclude)) ?? ""
            DispatchQueue.main.async { reply(text.isEmpty ? WatchGuard.hidden : text) }
        }
    }

    /// The assistant asked to read something (phase 3). Selection, field text and window title come from a fresh
    /// Accessibility read; screen text and the window list were already allowed by the user in the panel.
    private func wispRead(id: Int, call: Int, what: String) {
        func reply(_ text: String) {
            try? client?.send(NativeEvent.assistantReadResult(id: id, call: call, text: text))
        }
        let exclude = screen.policy.exclude
        switch what {
        case "selection", "field", "window_title":
            let target = AssistantReader.read(exclude: exclude)
            reply((what == "selection" ? target.selection : what == "field" ? target.field : target.windowTitle) ?? "")
        case "window_list":
            reply(WindowLister.read(exclude: exclude))
        case "watch":
            readWatch(reply: reply)
        case "this_window", "all_windows":
            guard ScreenContext.permitted else {
                ScreenContext.requestPermission()
                reply("Screen Recording is not allowed for BOB, so the screen could not be read.")
                return
            }
            let pid = AssistantReader.read(exclude: exclude).pid
            let scope: ContextScope = what == "all_windows" ? .allScreens : .activeWindow
            Task.detached(priority: .userInitiated) {
                let text = (try? await ScreenContext.assistantCapture(scope: scope, pid: pid, exclude: exclude)) ?? ""
                DispatchQueue.main.async { reply(text) }
            }
        default:
            reply("")
        }
    }

    private func sendAssistantAsk(id: Int, text: String, context: AssistantContext, screenAsked: Bool = false) {
        wispMenu.model.setUsed(id: id, AssistantContextBuilder.usedSummary(context, screenAsked: screenAsked))
        try? client?.send(NativeEvent.assistantAsk(id: id, text: text, context: context))
    }

    /// A question the user spoke (the Ask voice function): open the panel, show it thinking, send it with the
    /// default attachments (never screen text).
    private func wispAssistantSubmit(id: Int, text: String) {
        guard wispOn else { return }
        if !wispMenu.isOpen { openWispMenu() }
        wispMenu.model.tab = .ask
        wispMenu.model.beginSpoken(id: id, text: text)
        updateWispTask()
        wispAsk(id: id, question: text, chips: AssistantChips(), target: wispMenu.model.target)
    }

    private func menuKey(_ key: MenuKey) {
        // Esc while the Wisp's panel is open closes it (only Esc is taken, see KeyDecision.decide).
        if wispMenu.isOpen, !menu.isMenuVisible {
            if key == .escape { closeWispMenu() }
            return
        }
        guard menu.isMenuVisible else { keyTap.isMenuOpen = false; return }
        switch menu.move(key) {
        case .moved: break
        case let .chose(i): chooseMenu(i)
        case .cancelled: cancelMenu()
        }
    }

    private func chooseMenu(_ index: Int) {
        keyTap.isMenuOpen = false
        try? client?.send(NativeEvent.menuChoice(index: index))
    }

    private func cancelMenu() {
        keyTap.isMenuOpen = false
        menu.hideMenu()
        try? client?.send(NativeEvent.menuCancel)
    }

    private func forward(_ snap: AXSnapshot, _ reason: FocusObserver.Reason) {
        // Switching away from the app closes an open action menu (SA-7).
        if reason == .appActivated, menu.isMenuVisible, snap.pid != selectionPID { cancelMenu() }
        if let caret = snap.caret { lastCaret = caret }
        if reason == .appActivated { lastCaret = snap.caret }
        let plan = SnapshotPlan.make(reason: reason, editable: snap.editable, secure: snap.secure,
                                     selectionLen: snap.selectionLen)
        if plan.sendFocus {
            try? client?.send(NativeEvent.focus(appBundleId: snap.appBundleId, appName: snap.appName,
                                                secure: snap.secure, editable: snap.editable))
        }
        guard plan.sendTextState else { return }
        try? client?.send(NativeEvent.textState(
            appBundleId: snap.appBundleId, secure: snap.secure, beforeCaret: snap.beforeCaret ?? "",
            selectionLen: snap.selectionLen ?? 0, caret: snap.caret))
        guard plan.sendContext else { return }
        let before = (snap.beforeCaret ?? "").replacingOccurrences(of: "\u{a0}", with: " ")
        if plan.checkTypo, before != lastTypoCheck {
            lastTypoCheck = before
            // Snapshots are delivered on the main run loop.
            if let t = Stall.measure("typo check", { MainActor.assumeIsolated { TypoFinder.find(in: before) } }) {
                try? client?.send(NativeEvent.typo(word: t.word, fix: t.fix, trailing: t.trailing))
            }
        }
        let context = NativeEvent.contextState(appBundleId: snap.appBundleId, windowTitle: snap.windowTitle,
                                               afterCaret: snap.afterCaret ?? "")
        if context != lastContext {
            lastContext = context
            try? client?.send(context)
        }
        if plan.offerScreenCapture {
            screen.maybeCapture(appBundleId: snap.appBundleId, pid: snap.pid, windowTitle: snap.windowTitle,
                                secure: snap.secure)
        }
    }

    /// Explain which app needs the permission, open the right Settings pane and exit.
    private func failUntrusted() -> Never {
        print(Permissions.accessibilityHelp(termProgram: ProcessInfo.processInfo.environment["TERM_PROGRAM"]))
        NSWorkspace.shared.open(Permissions.settingsURL(for: .accessibility))
        exit(1)
    }

    // MARK: probe

    private func startProbe(seconds: Double) {
        let trusted = Permissions.accessibilityTrusted(prompt: true)
        print(#"{"probe":"start","accessibility_trusted":\#(trusted),"seconds":\#(seconds)}"#)
        guard trusted else { failUntrusted() }
        print("Click into a text field in the app to test, then type for \(Int(seconds)) seconds. No typed text is printed.")
        let started = Date()
        var lastPrint = Date.distantPast
        var samples = 0, withCaret = 0, secureSeen = 0
        var sources = [String: Int]()
        var apps = Set<String>()
        observer.onSnapshot = { snap, reason in
            samples += 1
            if snap.caret != nil { withCaret += 1 }
            if let source = snap.caretSource { sources[source.rawValue, default: 0] += 1 }
            if snap.secure { secureSeen += 1 }
            apps.insert(snap.appBundleId)
            guard Date().timeIntervalSince(lastPrint) > 0.25 else { return }
            lastPrint = Date()
            var row: [String: Any] = [
                "t": (Date().timeIntervalSince(started) * 100).rounded() / 100,
                "reason": reason.rawValue,
                "app": snap.appBundleId,
                "role": snap.role ?? NSNull(),
                "subrole": snap.subrole ?? NSNull(),
                "secure": snap.secure,
                "editable": snap.editable,
                "value_len": snap.valueLength ?? NSNull(),
                "before_caret_len": snap.beforeCaret?.count ?? NSNull(),
                "caret_found": snap.caret != nil,
                "caret_source": snap.caretSource?.rawValue ?? NSNull(),
                "frame_found": snap.elementFrame != nil,
            ]
            if let c = snap.caret { row["caret"] = ["x": c.x, "y": c.y, "w": c.width, "h": c.height] }
            if let data = try? JSONSerialization.data(withJSONObject: row, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { print(s) }
        }
        observer.start()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [observer] in
            var summary: [String: Any] = [
                "probe": "summary", "samples": samples, "samples_with_caret": withCaret,
                "secure_fields_seen": secureSeen, "apps": apps.sorted(), "caret_sources": sources,
                "ax_notifications": observer.notificationCounts,
            ]
            // What one read of the focused field costs (code review P-02): the whole snapshot and its
            // window-title part, in milliseconds. Metadata only.
            if let timing = AXReader.timeSnapshots(count: 100) { summary["snapshot_ms"] = timing }
            if let data = try? JSONSerialization.data(withJSONObject: summary, options: [.sortedKeys]),
               let s = String(data: data, encoding: .utf8) { print(s) }
            exit(0)
        }
    }
}

/// A value shared between the main thread and the key tap's thread.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) {
        stored = value
    }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
