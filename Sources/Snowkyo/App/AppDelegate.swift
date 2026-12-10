import AppKit
import Carbon.HIToolbox
import ServiceManagement
import UniformTypeIdentifiers

final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private var statusItem: NSStatusItem!
    private let menu = NSMenu()
    private var overlays: OverlayController!
    private let sound = SoundEngine()
    private var hotKey: HotKey?
    private var lastActiveApp: NSRunningApplication?
    private var ruleActive = false
    private let settings = Settings.shared

    func applicationDidFinishLaunching(_ notification: Notification) {
        overlays = OverlayController()
        overlays.onFullScreenChange = { [weak self] in self?.applyState() }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = statusItem.button {
            let image = NSImage(systemSymbolName: "snowflake", accessibilityDescription: "Snowkyo")
            image?.isTemplate = true
            button.image = image
        }
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu

        hotKey = HotKey(keyCode: kVK_ANSI_S, modifiers: controlKey | optionKey | cmdKey) { [weak self] in
            self?.toggleEnabled()
        }

        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(self, selector: #selector(appActivated(_:)),
                       name: NSWorkspace.didActivateApplicationNotification, object: nil)
        ws.addObserver(self, selector: #selector(screensChanged),
                       name: NSWorkspace.didWakeNotification, object: nil)
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(screensChanged),
                       name: NSApplication.didChangeScreenParametersNotification, object: nil)
        nc.addObserver(self, selector: #selector(settingsChanged),
                       name: Settings.didChange, object: nil)

        if let front = NSWorkspace.shared.frontmostApplication, front != .current {
            lastActiveApp = front
        }
        ruleActive = computeRuleActive()
        overlays.rebuild()
        applyState()
    }

    // MARK: - 상태

    private func computeRuleActive() -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return ruleActive }
        // 내 앱(설정 창 등)이 앞에 있을 때는 이전 상태를 유지한다
        if front == .current { return ruleActive }
        guard let bid = front.bundleIdentifier else { return false }
        return settings.hasRule(bid)
    }

    private func applyState() {
        overlays.enabled = settings.enabled
        overlays.ruleActive = ruleActive
        overlays.applyState()

        let soundActive = settings.enabled && settings.soundEnabled && !ruleActive
            && !overlays.allEnabledDisplaysFullScreen
        var volumes: [SoundKind: Double] = [:]
        for kind in SoundKind.allCases { volumes[kind] = settings.volume(kind) }
        sound.update(active: soundActive, master: settings.masterVolume, volumes: volumes)

        statusItem.button?.appearsDisabled = !settings.enabled || ruleActive
    }

    private func toggleEnabled() {
        settings.enabled.toggle()
        Log.state.notice("눈 내리기: \(self.settings.enabled ? "켬" : "끔", privacy: .public)")
    }

    @objc private func settingsChanged() { applyState() }

    @objc private func screensChanged() {
        overlays.rebuild()
        applyState()
    }

    @objc private func appActivated(_ note: Notification) {
        if let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
           app != .current {
            lastActiveApp = app
        }
        let active = computeRuleActive()
        if active != ruleActive {
            ruleActive = active
            let name = lastActiveApp?.localizedName ?? "?"
            Log.state.notice("정지 규칙 \(active ? "적용" : "해제", privacy: .public): \(name, privacy: .public)")
            applyState()
        }
    }

    // MARK: - 메뉴 막대 아이콘

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard menu === self.menu else { return }
        rebuildMenu()
    }

    private func statusText() -> String {
        if !settings.enabled { return "꺼짐 · ⌃⌥⌘S로 켜기" }
        if ruleActive {
            let name = lastActiveApp?.localizedName ?? "앱"
            return "쉬는 중 · \(name) 정지 규칙"
        }
        if !overlays.anyVisible && overlays.allEnabledDisplaysFullScreen { return "쉬는 중 · 전체 화면" }
        return "눈 내리는 중 · \(settings.snowType.title)"
    }

    private func item(_ title: String, _ action: Selector?, checked: Bool? = nil,
                      enabled: Bool = true) -> NSMenuItem {
        let it = NSMenuItem(title: title, action: action, keyEquivalent: "")
        it.target = self
        if let checked { it.state = checked ? .on : .off }
        it.isEnabled = enabled
        return it
    }

    private func sliderItem(_ title: String, value: Double, range: ClosedRange<Double>,
                            enabled: Bool = true, onChange: @escaping (Double) -> Void) -> NSMenuItem {
        let it = NSMenuItem()
        it.view = MenuSliderView(title: title, value: value, range: range, enabled: enabled, onChange: onChange)
        return it
    }

    private func segmentItem(_ title: String, options: [String], selected: Int,
                             onChange: @escaping (Int) -> Void) -> NSMenuItem {
        let it = NSMenuItem()
        it.view = MenuSegmentView(title: title, options: options, selected: selected, onChange: onChange)
        return it
    }

    private func rebuildMenu() {
        menu.removeAllItems()
        let s = settings

        menu.addItem(item(statusText(), nil, enabled: false))
        let toggle = item("눈 내리기", #selector(toggleEnabledAction), checked: s.enabled)
        toggle.keyEquivalent = "s"
        toggle.keyEquivalentModifierMask = [.control, .option, .command]
        menu.addItem(toggle)

        // 눈
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "눈"))
        for type in SnowType.allCases {
            let it = item(type.title, #selector(selectSnowType(_:)), checked: s.snowType == type)
            it.representedObject = type.rawValue
            menu.addItem(it)
        }
        menu.addItem(sliderItem("눈의 양", value: s.intensity, range: 0.2...2.5) { s.intensity = $0 })
        menu.addItem(sliderItem("바람 세기", value: s.windStrength, range: 0...1) { s.windStrength = $0 })
        let directions = WindDirection.allCases
        menu.addItem(segmentItem("바람 방향", options: directions.map(\.title),
                                 selected: directions.firstIndex(of: s.windDirection) ?? 0) {
            s.windDirection = directions[$0]
        })
        menu.addItem(item("창 위에 쌓이기", #selector(toggleAccumulate), checked: s.accumulate))
        menu.addItem(item("쌓인 눈 치우기", #selector(clearSnow)))

        // 소리
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "소리"))
        menu.addItem(item("소리 켜기", #selector(toggleSound), checked: s.soundEnabled))
        for kind in SoundKind.allCases {
            menu.addItem(sliderItem(kind.title, value: s.volume(kind), range: 0...1,
                                    enabled: s.soundEnabled) { s.setVolume($0, for: kind) })
        }
        menu.addItem(sliderItem("전체 음량", value: s.masterVolume, range: 0...1,
                                enabled: s.soundEnabled) { s.masterVolume = $0 })

        // 작업 방해 방지
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "작업 방해 방지"))
        menu.addItem(item("전체 화면 앱에서 쉬기", #selector(toggleFullScreenPause), checked: s.pauseInFullScreen))
        let captures = item("캡처·녹화에서 눈 숨기기", #selector(toggleHideFromCaptures), checked: s.hideFromCaptures)
        captures.toolTip = "끄면 스크린샷·화면 녹화·화면 공유에 눈이 찍힙니다"
        menu.addItem(captures)
        if let app = lastActiveApp, let bid = app.bundleIdentifier {
            let name = app.localizedName ?? bid
            menu.addItem(item("\(name) 앞에 있을 때 멈추기", #selector(toggleRuleForLastApp),
                              checked: s.hasRule(bid)))
        }
        menu.addItem(rulesMenuItem())
        menu.addItem(displaysMenuItem())

        menu.addItem(.separator())
        menu.addItem(item("로그인 시 열기", #selector(toggleLoginItem),
                          checked: SMAppService.mainApp.status == .enabled))
        let quit = NSMenuItem(title: "Snowkyo 종료", action: #selector(NSApplication.terminate(_:)),
                              keyEquivalent: "q")
        quit.target = NSApp
        menu.addItem(quit)
    }

    private func rulesMenuItem() -> NSMenuItem {
        let parent = NSMenuItem(title: "앱별 정지 규칙", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        if settings.rules.isEmpty {
            sub.addItem(item("규칙 없음", nil, enabled: false))
        } else {
            sub.addItem(item("이 앱이 앞에 있으면 눈과 소리를 멈춥니다", nil, enabled: false))
            for rule in settings.rules {
                let it = item(rule.name, #selector(removeRule(_:)), checked: true)
                it.representedObject = rule.bundleID
                it.toolTip = "선택하면 규칙을 지웁니다"
                if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: rule.bundleID) {
                    let icon = NSWorkspace.shared.icon(forFile: url.path)
                    icon.size = NSSize(width: 16, height: 16)
                    it.image = icon
                }
                sub.addItem(it)
            }
        }
        sub.addItem(.separator())
        sub.addItem(item("앱 추가…", #selector(addRuleFromPanel)))
        parent.submenu = sub
        return parent
    }

    private func displaysMenuItem() -> NSMenuItem {
        let parent = NSMenuItem(title: "화면별 눈", action: nil, keyEquivalent: "")
        let sub = NSMenu()
        sub.autoenablesItems = false
        for o in overlays.overlays {
            var title = o.name
            if overlays.fullScreenKeys.contains(o.key) && settings.pauseInFullScreen {
                title += " (전체 화면이라 쉬는 중)"
            }
            let it = item(title, #selector(toggleDisplay(_:)), checked: settings.isDisplayEnabled(o.key))
            it.representedObject = o.key
            sub.addItem(it)
        }
        parent.submenu = sub
        return parent
    }

    // MARK: - 메뉴 동작

    @objc private func toggleEnabledAction() { toggleEnabled() }

    @objc private func selectSnowType(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let type = SnowType(rawValue: raw) {
            settings.snowType = type
        }
    }

    @objc private func toggleAccumulate() { settings.accumulate.toggle() }
    @objc private func clearSnow() { overlays.clearSnow() }
    @objc private func toggleSound() { settings.soundEnabled.toggle() }
    @objc private func toggleFullScreenPause() { settings.pauseInFullScreen.toggle() }
    @objc private func toggleHideFromCaptures() { settings.hideFromCaptures.toggle() }

    @objc private func toggleRuleForLastApp() {
        guard let app = lastActiveApp, let bid = app.bundleIdentifier else { return }
        if settings.hasRule(bid) {
            settings.removeRule(bid)
        } else {
            settings.addRule(AppRule(bundleID: bid, name: app.localizedName ?? bid))
        }
        ruleActive = computeRuleActive()
        applyState()
    }

    @objc private func removeRule(_ sender: NSMenuItem) {
        guard let bid = sender.representedObject as? String else { return }
        settings.removeRule(bid)
        ruleActive = computeRuleActive()
        applyState()
    }

    @objc private func addRuleFromPanel() {
        let panel = NSOpenPanel()
        panel.title = "눈을 멈출 앱 고르기"
        panel.prompt = "추가"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            guard let bid = Bundle(url: url)?.bundleIdentifier else { continue }
            let name = FileManager.default.displayName(atPath: url.path)
                .replacingOccurrences(of: ".app", with: "")
            settings.addRule(AppRule(bundleID: bid, name: name))
        }
        ruleActive = computeRuleActive()
        applyState()
    }

    @objc private func toggleDisplay(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        settings.setDisplay(key, enabled: !settings.isDisplayEnabled(key))
    }

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled {
                try service.unregister()
            } else {
                try service.register()
            }
        } catch {
            let alert = NSAlert()
            alert.messageText = "로그인 항목을 바꾸지 못했습니다"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }
}
