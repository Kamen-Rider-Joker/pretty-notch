import AppKit
import Combine

/// The persistent menu bar item and its commands.
@MainActor
final class MenuBarController: NSObject, NSMenuDelegate {
    var onExpand: (() -> Void)?
    var onCollapse: (() -> Void)?
    var onTogglePin: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onShowAbout: (() -> Void)?
    var onQuit: (() -> Void)?

    private let model: AppModel
    private let statusItem: NSStatusItem
    private let menu = NSMenu()
    private var iconCancellable: AnyCancellable?

    private enum ItemTag {
        static let expand = 100
        static let collapse = 101
        static let pin = 102
    }

    init(model: AppModel) {
        self.model = model
        self.statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        #if DEBUG
        precondition(MenuBarIcon.allCases.count == 20, "The icon picker must expose exactly 20 choices")
        for icon in MenuBarIcon.allCases {
            precondition(
                NSImage(systemSymbolName: icon.symbolName, accessibilityDescription: nil) != nil,
                "Missing SF Symbol: \(icon.symbolName)"
            )
        }
        #endif

        configureButton()
        buildMenu()
        observeIcon()
    }

    // MARK: - Setup

    private func configureButton() {
        guard let button = statusItem.button else { return }
        button.imagePosition = .imageOnly
        button.imageScaling = .scaleProportionallyDown
        button.toolTip = "Pretty Notch · 悬停刘海展开"
        button.setAccessibilityLabel("Pretty Notch 菜单")
        updateStatusIcon()
    }

    private func observeIcon() {
        iconCancellable = model.$menuBarIcon
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.updateStatusIcon()
            }
    }

    private func updateStatusIcon() {
        guard let button = statusItem.button else { return }
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = NSImage(
            systemSymbolName: model.menuBarIcon.symbolName,
            accessibilityDescription: model.menuBarIcon.title
        )?.withSymbolConfiguration(configuration)
        image?.isTemplate = true
        button.image = image
    }

    // MARK: - Menu

    private func buildMenu() {
        menu.autoenablesItems = false
        menu.delegate = self

        let expand = NSMenuItem(title: "展开面板", action: #selector(expandAction), keyEquivalent: "")
        expand.target = self
        expand.tag = ItemTag.expand
        menu.addItem(expand)

        let collapse = NSMenuItem(title: "收起面板", action: #selector(collapseAction), keyEquivalent: "")
        collapse.target = self
        collapse.tag = ItemTag.collapse
        menu.addItem(collapse)

        let pin = NSMenuItem(title: "固定展开", action: #selector(pinAction), keyEquivalent: "")
        pin.target = self
        pin.tag = ItemTag.pin
        menu.addItem(pin)

        menu.addItem(.separator())

        let iconItem = NSMenuItem(title: "菜单栏图标", action: nil, keyEquivalent: "")
        iconItem.submenu = makeIconMenu()
        menu.addItem(iconItem)

        let settings = NSMenuItem(title: "设置…", action: #selector(settingsAction), keyEquivalent: ",")
        settings.target = self
        menu.addItem(settings)

        menu.addItem(.separator())

        let about = NSMenuItem(title: "关于 Pretty Notch", action: #selector(aboutAction), keyEquivalent: "")
        about.target = self
        menu.addItem(about)

        let quit = NSMenuItem(title: "退出 Pretty Notch", action: #selector(quitAction), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)

        statusItem.menu = menu
    }

    private func makeIconMenu() -> NSMenu {
        let submenu = NSMenu(title: "菜单栏图标")
        submenu.autoenablesItems = false

        for icon in MenuBarIcon.allCases {
            let item = NSMenuItem(title: icon.title, action: #selector(selectIcon(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = icon.rawValue
            item.image = symbolImage(named: icon.symbolName)
            submenu.addItem(item)
        }
        return submenu
    }

    private func symbolImage(named name: String) -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        return image
    }

    // MARK: - NSMenuDelegate

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.item(withTag: ItemTag.expand)?.isEnabled = !model.isExpanded
        menu.item(withTag: ItemTag.collapse)?.isEnabled = model.isExpanded
        menu.item(withTag: ItemTag.pin)?.state = model.isPinned ? .on : .off

        if let iconMenu = menu.item(withTitle: "菜单栏图标")?.submenu {
            for item in iconMenu.items {
                guard let raw = item.representedObject as? String,
                    let icon = MenuBarIcon(rawValue: raw)
                else { continue }
                item.state = icon == model.menuBarIcon ? .on : .off
            }
        }
    }

    // MARK: - Actions

    @objc private func expandAction() {
        onExpand?()
    }

    @objc private func collapseAction() {
        onCollapse?()
    }

    @objc private func pinAction() {
        onTogglePin?()
    }

    @objc private func settingsAction() {
        onOpenSettings?()
    }

    @objc private func aboutAction() {
        onShowAbout?()
    }

    @objc private func quitAction() {
        onQuit?()
    }

    @objc private func selectIcon(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
            let icon = MenuBarIcon(rawValue: raw)
        else { return }
        model.menuBarIcon = icon
        updateStatusIcon()
    }
}
