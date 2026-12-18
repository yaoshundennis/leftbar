import AppKit
import Combine
import SwiftUI

@main
enum LeftBarEntry {
    static func main() {
        if CommandLine.arguments.contains("--claude-statusline") {
            Foundation.exit(ClaudeStatuslineBridge.run())
        }
        if let index = CommandLine.arguments.firstIndex(of: "--claude-statusline-proxy") {
            let pathIndex = CommandLine.arguments.index(after: index)
            let path = pathIndex < CommandLine.arguments.endIndex ? CommandLine.arguments[pathIndex] : nil
            Foundation.exit(ClaudeStatuslineProxy.run(backupPath: path))
        }
        if CommandLine.arguments.contains("--install-claude-statusline") {
            do {
                let result = try ClaudeStatuslineInstaller.install()
                print("CLAUDE BRIDGE INSTALL PASS: \(result)")
                Foundation.exit(0)
            } catch {
                FileHandle.standardError.write(Data("CLAUDE BRIDGE INSTALL FAIL: \(error.localizedDescription)\n".utf8))
                Foundation.exit(1)
            }
        }
        if CommandLine.arguments.contains("--self-test") {
            SelfTests.runAll()
        }
        if CommandLine.arguments.contains("--fetch-codex") {
            Foundation.exit(CodexSmokeTest.run())
        }
        if CommandLine.arguments.contains("--fetch-claude") {
            ClaudeSmokeTest.run()
        }
        if CommandLine.arguments.contains("--verify-claude-renewal") {
            ClaudeSmokeTest.run(renewFirst: true)
        }
        MainActor.assumeIsolated {
            let application = NSApplication.shared
            let delegate = LeftBarAppDelegate()
            application.delegate = delegate
            application.run()
            withExtendedLifetime(delegate) {}
        }
    }
}

@MainActor
final class LeftBarAppDelegate: NSObject, NSApplicationDelegate {
    let model = UsageViewModel()
    private var statusItem: NSStatusItem?
    private let popover = NSPopover()
    private var modelObserver: AnyCancellable?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.setActivationPolicy(.accessory)

        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem = item
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }

        popover.behavior = .transient
        popover.animates = true
        let hostingController = NSHostingController(rootView: UsageMenuContent(model: model))
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController

        modelObserver = model.objectWillChange.sink { [weak self] _ in
            DispatchQueue.main.async {
                self?.updateStatusItem()
            }
        }

        updateStatusItem()
        model.start()
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            model.refreshClaudeBinding()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.cancelClaudeSignIn()
    }

    private func updateStatusItem() {
        guard let button = statusItem?.button else { return }
        button.image = nil
        button.attributedTitle = menuAttributedTitle()
        button.setAccessibilityLabel(model.menuTitle)
        button.toolTip = "LeftBar · 點一下查看 Claude 與 Codex 用量"
    }

    private func menuAttributedTitle() -> NSAttributedString {
        let title = NSMutableAttributedString()
        let baseFont = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        let segments = model.menuSegments

        for index in segments.indices {
            let segment = segments[index]
            let percentColor = model.menuColor(for: segment.percent)
            let valueAttrs: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: percentColor
            ]

            if let icon = segment.provider.logo {
                let attachment = NSTextAttachment()
                attachment.image = icon
                attachment.bounds = NSRect(x: 0, y: -2, width: 14, height: 14)
                title.append(NSAttributedString(attachment: attachment))
            } else {
                title.append(NSAttributedString(string: segment.provider.rawValue, attributes: valueAttrs))
            }
            title.append(NSAttributedString(string: " \(segment.text)", attributes: valueAttrs))

            if index < segments.count - 1 {
                title.append(NSAttributedString(string: "  ·  ", attributes: [
                    .font: baseFont,
                    .foregroundColor: NSColor.labelColor,
                ]))
            }
        }

        return title
    }
}
