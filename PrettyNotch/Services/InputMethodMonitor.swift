import AppKit
import Carbon

/// The selected keyboard input source in a form the notch can render compactly.
struct InputMethod: Equatable, Sendable {
    let id: String
    let name: String
    let shortName: String
}

/// Watches the system keyboard input source so the collapsed wing can show the
/// current layout or IME when there is no now-playing information.
@MainActor
final class InputMethodMonitor {
    var onChange: ((InputMethod?) -> Void)?

    private var sourceObserver: NSObjectProtocol?
    private var activationObserver: NSObjectProtocol?
    private var lastID: String?

    func start() {
        guard sourceObserver == nil else { return }
        refresh()

        sourceObserver = DistributedNotificationCenter.default.addObserver(
            forName: Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }

        // Some input methods switch without posting the Carbon notification
        // (for example when an app with its own input context becomes active).
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refresh()
            }
        }
    }

    func stop() {
        if let sourceObserver {
            DistributedNotificationCenter.default.removeObserver(sourceObserver)
            self.sourceObserver = nil
        }
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
            self.activationObserver = nil
        }
    }

    private func refresh() {
        guard let source = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue() else {
            publish(nil)
            return
        }

        let id = property(source, kTISPropertyInputSourceID) ?? ""
        let localizedName = property(source, kTISPropertyLocalizedName) ?? id
        guard !id.isEmpty || !localizedName.isEmpty else {
            publish(nil)
            return
        }

        let method = InputMethod(
            id: id,
            name: Self.displayName(id: id, localizedName: localizedName),
            shortName: Self.shortName(id: id, name: localizedName)
        )
        publish(method)
    }

    private func publish(_ method: InputMethod?) {
        guard method?.id != lastID else { return }
        lastID = method?.id
        onChange?(method)
    }

    private func property(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let raw = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(raw).takeUnretainedValue() as String
    }

    // MARK: - Display names

    private static func displayName(id: String, localizedName: String) -> String {
        let key = id.lowercased()
        if key.contains("scim") {
            return localizedName.localizedCaseInsensitiveContains("traditional") ? "繁体拼音" : "简体拼音"
        }
        if key.contains("tcim") { return "注音输入法" }
        if key.contains("japanese") { return "日文输入法" }
        if key.contains("korean") { return "韩文输入法" }
        if key.contains("sogou") { return "搜狗输入法" }
        if key.contains("qq") { return "QQ 输入法" }
        if key.contains("wetype") || key.contains("wechat") { return "微信输入法" }
        if key.contains("baidu") { return "百度输入法" }
        if key.contains("iflytek") { return "讯飞输入法" }
        if key.contains("keylayout.abc") { return "ABC" }
        if key.contains("keylayout.us") { return "美式键盘" }
        if key.contains("keylayout.british") { return "英式键盘" }
        return localizedName
    }

    private static func shortName(id: String, name: String) -> String {
        let key = id.lowercased()
        if key.contains("scim") { return "拼音" }
        if key.contains("tcim") { return "注音" }
        if key.contains("japanese") { return "日文" }
        if key.contains("korean") { return "한글" }
        if key.contains("sogou") { return "搜狗" }
        if key.contains("qq") { return "QQ" }
        if key.contains("wetype") || key.contains("wechat") { return "微信" }
        if key.contains("baidu") { return "百度" }
        if key.contains("iflytek") { return "讯飞" }
        if key.contains("keylayout.abc") { return "ABC" }
        if key.contains("keylayout.us") { return "US" }
        if key.contains("keylayout.british") { return "UK" }

        if name.localizedCaseInsensitiveContains("pinyin") { return "拼音" }
        if name.localizedCaseInsensitiveContains("hiragana") { return "かな" }
        if name.localizedCaseInsensitiveContains("katakana") { return "カナ" }
        if name.localizedCaseInsensitiveContains("bopomofo") { return "注音" }
        if name.localizedCaseInsensitiveContains("korean") { return "한글" }
        if name.localizedCaseInsensitiveContains("sogou") { return "搜狗" }

        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.count <= 4 ? trimmed : String(trimmed.prefix(3))
    }
}
