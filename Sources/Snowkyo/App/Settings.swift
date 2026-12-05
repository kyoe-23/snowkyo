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

struct AppRule: Codable, Equatable {
    var bundleID: String
    var name: String
}

/// 설정값. 값이 바뀌면 UserDefaults에 저장하고 didChange 알림을 보낸다.
final class Settings {
    static let shared = Settings()
    static let didChange = Notification.Name("SnowkyoSettingsDidChange")

    private let defaults = UserDefaults.standard

    var enabled: Bool { didSet { save("enabled", enabled) } }
    var snowType: SnowType { didSet { save("snowType", snowType.rawValue) } }
    /// 눈의 양 배율 (0.2 ~ 2.5)
    var intensity: Double { didSet { save("intensity", intensity) } }
    /// 바람 방향과 세기 (-1 왼쪽 ~ 1 오른쪽)
    var wind: Double { didSet { save("wind", wind) } }
    var accumulate: Bool { didSet { save("accumulate", accumulate) } }

    var soundEnabled: Bool { didSet { save("soundEnabled", soundEnabled) } }
    var masterVolume: Double { didSet { save("masterVolume", masterVolume) } }
    private(set) var volumes: [SoundKind: Double]

    var pauseInFullScreen: Bool { didSet { save("pauseInFullScreen", pauseInFullScreen) } }
    private(set) var rules: [AppRule]
    private(set) var disabledDisplays: Set<String>
    /// 개발·점검용: 눈을 스크린샷에 찍히게 한다. 메뉴에는 없고 실행할 때 한 번 읽는다.
    let showInScreenshots: Bool

    private init() {
        let d = defaults
        enabled = d.object(forKey: "enabled") as? Bool ?? true
        snowType = SnowType(rawValue: d.string(forKey: "snowType") ?? "") ?? .powder
        intensity = d.object(forKey: "intensity") as? Double ?? 1.0
        wind = d.object(forKey: "wind") as? Double ?? 0.15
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
        showInScreenshots = d.bool(forKey: "showInScreenshots")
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
