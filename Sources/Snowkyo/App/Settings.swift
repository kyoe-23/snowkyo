import Foundation

enum SnowType: String, CaseIterable {
    case powder, graupel, flakes

    var title: String {
        switch self {
        case .powder: return "가루눈"
        case .graupel: return "싸락눈"
        case .flakes: return "함박눈"
        }
    }
}

enum SoundKind: String, CaseIterable {
    case wind, forest, fire

    var title: String {
        switch self {
        case .wind: return "바람"
        case .forest: return "눈 오는 숲"
        case .fire: return "벽난로"
        }
    }

    var defaultVolume: Double {
        switch self {
        case .wind: return 0.5
        case .forest: return 0.4
        case .fire: return 0.6
        }
    }
}

enum WindDirection: String, CaseIterable {
    case left, right

    var title: String {
        switch self {
        case .left: return "← 왼쪽"
        case .right: return "오른쪽 →"
        }
    }

    /// 화면 가로축에서의 부호
    var sign: Double { self == .left ? -1 : 1 }
}

struct AppRule: Codable, Equatable {
    var bundleID: String
    var name: String
}

/// 설정값. 값이 바뀌면 UserDefaults에 저장하고 didChange 알림을 보낸다.
final class Settings {
    static let shared = Settings()
    static let didChange = Notification.Name("SnowkyoSettingsDidChange")

    private let defaults = UserDefaults.standard
    /// 처음 켤 때의 바람: 오른쪽으로 약하게
    private static let defaultWind = 0.15

    var enabled: Bool { didSet { save("enabled", enabled) } }
    var snowType: SnowType { didSet { save("snowType", snowType.rawValue) } }
    /// 눈의 양 배율 (0.2 ~ 2.5)
    var intensity: Double { didSet { save("intensity", intensity) } }
    /// 바람 세기 (0에서 1). 0이면 일정한 바람 없이 약한 돌풍만 분다.
    var windStrength: Double { didSet { save("windStrength", windStrength) } }
    var windDirection: WindDirection { didSet { save("windDirection", windDirection.rawValue) } }
    /// 눈에 주는 바람 (-1 왼쪽으로 셈, 0 없음, 1 오른쪽으로 셈)
    var wind: Double { windDirection.sign * windStrength }
    var accumulate: Bool { didSet { save("accumulate", accumulate) } }

    var soundEnabled: Bool { didSet { save("soundEnabled", soundEnabled) } }
    var masterVolume: Double { didSet { save("masterVolume", masterVolume) } }
    private(set) var volumes: [SoundKind: Double]

    var pauseInFullScreen: Bool { didSet { save("pauseInFullScreen", pauseInFullScreen) } }
    private(set) var rules: [AppRule]
    private(set) var disabledDisplays: Set<String>
    /// 스크린샷·화면 녹화·화면 공유에서 눈 창을 뺄지. 끄면 눈이 캡처에 찍힌다.
    var hideFromCaptures: Bool { didSet { save("hideFromCaptures", hideFromCaptures) } }

    private init() {
        let d = defaults
        enabled = d.object(forKey: "enabled") as? Bool ?? true
        snowType = SnowType(rawValue: d.string(forKey: "snowType") ?? "") ?? .powder
        intensity = d.object(forKey: "intensity") as? Double ?? 1.0
        // 0.1.2까지는 방향과 세기를 한 값(키 "wind", -1 왼쪽에서 1 오른쪽)으로 저장했다. 그 값이 있으면 옮겨 온다.
        let legacyWind = d.object(forKey: "wind") as? Double ?? Settings.defaultWind
        windStrength = d.object(forKey: "windStrength") as? Double ?? min(1, abs(legacyWind))
        windDirection = WindDirection(rawValue: d.string(forKey: "windDirection") ?? "")
            ?? (legacyWind < 0 ? .left : .right)
        accumulate = d.object(forKey: "accumulate") as? Bool ?? true
        soundEnabled = d.object(forKey: "soundEnabled") as? Bool ?? false
        masterVolume = d.object(forKey: "masterVolume") as? Double ?? 0.8
        var v: [SoundKind: Double] = [:]
        for k in SoundKind.allCases {
            v[k] = d.object(forKey: "volume.\(k.rawValue)") as? Double ?? k.defaultVolume
        }
        volumes = v
        pauseInFullScreen = d.object(forKey: "pauseInFullScreen") as? Bool ?? true
        if let data = d.data(forKey: "rules"),
           let decoded = try? JSONDecoder().decode([AppRule].self, from: data) {
            rules = decoded
        } else {
            rules = []
        }
        disabledDisplays = Set(d.stringArray(forKey: "disabledDisplays") ?? [])
        // 0.2.0까지는 메뉴 없이 점검용 키 "showInScreenshots"(켜면 찍힘)로만 바꿀 수 있었다. 그 값이 있으면 옮겨 온다.
        hideFromCaptures = d.object(forKey: "hideFromCaptures") as? Bool ?? !d.bool(forKey: "showInScreenshots")
    }

    func volume(_ kind: SoundKind) -> Double { volumes[kind] ?? 0 }

    func setVolume(_ value: Double, for kind: SoundKind) {
        volumes[kind] = value
        save("volume.\(kind.rawValue)", value)
    }

    func hasRule(_ bundleID: String) -> Bool {
        rules.contains { $0.bundleID == bundleID }
    }

    func addRule(_ rule: AppRule) {
        guard !hasRule(rule.bundleID) else { return }
        rules.append(rule)
        saveRules()
    }

    func removeRule(_ bundleID: String) {
        rules.removeAll { $0.bundleID == bundleID }
        saveRules()
    }

    func isDisplayEnabled(_ key: String) -> Bool { !disabledDisplays.contains(key) }

    func setDisplay(_ key: String, enabled on: Bool) {
        if on { disabledDisplays.remove(key) } else { disabledDisplays.insert(key) }
        save("disabledDisplays", Array(disabledDisplays))
    }

    private func saveRules() {
        let data = try? JSONEncoder().encode(rules)
        save("rules", data)
    }

    private func save(_ key: String, _ value: Any?) {
        defaults.set(value, forKey: key)
        NotificationCenter.default.post(name: Settings.didChange, object: self)
    }
}
