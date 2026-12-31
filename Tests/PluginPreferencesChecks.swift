import Foundation
import AppKit
import CoreGraphics

@main
struct PluginPreferencesChecks {
    @MainActor
    static func main() {
        testCodexUsage()
        testMigratesExistingOrderAndHiddenState()
        testDefaultPluginOrder()
        testShowDesktopPluginLifecycle()
        testFolderSettings()
        testFolderGridContents()
        try! testFolderGridNavigation()
        testMountedDisks()
        testTaskbarWindowOrder()
        testClockStyles()
        testAppBadgeContent()
        testEnglishDefaultNames()
        testRepeatedSeparatorsKeepIndependentSettingsAndOrder()
        testDeletingLastPluginDoesNotRestoreDefaults()
        testLauncherDrops()
        testLauncherSorting()
        testApplicationCatalog()
        testDockRestorationAndRecovery()
        testReservedWorkspace()
        testPanelHeightSettings()
        testPanelThemeSettings()
        testPanelFixedGeometry()
        testTaskbarSettingsCompatibility()
        print("Passed: migration, independent instances and order, persistent empty panel, launcher validation, persistence and sorting, taskbar settings compatibility, panel height presets and bounds, application discovery and search, Dock rollback and recovery, reserved window geometry, fixed panel geometry, mounted disk classification and settings")
    }
    static func testCodexUsage() {
        let data = Data(#"{"plan_type":"plus","credits":{"has_credits":true,"unlimited":false,"balance":"123.4227445000","total":"456.78"},"rate_limit":{"primary_window":{"used_percent":46,"limit_window_seconds":18000,"reset_at":1792733255},"secondary_window":{"used_percent":23,"limit_window_seconds":604800,"reset_after_seconds":60}}}"#.utf8)
        let usage = try! CodexUsageResponse.decode(data)
        precondition(usage.planType == "plus")
        precondition(usage.proWeeklyWindow == nil)
        func ring(_ plan: String, _ windows: String) -> Double? {
            let json = #"{"plan_type":"\#(plan)","rate_limit":{\#(windows)}}"#
            return try! CodexUsageResponse.decode(Data(json.utf8)).proWeeklyWindow?.remaining
        }
        let weekly = #""primary_window":{"used_percent":27,"limit_window_seconds":604800}"#
        precondition(ring("prolite", weekly) == 73)
        precondition(ring("plus", weekly) == nil)
        precondition(ring("pro", #""secondary_window":{"used_percent":100,"limit_window_seconds":604800}"#) == 0)
        precondition(ring("Pro", #""primary_window":{"used_percent":0}"#) == 100)
        let short = #""primary_window":{"used_percent":10,"limit_window_seconds":18000}"#
        precondition(ring("pro", short) == nil)
        precondition(ring("pro", short + #","secondary_window":{"used_percent":60,"limit_window_seconds":604800}"#) == 40)
        precondition(usage.credits?.hasCredits == true)
        precondition(usage.credits?.unlimited == false)
        precondition(usage.credits?.balance == "123.4227445000")
        precondition(usage.credits?.displayBalance == "123.4")
        precondition(usage.credits?.displayTotal == "456.8")
        let resets = try! CodexUsageResponse.decode(Data(#"{"rate_limit":{"primary_window":{"used_percent":10}},"rate_limit_reset_credits":{"available_count":2,"applicable_available_count":1}}"#.utf8))
        precondition(resets.rateLimitResetCredits?.availableCount == 2)
        precondition(usage.rateLimitResetCredits == nil)
        let primary = usage.rateLimit!.primaryWindow!
        precondition(primary.remaining == 54 && primary.title == "5h")
        precondition(primary.resetDate(receivedAt: .distantPast) == Date(timeIntervalSince1970: 1792733255))
        let secondary = usage.rateLimit!.secondaryWindow!
        precondition(secondary.remaining == 77 && secondary.title == "7d")
        precondition(secondary.resetDate(receivedAt: Date(timeIntervalSince1970: 100)) == Date(timeIntervalSince1970: 160))
        precondition((try? CodexUsageResponse.decode(Data("{}".utf8))) == nil)
        let over = try! CodexUsageResponse.decode(Data(#"{"rate_limit":{"primary_window":{"used_percent":120}}}"#.utf8))
        precondition(over.rateLimit!.primaryWindow!.remaining == 0)
    }

    @MainActor
    static func testMountedDisks() {
        precondition(!MountedDiskReader.isExternal(internalDevice: true, removable: false, ejectable: false, deviceProtocol: "PCI-Express"))
        precondition(!MountedDiskReader.isExternal(internalDevice: nil, removable: false, ejectable: false, deviceProtocol: ""))
        precondition(MountedDiskReader.isExternal(internalDevice: false, removable: false, ejectable: false, deviceProtocol: "USB"))
        precondition(MountedDiskReader.isExternal(internalDevice: true, removable: false, ejectable: false, deviceProtocol: "Disk Image"))
        precondition(MountedDiskReader.isExternal(internalDevice: true, removable: true, ejectable: true, deviceProtocol: "ATAPI"))
        precondition(MountedDiskIcons.external.isValid && !MountedDiskIcons.external.isTemplate)
        precondition(MountedDiskIcons.idle.isValid && !MountedDiskIcons.idle.isTemplate)
        withIsolatedPreferences {
            let first = PluginPreferences.add(kind: "disks")
            let second = PluginPreferences.add(kind: "disks")
            precondition(PluginPreferences.configuration(first)?.disksHideWhenEmpty == nil)
            PluginPreferences.update(first) { $0.disksHideWhenEmpty = true }
            precondition(PluginPreferences.configuration(first)?.disksHideWhenEmpty == true)
            precondition(PluginPreferences.configuration(second)?.disksHideWhenEmpty == nil)
            var completed = false
            DiskUnmountService.unmount(MountedDisk(url: URL(fileURLWithPath: "/Volumes/Plank-Missing-Test"), name: "Missing", device: "invalid")) { error in
                precondition(error != nil)
                completed = true
            }
            precondition(completed, "A stale disk must fail before an unmount request is sent")
        }
    }

    @MainActor
    static func testPanelFixedGeometry() {
        _ = NSApplication.shared
        let window = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 200, height: 48),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let content = PanelContentView(frame: NSRect(x: 0, y: 0, width: 200, height: 48))
        let probe = WheelProbe()
        probe.translatesAutoresizingMaskIntoConstraints = false
        let container = PluginContainer(id: "test", views: [probe])
        content.stack.addArrangedSubview(container)
        NSLayoutConstraint.activate([
            content.stack.widthAnchor.constraint(equalToConstant: 400),
            container.heightAnchor.constraint(equalTo: content.stack.heightAnchor),
            probe.widthAnchor.constraint(equalToConstant: 400),
            probe.heightAnchor.constraint(equalToConstant: 48)
        ])
        window.contentView = content
        window.orderFrontRegardless()
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        func descendants(_ view: NSView) -> [NSView] {
            [view] + view.subviews.flatMap { descendants($0) }
        }
        let views = descendants(content)
        precondition(content.stack.superview === content)
        precondition(content.stack.frame.height == 48 && content.stack.frame.width == 400)
        precondition(views.allSatisfy { !($0 is NSScrollView) && !($0 is NSClipView) },
                     "The panel must not have a scrollable viewport")
        let geometry = views.map { ($0.frame, $0.bounds) }
        for (y, x) in [(20, 0), (-20, 0), (0, 20), (0, -20)] {
            window.sendEvent(WheelEvent(target: window, x: x, y: y))
            window.layoutIfNeeded()
        }
        precondition(probe.events == 4, "Wheel events must reach the child without being filtered")
        for (view, (frame, bounds)) in zip(views, geometry) {
            precondition(view.frame == frame && view.bounds == bounds,
                         "Overflowing panel content must stay fixed when wheel events are delivered")
        }
    }

    @MainActor
    private static func withIsolatedPreferences(_ body: () -> Void) {
        let suite = "dev.plank.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let original = PluginPreferences.defaults
        PluginPreferences.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            PluginPreferences.defaults = original
        }
        body()
    }

    @MainActor
    static func testMigratesExistingOrderAndHiddenState() {
        withIsolatedPreferences {
            PluginPreferences.defaults.set(["clock", "separator", "clock", "unknown"], forKey: "pluginOrder")
            PluginPreferences.defaults.set(false, forKey: "plugin.clock.enabled")
            precondition(PluginPreferences.order == ["clock", "separator", "taskbar", "trash"])
            precondition(!PluginPreferences.isEnabled("clock"))
        }
    }

    @MainActor
    static func testDefaultPluginOrder() {
        withIsolatedPreferences {
            let defaults = PluginPreferences.configurations
            precondition(defaults.map(\.kind) == ["imenu", "separator", "showdesktop", "separator", "launcher", "separator",
                                                  "taskbar", "separator", "separator", "clock", "trash"])
            precondition(Set(defaults.map(\.id)).count == defaults.count)
            precondition(defaults.allSatisfy(\.enabled))
            precondition(defaults[7].separatorStyle == "space" && defaults[7].expand)
            precondition(defaults.enumerated().filter { $0.element.kind == "separator" && $0.offset != 7 }
                .allSatisfy { $0.element.separatorStyle == "line" && !$0.element.expand })
            precondition(defaults[9].clockDisplayStyle == .binary)
            let reversed = defaults.reversed().map(\.id)
            PluginPreferences.setOrder(reversed)
            precondition(PluginPreferences.order == reversed)
            // Saving a custom arrangement must not reapply the defaults.
            PluginPreferences.configurations = [PluginConfiguration(id: "custom", kind: "clock", name: "My Clock")]
            precondition(PluginPreferences.order == ["custom"])
            precondition(PluginPreferences.configuration("custom")?.clockDisplayStyle == .digital)
        }
    }

    @MainActor
    static func testShowDesktopPluginLifecycle() {
        withIsolatedPreferences {
            let original = PluginPreferences.order
            let first = PluginPreferences.add(kind: "showdesktop")
            let second = PluginPreferences.add(kind: "showdesktop")
            precondition(PluginPreferences.configuration(first)?.name == "Show Desktop")
            precondition(PluginPreferences.order == original + [first, second])
            PluginPreferences.setEnabled(false, for: first)
            precondition(!PluginPreferences.isEnabled(first))
            precondition(PluginPreferences.isEnabled(second))
            PluginPreferences.setOrder([second] + original + [first])
            precondition(PluginPreferences.order.first == second)
            PluginPreferences.remove(first)
            PluginPreferences.remove(second)
            precondition(PluginPreferences.order == original)
        }
    }

    @MainActor
    static func testFolderSettings() {
        withIsolatedPreferences {
            let first = PluginPreferences.add(kind: "folder")
            let second = PluginPreferences.add(kind: "folder")
            precondition(PluginPreferences.configuration(first)?.folderPath == nil)
            PluginPreferences.update(first) { $0.folderPath = "/Users/example/Documents" }
            let old = try! JSONDecoder().decode(PluginConfiguration.self, from: Data(#"{"id":"old","kind":"folder","name":"Folder","enabled":true,"separatorStyle":"line","spaceWidth":24,"expand":false,"showSeconds":false,"folderMaximumItems":32}"#.utf8))
            precondition(old.kind == "folder")
            PluginPreferences.update(second) { $0.folderPath = "/Users/example/Downloads" }
            precondition(PluginPreferences.configuration(first)?.folderPath == "/Users/example/Documents")
            precondition(PluginPreferences.configuration(second)?.folderPath == "/Users/example/Downloads")
            PluginPreferences.remove(first)
            precondition(PluginPreferences.configuration(second)?.folderPath == "/Users/example/Downloads")
        }
    }

    static func testFolderGridContents() {
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try! manager.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: root) }
        let empty = try! FolderGridContents(folder: root)
        precondition(empty.items.isEmpty)
        for index in 1...32 {
            try! Data().write(to: root.appendingPathComponent("file\(index).txt"))
        }
        try! Data().write(to: root.appendingPathComponent(".hidden"))
        let exact = try! FolderGridContents(folder: root)
        precondition(exact.items.count == 32)
        precondition(exact.items[1].lastPathComponent == "file2.txt")
        let child = root.appendingPathComponent("child", isDirectory: true)
        try! manager.createDirectory(at: child, withIntermediateDirectories: false)
        let overflow = try! FolderGridContents(folder: root)
        precondition(overflow.items.count == 33)
        precondition(overflow.items.first?.resolvingSymlinksInPath().path == child.resolvingSymlinksInPath().path)
        precondition(try! FolderGridContents(folder: child).items.isEmpty)
        precondition(try! FolderGridContents(folder: root).items.count == 33)
        for screen in [NSSize(width: 1440, height: 900), NSSize(width: 2560, height: 1440),
                       NSSize(width: 900, height: 1440), NSSize(width: 800, height: 600)] {
            for count in [1, 3, 32, 100, 1000] {
                let layout = FolderGridLayout(itemCount: count, screenSize: screen)
                precondition(layout.size.height <= layout.contentHeight + 60)
                precondition((layout.size.width + 32) * (layout.size.height + 32) <= screen.width * screen.height / 4 + 1)
                precondition(CGFloat(layout.columns) * 104 + 40 == layout.size.width)
                if count >= 100 { precondition(layout.contentHeight > layout.size.height - 60) }
            }
        }
        let smallScreen = NSSize(width: 1440, height: 900)
        let single = FolderGridLayout(itemCount: 1, screenSize: smallScreen)
        precondition(single.size == NSSize(width: 144, height: 164))
        let emptyFolder = FolderGridLayout(itemCount: 1, messageHeight: 60, screenSize: smallScreen)
        precondition(emptyFolder.size == NSSize(width: 144, height: 224))
        let pair = FolderGridLayout(itemCount: 2, screenSize: smallScreen)
        precondition(pair.size == NSSize(width: 248, height: 164))
        let few = FolderGridLayout(itemCount: 3, screenSize: smallScreen)
        precondition(few.size == NSSize(width: 248, height: 268))
        let many = FolderGridLayout(itemCount: 100, screenSize: smallScreen)
        precondition(many.size.width == CGFloat(many.columns) * 104 + 40)
        precondition(many.size.height <= many.size.width + 20)
        try! manager.removeItem(at: child)
        precondition((try? FolderGridContents(folder: child)) == nil)
    }

    @MainActor
    static func testFolderGridNavigation() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let small = root.appendingPathComponent("Small", isDirectory: true)
        let large = small.appendingPathComponent("Large", isDirectory: true)
        try FileManager.default.createDirectory(at: large, withIntermediateDirectories: true)
        for folder in [root, large] {
            for index in 1...100 { try Data().write(to: folder.appendingPathComponent("file\(index).txt")) }
        }
        let screen = NSScreen.main!
        let host = NSWindow(contentRect: NSRect(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 60, width: 80, height: 44), styleMask: [.borderless], backing: .buffered, defer: false)
        host.orderFront(nil)
        defer { host.orderOut(nil) }
        let popover = NSPopover()
        defer { popover.close() }
        popover.animates = false
        popover.behavior = .applicationDefined
        let controller = FolderGridController(folder: root, screenSize: screen.visibleFrame.size, openFinder: { _ in }, close: {})
        popover.contentViewController = controller
        controller.onResize = { [weak popover] in popover?.contentSize = $0 }
        popover.contentSize = controller.preferredContentSize
        popover.show(relativeTo: host.contentView!.bounds, of: host.contentView!, preferredEdge: .maxY)
        func settle() { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15)) }
        func tiles() -> [NSButton] {
            controller.view.subviews.compactMap { $0 as? NSScrollView }.first!.documentView!.subviews.compactMap { $0 as? NSButton }
        }
        func verify(_ count: Int, _ label: String) {
            settle()
            let expected = FolderGridLayout(itemCount: count, screenSize: screen.visibleFrame.size).size
            precondition(popover.contentSize == expected, "\(label): popover must resize with the current folder")
            precondition(controller.view.bounds.size == expected, "\(label): content and popover sizes must match")
            let scroll = controller.view.subviews.compactMap { $0 as? NSScrollView }.first!
            precondition(scroll.frame == NSRect(x: 12, y: 48, width: expected.width - 24, height: expected.height - 60))
            precondition(scroll.contentView.bounds.origin == .zero)
            precondition(tiles().count == count)
        }
        func back() {
            controller.view.subviews.compactMap { $0 as? NSButton }.first!.performClick(nil)
        }
        verify(102, "Parent")
        tiles().first { $0.accessibilityLabel() == "Small" }!.performClick(nil)
        verify(2, "Small child")
        tiles().first { $0.accessibilityLabel() == "Large" }!.performClick(nil)
        verify(101, "Large grandchild")
        back()
        verify(2, "Back to small")
        back()
        verify(102, "Back to parent")
    }

    @MainActor
    static func testTaskbarWindowOrder() {
        var state = TaskbarOrderState()
        let initial = TaskbarOrderState.Window(id: 90, pid: 1)
        let earlier = TaskbarOrderState.Window(id: 50, pid: 2)
        let later = TaskbarOrderState.Window(id: 10, pid: 3)
        let second = TaskbarOrderState.Window(id: 100, pid: 2)
        state.observe([initial])
        state.observe([initial, earlier])
        state.observe([initial, earlier, later, second])
        precondition(state.rank(for: 1)! < state.rank(for: 2)!)
        precondition(state.rank(for: 2)! < state.rank(for: 3)!)
        let rank = state.rank(for: 2)
        state.observe([later, earlier, second, initial])
        precondition(state.rank(for: 2) == rank) // Window list/z-order is irrelevant.
        state.observe([initial, later, second])
        precondition(state.rank(for: 2) == state.rank(for: 3)) // Earliest open window closed.
        state.observe([initial, later])
        precondition(state.rank(for: 2) == nil)
        state.observe([initial, later, earlier])
        precondition(state.rank(for: 2)! > state.rank(for: 3)!) // Reopen takes a new position.
        var existing = TaskbarOrderState()
        existing.observe([initial, earlier, later])
        precondition(existing.rank(for: 1) == existing.rank(for: 3)) // Unknown history falls back to names.
    }

    @MainActor
    static func testClockStyles() {
        let midnight = ClockTime(hour: 0, minute: 0, second: 0)
        precondition(midnight.binaryDigits(use24HourTime: true, showSeconds: true) == [0, 0, 0, 0, 0, 0])
        precondition(midnight.binaryDigits(use24HourTime: false, showSeconds: false) == [1, 2, 0, 0])
        let evening = ClockTime(hour: 23, minute: 59, second: 48)
        precondition(evening.binaryDigits(use24HourTime: true, showSeconds: true) == [2, 3, 5, 9, 4, 8])
        precondition(evening.binaryDigits(use24HourTime: false, showSeconds: false) == [1, 1, 5, 9])
        for digit in 0...9 {
            let decoded = (0..<4).reduce(0) { result, row in
                result + (ClockTime.bitIsSet(digit, row: row) ? 1 << (3 - row) : 0)
            }
            precondition(decoded == digit)
        }
        withIsolatedPreferences {
            let old = #"[{"id":"clock","kind":"clock","name":"Clock","enabled":true,"separatorStyle":"line","spaceWidth":24,"expand":false,"showSeconds":true}]"#
            PluginPreferences.defaults.set(Data(old.utf8), forKey: "pluginConfigurations")
            precondition(PluginPreferences.configuration("clock")?.clockDisplayStyle == .digital)
            precondition(PluginPreferences.configuration("clock")?.clockOpensCalendar != true)
            let second = PluginPreferences.add(kind: "clock")
            PluginPreferences.update(second) {
                $0.clockStyle = "binary"
                $0.use24HourTime = true
                $0.clockOpensCalendar = true
            }
            precondition(PluginPreferences.configuration(second)?.clockOpensCalendar == true)
            precondition(PluginPreferences.configuration("clock")?.clockOpensCalendar != true)
            precondition(PluginPreferences.configuration("clock")?.clockDisplayStyle == .digital)
            precondition(PluginPreferences.configuration(second)?.clockDisplayStyle == .binary)
            PluginPreferences.update(second) { $0.clockStyle = "unknown" }
            precondition(PluginPreferences.configuration(second)?.clockDisplayStyle == .digital)
        }
    }

    @MainActor
    static func testAppBadgeContent() {
        precondition(AppBadgeContent("  \n") == nil)
        precondition(AppBadgeContent("17")?.displayText == "17")
        precondition(AppBadgeContent("99")?.displayText == "99")
        precondition(AppBadgeContent("100")?.displayText == "99+")
        precondition(AppBadgeContent("1,234")?.displayText == "99+")
        precondition(AppBadgeContent("00005")?.displayText == "5")
        precondition(AppBadgeContent("000")?.displayText == "0")
        precondition(AppBadgeContent(String(repeating: "9", count: 100))?.displayText == "99+")
        precondition(AppBadgeContent("•")?.displayText == "")
        precondition(AppBadgeContent("!")?.displayText == "!")
        precondition(AppBadgeContent("New messages")?.displayText == "")
        precondition(AppBadgeContent(" 17 ")?.label == "17")
    }

    @MainActor
    static func testEnglishDefaultNames() {
        withIsolatedPreferences {
            let old = PluginConfiguration(id: "old", kind: "taskbar", name: "任务栏")
            var custom = old
            custom.id = "custom"
            custom.name = "我的应用"
            PluginPreferences.configurations = [old, custom]
            precondition(PluginPreferences.configuration("old")?.name == "Taskbar")
            precondition(PluginPreferences.configuration("custom")?.name == "我的应用")
            let persisted = try! JSONDecoder().decode([PluginConfiguration].self,
                from: PluginPreferences.defaults.data(forKey: "pluginConfigurations")!)
            precondition(persisted[0].name == "Taskbar")
            precondition(persisted[1] == custom)
        }
    }

    @MainActor
    static func testRepeatedSeparatorsKeepIndependentSettingsAndOrder() {
        withIsolatedPreferences {
            PluginPreferences.configurations = []
            let first = PluginPreferences.add(kind: "separator")
            let second = PluginPreferences.add(kind: "separator")
            PluginPreferences.update(second) {
                $0.separatorStyle = "space"
                $0.expand = true
                $0.spaceWidth = 64
            }
            PluginPreferences.setOrder([second, second, "unknown", first])
            precondition(PluginPreferences.order == [second, first])
            precondition(PluginPreferences.configuration(first)?.separatorStyle == "line")
            precondition(PluginPreferences.configuration(second)?.separatorStyle == "space")
            precondition(PluginPreferences.configuration(second)?.expand == true)
            precondition(PluginPreferences.configuration(second)?.spaceWidth == 64)
        }
    }

    @MainActor
    static func testDeletingLastPluginDoesNotRestoreDefaults() {
        withIsolatedPreferences {
            PluginPreferences.configurations = []
            let id = PluginPreferences.add(kind: "clock")
            PluginPreferences.remove(id)
            precondition(PluginPreferences.configurations.isEmpty)
            precondition(PluginPreferences.defaults.data(forKey: "pluginConfigurations") != nil)
        }
    }
    @MainActor
    static func testLauncherDrops() {
        withIsolatedPreferences {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: root) }
            let app = root.appendingPathComponent("Test App.app")
            let contents = app.appendingPathComponent("Contents")
            let executable = contents.appendingPathComponent("MacOS/TestApp")
            try! FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            let info: [String: String] = ["CFBundlePackageType": "APPL", "CFBundleExecutable": "TestApp",
                                       "CFBundleIdentifier": "dev.plank.test-app"]
            let data = try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try! data.write(to: contents.appendingPathComponent("Info.plist"))
            try! Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
            try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            PluginPreferences.configurations = []
            let first = PluginPreferences.add(kind: "launcher")
            let second = PluginPreferences.add(kind: "launcher")
            precondition(LauncherStore.add([app, app], to: first))
            precondition(LauncherStore.paths(for: first) == [app.standardizedFileURL.resolvingSymlinksInPath().path])
            precondition(LauncherStore.paths(for: second).isEmpty)
            precondition(!LauncherStore.add([app, executable], to: second))
            precondition(LauncherStore.paths(for: second).isEmpty)
            precondition(!LauncherStore.add([URL(string: "https://example.com/App.app")!], to: first))
            PluginPreferences.setOrder([second, first])
            precondition(LauncherStore.paths(for: first).count == 1)
            LauncherStore.remove(LauncherStore.paths(for: first)[0], from: first)
            precondition(LauncherStore.paths(for: first).isEmpty)
            precondition(LauncherStore.add([app], to: first))
            PluginPreferences.remove(first)
            precondition(LauncherStore.paths(for: first).isEmpty)
        }
    }

    @MainActor
    static func testLauncherSorting() {
        withIsolatedPreferences {
            PluginPreferences.configurations = []
            let first = PluginPreferences.add(kind: "launcher")
            let other = PluginPreferences.add(kind: "launcher")
            let paths = ["/A.app", "/B.app", "/C.app", "/D.app"]
            PluginPreferences.defaults.set(paths, forKey: "plugin.\(first).launcherPaths")
            PluginPreferences.defaults.set(["/Other.app"], forKey: "plugin.\(other).launcherPaths")
            precondition(LauncherStore.move("/B.app", to: 4, in: first))
            precondition(LauncherStore.paths(for: first) == ["/A.app", "/C.app", "/D.app", "/B.app"])
            precondition(LauncherStore.move("/B.app", to: 0, in: first))
            precondition(LauncherStore.paths(for: first) == ["/B.app", "/A.app", "/C.app", "/D.app"])
            precondition(!LauncherStore.move("/B.app", to: 1, in: first))
            precondition(!LauncherStore.move("/Missing.app", to: 0, in: first))
            precondition(LauncherStore.paths(for: other) == ["/Other.app"])
            precondition(LauncherStore.move("/D.app", to: -20, in: first))
            precondition(LauncherStore.paths(for: first) == ["/D.app", "/B.app", "/A.app", "/C.app"])
            precondition(LauncherStore.move("/D.app", to: 200, in: first))
            precondition(LauncherStore.paths(for: first) == ["/B.app", "/A.app", "/C.app", "/D.app"])
        }
    }

    @MainActor
    static func testTaskbarSettingsCompatibility() {
        withIsolatedPreferences {
            let oldJSON = #"[{"id":"taskbar","kind":"taskbar","name":"任务栏","enabled":true,"separatorStyle":"line","spaceWidth":24,"expand":false,"showSeconds":false}]"#
            PluginPreferences.defaults.set(Data(oldJSON.utf8), forKey: "pluginConfigurations")
            precondition(PluginPreferences.order == ["taskbar"])
            precondition(PluginPreferences.configuration("taskbar")?.taskbarShowsTitles == false)
            precondition(PluginPreferences.configuration("taskbar")?.taskbarButtonMaximumWidth == 180)
            precondition(PluginPreferences.configuration("taskbar")?.taskbarHideLauncherApps != true)
            let other = PluginPreferences.add(kind: "taskbar")
            PluginPreferences.update("taskbar") {
                $0.taskbarStyle = "iconAndTitle"
                $0.taskbarMaximumWidth = 120
                $0.taskbarHideLauncherApps = true
            }
            precondition(PluginPreferences.configuration("taskbar")?.taskbarShowsTitles == true)
            precondition(PluginPreferences.configuration("taskbar")?.taskbarButtonMaximumWidth == 120)
            precondition(PluginPreferences.configuration(other)?.taskbarShowsTitles == false)
            precondition(PluginPreferences.configuration("taskbar")?.taskbarHideLauncherApps == true)
            precondition(PluginPreferences.configuration(other)?.taskbarHideLauncherApps != true)
            let launcher = PluginPreferences.add(kind: "launcher")
            let otherLauncher = PluginPreferences.add(kind: "launcher")
            precondition(PluginPreferences.configuration(launcher)?.launcherShowRunningIndicator != true)
            PluginPreferences.update(launcher) { $0.launcherShowRunningIndicator = true }
            precondition(PluginPreferences.configuration(launcher)?.launcherShowRunningIndicator == true)
            precondition(PluginPreferences.configuration(otherLauncher)?.launcherShowRunningIndicator != true)
            let imenu = PluginPreferences.add(kind: "imenu")
            let otherMenu = PluginPreferences.add(kind: "imenu")
            precondition(PluginPreferences.configuration(imenu)?.imenuShowsIcons == false)
            PluginPreferences.update(imenu) { $0.imenuViewMode = "icons" }
            precondition(PluginPreferences.configuration(imenu)?.imenuShowsIcons == true)
            precondition(PluginPreferences.configuration(otherMenu)?.imenuShowsIcons == false)
            PluginPreferences.update(imenu) { $0.imenuViewMode = "unknown" }
            precondition(PluginPreferences.configuration(imenu)?.imenuShowsIcons == false)
            PluginPreferences.update("taskbar") { $0.taskbarMaximumWidth = -1 }
            precondition(PluginPreferences.configuration("taskbar")?.taskbarButtonMaximumWidth == 80)
            PluginPreferences.update("taskbar") { $0.taskbarMaximumWidth = 900 }
            precondition(PluginPreferences.configuration("taskbar")?.taskbarButtonMaximumWidth == 400)
        }
    }

    @MainActor
    static func testPanelThemeSettings() {
        withIsolatedPreferences {
            precondition(PanelPreferences.theme == .system)
            for theme in PanelTheme.allCases {
                PanelPreferences.theme = theme
                precondition(PanelPreferences.theme == theme)
                precondition(PluginPreferences.defaults.string(forKey: "panelTheme") == theme.rawValue)
            }
            PluginPreferences.defaults.set("unknown", forKey: "panelTheme")
            precondition(PanelPreferences.theme == .system)
        }
    }

    @MainActor
    static func testPanelHeightSettings() {
        withIsolatedPreferences {
            precondition(PanelPreferences.height == 64)
            for (preset, height) in [(PanelHeightPreset.tiny, 32.0), (.small, 48.0), (.medium, 64.0), (.large, 80.0)] {
                PanelPreferences.setHeight(preset: preset, customHeight: 55)
                precondition(PanelPreferences.height == height)
                precondition(PanelPreferences.customHeight == 55)
            }
            PanelPreferences.setHeight(preset: .custom, customHeight: 55)
            precondition(PanelPreferences.height == 55)
            PanelPreferences.setHeight(preset: .small, customHeight: PanelPreferences.customHeight)
            PanelPreferences.setHeight(preset: .custom, customHeight: PanelPreferences.customHeight)
            precondition(PanelPreferences.height == 55)
            PanelPreferences.setHeight(preset: .custom, customHeight: -10)
            precondition(PanelPreferences.height == 32)
            precondition(PanelMetrics.buttonSize(for: PanelPreferences.height) == PanelPreferences.height)
            PanelPreferences.setHeight(preset: .custom, customHeight: 1000)
            precondition(PanelPreferences.height == 128)
            PanelPreferences.setHeight(preset: .custom, customHeight: .nan)
            precondition(PanelPreferences.height == 64)
        }
    }

    static func testApplicationCatalog() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        func makeApp(_ path: String, name: String, background: Bool = false, packageType: String = "APPL") -> URL {
            let app = root.appendingPathComponent(path)
            let contents = app.appendingPathComponent("Contents")
            let executable = contents.appendingPathComponent("MacOS/App")
            try! FileManager.default.createDirectory(at: executable.deletingLastPathComponent(), withIntermediateDirectories: true)
            let info: [String: Any] = ["CFBundlePackageType": packageType, "CFBundleExecutable": "App",
                                     "CFBundleDisplayName": name, "LSUIElement": background]
            let data = try! PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
            try! data.write(to: contents.appendingPathComponent("Info.plist"))
            try! Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
            try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)
            return app
        }
        let primary = makeApp("Applications/Cafe.app", name: "Café Editor")
        let utility = makeApp("Applications/Utilities/Tools.app", name: "Tools")
        let finder = makeApp("Applications/Finder.app", name: "访达", packageType: "FNDR")
        _ = makeApp("Applications/Agent.app", name: "Background Agent", background: true)
        _ = makeApp("Applications/Cafe.app/Contents/Helpers/Worker.app", name: "Worker")
        _ = makeApp("Applications/.Hidden.app", name: "Hidden")
        let found = ApplicationCatalog.scan(roots: [root.appendingPathComponent("Applications"), primary,
                                                   root.appendingPathComponent("Missing")])
        precondition(found.count == 3)
        precondition(Set(found.map { $0.url.lastPathComponent }) == Set([primary.lastPathComponent, utility.lastPathComponent, finder.lastPathComponent]))
        precondition(CatalogApplication.matching("CAFE editor", in: found).count == 1)
        precondition(CatalogApplication.matching("tools", in: found).count == 1)
        precondition(CatalogApplication.matching("Finder", in: found).count == 1)
        precondition(CatalogApplication.matching("not installed", in: found).isEmpty)
        let ranked = ["Visual Studio Code", "Code Runner", "Code"].map {
            CatalogApplication(url: URL(fileURLWithPath: "/Applications/\($0).app"), name: $0)
        }
        precondition(CatalogApplication.matching("code", in: ranked).map(\.name) == ["Code", "Code Runner", "Visual Studio Code"])
        precondition(CatalogApplication.matching("vsc", in: ranked).map(\.name) == ["Visual Studio Code"])
        precondition(CatalogApplication.matching("  ", in: ranked) == ranked)
        precondition(CatalogApplication.matching("", in: ranked) == ranked)
        precondition(CatalogApplication.matching("cafe", in: found).first?.name == "Café Editor")
        precondition(CatalogApplication.matching("code runner", in: ranked).map(\.name) == ["Code Runner"])
        precondition(CatalogApplication.matching("zzzz", in: ranked).isEmpty)
    }

    @MainActor
    static func testDockRestorationAndRecovery() {
        withIsolatedPreferences {
            let backend = TestDockBackend()
            let original = DockSettingsSnapshot(autoHide: false, autoHideDelay: nil)
            backend.current = original
            let first = DockReplacementSession(backend: backend, defaults: PluginPreferences.defaults)
            try! first.activate()
            precondition(first.isActive && backend.current.autoHide == true)
            // Simulate a new process after an interrupted session. It must not
            // overwrite the original values with the already-hidden settings.
            let recovered = DockReplacementSession(backend: backend, defaults: PluginPreferences.defaults)
            try! recovered.activate()
            try! recovered.restore()
            precondition(backend.current == original)
            precondition(PluginPreferences.defaults.data(forKey: "originalSystemDockSettings") == nil)
            backend.failNextReload = true
            let failing = DockReplacementSession(backend: backend, defaults: PluginPreferences.defaults)
            do { try failing.activate(); preconditionFailure("Expected reload failure") } catch {}
            precondition(backend.current == original && !failing.isActive)
            precondition(PluginPreferences.defaults.data(forKey: "originalSystemDockSettings") == nil)
            // A failed restore keeps the recovery snapshot for another attempt.
            try! failing.activate()
            backend.failRestore = true
            do { try failing.restore(); preconditionFailure("Expected restoration failure") } catch {}
            precondition(PluginPreferences.defaults.data(forKey: "originalSystemDockSettings") != nil)
            backend.failRestore = false
            try! failing.restore()
            precondition(backend.current == original)
        }
    }

    static func testReservedWorkspace() {
        let screen = CGRect(x: 0, y: 0, width: 1600, height: 1000)
        let visible = CGRect(x: 0, y: 4, width: 1600, height: 968)
        let maximized = visible
        let adjusted = ReservedWorkspace.adjustedFrame(maximized, screen: screen, visible: visible, panelHeight: 64)!
        precondition(adjusted == CGRect(x: 0, y: 64, width: 1600, height: 908))
        let tile = CGRect(x: 800, y: 4, width: 800, height: 968)
        precondition(ReservedWorkspace.adjustedFrame(tile, screen: screen, visible: visible, panelHeight: 80)?.minY == 80)
        precondition(ReservedWorkspace.adjustedFrame(CGRect(x: 100, y: 100, width: 800, height: 600), screen: screen, visible: visible, panelHeight: 64) == nil)
        precondition(ReservedWorkspace.adjustedFrame(CGRect(x: 1600, y: 0, width: 1600, height: 1000), screen: screen, visible: visible, panelHeight: 64) == nil)
        precondition(ReservedWorkspace.adjustedFrame(screen, screen: screen, visible: visible, panelHeight: 64) == nil)
        // Regression: hiding a 75 pt Dock must let the old maximized window
        // expand down to a smaller Plank, not keep the old Dock's blank strip.
        let oldVisible = CGRect(x: 0, y: 75, width: 1600, height: 897)
        precondition(ReservedWorkspace.adjustedFrame(oldVisible, screen: screen, visible: visible,
            panelHeight: 48, previousVisible: oldVisible) == CGRect(x: 0, y: 48, width: 1600, height: 924))
        // A larger Plank still shrinks the same original window.
        precondition(ReservedWorkspace.adjustedFrame(oldVisible, screen: screen, visible: visible,
            panelHeight: 96, previousVisible: oldVisible)?.minY == 96)
        let oldTile = CGRect(x: 800, y: 75, width: 800, height: 897)
        let expandedTile = ReservedWorkspace.adjustedFrame(oldTile, screen: screen, visible: visible,
            panelHeight: 48, previousVisible: oldVisible)!
        precondition(expandedTile == CGRect(x: 800, y: 48, width: 800, height: 924))
        precondition(expandedTile.maxY == oldTile.maxY)
        precondition(ReservedWorkspace.adjustedFrame(oldVisible, screen: screen, visible: visible,
            panelHeight: 32, previousVisible: oldVisible)?.minY == 32)
        precondition(ReservedWorkspace.adjustedFrame(expandedTile, screen: screen, visible: visible,
            panelHeight: 48, previousVisible: oldVisible) == nil)
        let ordinary = CGRect(x: 100, y: 60, width: 800, height: 912)
        precondition(ReservedWorkspace.adjustedFrame(ordinary, screen: screen, visible: visible,
            panelHeight: 48, previousVisible: oldVisible) == nil)
        // Recovery data may only be reused on the original display/geometry.
        let snapshot = DockWorkspaceSnapshot(displayID: 1, screen: screen, visible: oldVisible)
        let saved = try! JSONEncoder().encode(snapshot)
        let recovered = try! JSONDecoder().decode(DockWorkspaceSnapshot.self, from: saved)
        precondition(recovered.previousVisibleFrame(displayID: 1, screen: screen) == oldVisible)
        precondition(recovered.previousVisibleFrame(displayID: 2, screen: screen) == nil)
        precondition(recovered.previousVisibleFrame(displayID: 1, screen: CGRect(x: 0, y: 0, width: 1200, height: 800)) == nil)
        let offsetScreen = CGRect(x: -1600, y: -400, width: 1600, height: 1000)
        let offsetVisible = CGRect(x: -1600, y: -396, width: 1600, height: 968)
        precondition(ReservedWorkspace.adjustedFrame(offsetVisible, screen: offsetScreen, visible: offsetVisible, panelHeight: 64)?.minY == -336)
        let ax = ReservedWorkspace.flip(adjusted, primaryTop: 1000)
        precondition(ReservedWorkspace.flip(ax, primaryTop: 1000) == adjusted)
    }

}

@MainActor
private final class TestDockBackend: DockSettingsBackend {
    var current = DockSettingsSnapshot(autoHide: nil, autoHideDelay: nil)
    var failNextReload = false
    var failRestore = false
    func snapshot() -> DockSettingsSnapshot { current }
    func hide() throws { current = DockSettingsSnapshot(autoHide: true, autoHideDelay: 86400) }
    func restore(_ snapshot: DockSettingsSnapshot) throws {
        if failRestore { throw CocoaError(.fileWriteUnknown) }
        current = snapshot
    }
    func reload() throws {
        if failNextReload { failNextReload = false; throw CocoaError(.fileWriteUnknown) }
    }
}

@MainActor
private final class WheelProbe: NSView {
    var events = 0
    override func scrollWheel(with event: NSEvent) {
        events += 1
        super.scrollWheel(with: event)
    }
}

private final class WheelEvent: NSEvent, @unchecked Sendable {
    let target: NSWindow
    let targetNumber: Int
    let x: Int
    let y: Int
    @MainActor init(target: NSWindow, x: Int, y: Int) {
        self.target = target
        self.targetNumber = target.windowNumber
        self.x = x
        self.y = y
        super.init()
    }
    required init?(coder: NSCoder) { nil }
    override var momentumPhase: NSEvent.Phase { [] }
    override var phase: NSEvent.Phase { [] }
    override var type: NSEvent.EventType { .scrollWheel }
    override var window: NSWindow? { target }
    override var windowNumber: Int { targetNumber }
    override var locationInWindow: NSPoint { NSPoint(x: 50, y: 24) }
    override var deltaX: CGFloat { CGFloat(x) }
    override var deltaY: CGFloat { CGFloat(y) }
}
