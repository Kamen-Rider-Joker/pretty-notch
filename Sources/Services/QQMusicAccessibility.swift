import AppKit
import ApplicationServices

/// Reads and controls QQ Music through its accessibility tree.
///
/// QQ Music does not expose AppleScript or MediaRemote metadata on macOS 15.4+,
/// but its transport bar publishes the current track as an accessibility
/// description and the app menu exposes pressable playback commands. This is a
/// best-effort fallback: it needs Accessibility permission and only sees the
/// player while QQ Music has an accessible window.
enum QQMusicAccessibility {
    static let bundleID = "com.tencent.QQMusicMac"
    static let displayName = "QQ 音乐"

    struct Snapshot: Sendable {
        let title: String
        let artist: String
        let isPlaying: Bool
    }

    enum Command: Sendable {
        case play
        case pause
        case next
        case previous
    }

    @MainActor
    static func runningPID() -> pid_t? {
        NSWorkspace.shared.runningApplications.first {
            $0.bundleIdentifier == bundleID
        }?.processIdentifier
    }

    nonisolated static func fetch(pid: pid_t) -> Snapshot? {
        guard AXIsProcessTrusted() else { return nil }

        let app = AXUIElementCreateApplication(pid)
        guard let windows = copyValue(app, kAXWindowsAttribute as CFString) as? [AXUIElement] else {
            return nil
        }

        for window in windows {
            guard let panel = findControlPanel(window, depth: 0) else { continue }
            if let snapshot = parse(panel) {
                return snapshot
            }
        }
        return nil
    }

    nonisolated static func perform(_ command: Command, pid: pid_t) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        guard let entries = playbackMenuItems(pid: pid) else { return false }

        let titles: Set<String>
        switch command {
        case .play: titles = ["播放", "继续播放"]
        case .pause: titles = ["暂停"]
        case .next: titles = ["下一首"]
        case .previous: titles = ["上一首"]
        }

        guard
            let item = entries.first(where: {
                guard let title = stringValue($0, kAXTitleAttribute as CFString) else { return false }
                return titles.contains(title)
            })
        else { return false }

        return AXUIElementPerformAction(item, kAXPressAction as CFString) == .success
    }

    // MARK: - Metadata

    nonisolated private static func findControlPanel(
        _ element: AXUIElement,
        depth: Int
    ) -> AXUIElement? {
        let role = stringValue(element, kAXRoleAttribute as CFString) ?? ""
        if role == "AXScrollArea" || role == "AXOutline" || role == "AXTable" {
            return nil
        }
        if stringValue(element, kAXDescriptionAttribute as CFString) == "播放控制栏" {
            return element
        }
        guard depth < 4,
            let children = copyValue(element, kAXChildrenAttribute as CFString) as? [AXUIElement]
        else { return nil }

        for child in children {
            if let panel = findControlPanel(child, depth: depth + 1) {
                return panel
            }
        }
        return nil
    }

    nonisolated private static func parse(_ panel: AXUIElement) -> Snapshot? {
        guard let children = copyValue(panel, kAXChildrenAttribute as CFString) as? [AXUIElement] else {
            return nil
        }

        var title: String?
        var artist = ""
        var isPlaying: Bool?

        for child in children {
            let description = stringValue(child, kAXDescriptionAttribute as CFString) ?? ""
            if description.hasPrefix("歌曲名：") {
                guard let parsed = parseTrackDescription(description) else { continue }
                title = parsed.title
                artist = parsed.artist
            } else if description == "暂停播放" {
                isPlaying = true
            } else if description == "播放" || description == "继续播放" {
                isPlaying = false
            }
        }

        guard let title, !title.isEmpty else { return nil }
        return Snapshot(title: title, artist: artist, isPlaying: isPlaying ?? true)
    }

    nonisolated private static func parseTrackDescription(_ description: String) -> (
        title: String, artist: String
    )? {
        let prefix = "歌曲名："
        let separator = " - 歌手名："
        guard description.hasPrefix(prefix) else { return nil }

        let payload = String(description.dropFirst(prefix.count))
        if let range = payload.range(of: separator) {
            let title = String(payload[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
            let artist = String(payload[range.upperBound...]).trimmingCharacters(in: .whitespaces)
            return title.isEmpty ? nil : (title, artist)
        }
        let title = payload.trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (title, "")
    }

    // MARK: - Transport menu

    nonisolated private static func playbackMenuItems(pid: pid_t) -> [AXUIElement]? {
        let app = AXUIElementCreateApplication(pid)
        guard let children = copyValue(app, kAXChildrenAttribute as CFString) as? [AXUIElement],
            let menuBar = children.first(where: {
                stringValue($0, kAXRoleAttribute as CFString) == "AXMenuBar"
            }),
            let barItems = copyValue(menuBar, kAXChildrenAttribute as CFString) as? [AXUIElement],
            let playbackItem = barItems.first(where: {
                stringValue($0, kAXTitleAttribute as CFString) == "播放控制"
            }),
            let menus = copyValue(playbackItem, kAXChildrenAttribute as CFString) as? [AXUIElement],
            let menu = menus.first,
            let entries = copyValue(menu, kAXChildrenAttribute as CFString) as? [AXUIElement]
        else { return nil }
        return entries
    }

    // MARK: - Accessibility helpers

    nonisolated private static func stringValue(_ element: AXUIElement, _ attribute: CFString) -> String? {
        copyValue(element, attribute) as? String
    }

    nonisolated private static func copyValue(_ element: AXUIElement, _ attribute: CFString) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute, &value) == .success else {
            return nil
        }
        return value
    }
}
