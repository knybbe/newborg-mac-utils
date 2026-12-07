import AppKit
import NewborgCore
import SnapModule

/// `NewborgMacUtils --selftest-gridtransfer`: exercises Snap grid transfer end to end without UI
/// and exits 0 (all PASS) or 1. State lives in `$NEWBORG_STATE_DIR` when set, else a fresh temp
/// directory; never the real Application Support directory. The general pasteboard is used for
/// one round trip and restored afterwards. Starts no modules.
@MainActor
enum GridTransferSelfTest {
    static func runIfRequested() {
        guard CommandLine.arguments.contains("--selftest-gridtransfer") else { return }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        exit(run() ? 0 : 1)
    }

    private static var failures = 0

    private static func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
        if ok {
            print("PASS \(name)")
        } else {
            failures += 1
            let d = detail()
            print("FAIL \(name)\(d.isEmpty ? "" : ": \(d)")")
        }
    }

    private static func stateDirectory() -> (url: URL, created: Bool)? {
        let real = JSONFileStore<LayoutDocument>.supportDirectory().standardizedFileURL.resolvingSymlinksInPath()
        let url: URL
        let created: Bool
        if let env = ProcessInfo.processInfo.environment["NEWBORG_STATE_DIR"], !env.isEmpty {
            url = URL(fileURLWithPath: env, isDirectory: true)
            created = false
        } else {
            url = FileManager.default.temporaryDirectory
                .appendingPathComponent("newborg-gridtransfer-\(UUID().uuidString)", isDirectory: true)
            created = true
        }
        let resolved = url.standardizedFileURL.resolvingSymlinksInPath()
        if resolved.path == real.path || resolved.path.hasPrefix(real.path + "/") { return nil }
        return (url, created)
    }

    static func run() -> Bool {
        guard let state = stateDirectory() else {
            print("FAIL state-dir: refusing to use the real Application Support directory")
            print("GRIDTRANSFER_SELFTEST FAIL")
            return false
        }
        defer { if state.created { try? FileManager.default.removeItem(at: state.url) } }
        print("GRIDTRANSFER_STATE_DIR \(state.url.path)")
        failures = 0

        // Invented keys: A is "not connected"; B/C are connected-style with the same pixel size
        // but different logical sizes; D has a different pixel size.
        let keyA = DisplayLayoutKey(vendorId: 0x1111, productId: 0x2222, pixelWidth: 3840, pixelHeight: 2160,
                                    logicalWidth: 2560, logicalHeight: 1440, rotationDegrees: 0)
        let keyB = DisplayLayoutKey(vendorId: 0x3333, productId: 0x4444, pixelWidth: 3840, pixelHeight: 2160,
                                    logicalWidth: 1920, logicalHeight: 1080, rotationDegrees: 0)
        let keyC = DisplayLayoutKey(vendorId: 0x5555, productId: 0x6666, pixelWidth: 3840, pixelHeight: 2160,
                                    logicalWidth: 3008, logicalHeight: 1692, rotationDegrees: 0)
        let keyD = DisplayLayoutKey(vendorId: 0x7777, productId: 0x8888, pixelWidth: 2560, pixelHeight: 1440,
                                    logicalWidth: 2560, logicalHeight: 1440, rotationDegrees: 0)
        let windowsUsable = PixelRect(x: 0, y: 0, width: 3840, height: 2112)
        let macUsable = PixelRect(x: 0, y: 50, width: 3840, height: 2110)

        // 1. Seed a saved grid under key A plus its catalog name.
        let store = LayoutStore(directory: state.url)
        let home = LayoutTemplate.threeColumns.makeLayout(name: "Selftest Home", key: keyA, usable: windowsUsable)
        do {
            try store.update { lib in
                lib.upsert(home)
                try lib.assign(home.id, to: keyA)
            }
            check("seed-library", store.library.activeLayout(for: keyA)?.id == home.id)
        } catch {
            check("seed-library", false, "\(error)")
        }
        var catalog = DisplayCatalog(directory: state.url)
        catalog.record([(key: keyA, name: "Selftest Inactive 4K")])
        let reloaded = DisplayCatalog(directory: state.url)
        check("catalog-persisted", reloaded.name(for: keyA) == "Selftest Inactive 4K")
        check("catalog-no-rewrite", !catalog.record([(key: keyA, name: "Selftest Inactive 4K")]))

        // 2. Inactive listing.
        let inactive = store.library.inactiveDisplays(connected: [keyB, keyC], catalog: reloaded)
        check("inactive-listed", inactive.count == 1 && inactive.first?.key == keyA
              && inactive.first?.title == "Selftest Inactive 4K" && inactive.first?.layout.id == home.id,
              "\(inactive.map(\.title))")
        check("inactive-excludes-connected",
              store.library.inactiveDisplays(connected: [keyA], catalog: reloaded).isEmpty)

        // 3. Copy to a same-pixel key with a different logical size (fits → exact).
        do {
            let plan = try GridImportPlan.make(layout: home, sourceName: "Selftest Inactive 4K", targetKey: keyB,
                                               targetName: "Selftest B", targetUsable: windowsUsable,
                                               current: store.library.activeLayout(for: keyB))
            check("copy-exact", !plan.adjusted && plan.layout.zones == home.zones && plan.layout.id != home.id)
            let undo = try store.applyGridPlan(plan)
            check("copy-applied", store.library.activeLayout(for: keyB)?.id == plan.layout.id && undo.previousLayoutId == nil)
        } catch {
            check("copy-exact", false, "\(error)")
        }
        check("copy-refuses-pixel-mismatch", { () -> Bool in
            do {
                _ = try GridImportPlan.make(layout: home, sourceName: "A", targetKey: keyD, targetName: "Selftest D",
                                            targetUsable: PixelRect(x: 0, y: 0, width: 2560, height: 1440), current: nil)
                return false
            } catch let e as SnapGridError {
                if case .pixelSizeMismatch = e { return true }
                return false
            } catch { return false }
        }())

        // 4. JSON round trip through the real general pasteboard (saved and restored).
        let grid = SnapGridTransfer(layout: home, displayName: "Selftest Inactive 4K", appVersion: Updater.currentVersion)
        var decoded: SnapGridTransfer?
        let general = NSPasteboard.general
        let saved = snapshot(general)
        let savedText = general.string(forType: .string)
        do {
            let text = try grid.encodedString()
            let pb = SystemGridPasteboard(general)
            check("pasteboard-write", pb.writeText(text))
            check("pasteboard-type", general.types?.contains(.string) == true)
            if let back = pb.readText() {
                decoded = try SnapGridTransfer.decode(back)
                check("json-roundtrip", decoded == grid)
            } else {
                check("json-roundtrip", false, "nothing read back")
            }
        } catch {
            check("json-roundtrip", false, (error as? LocalizedError)?.errorDescription ?? "\(error)")
        }
        restore(general, saved)
        check("pasteboard-restored", general.string(forType: .string) == savedText)

        // 5. Paste plan onto a target with a smaller usable rect (menu bar at the top), then undo.
        if let decoded {
            do {
                let plan = try GridImportPlan.make(grid: decoded, targetKey: keyC, targetName: "Selftest C",
                                                   targetUsable: macUsable, current: store.library.activeLayout(for: keyC))
                let rects = plan.layout.zones.map(\.rect)
                let sharedEdges = rects.count == 3 && rects[0].maxX == rects[1].minX && rects[1].maxX == rects[2].minX
                let inside = rects.allSatisfy { macUsable.contains($0) }
                check("paste-plan-adjusted", plan.adjusted && sharedEdges && inside
                      && rects.allSatisfy { $0.minY == 50 && $0.maxY == 2160 }, "\(rects)")
                check("paste-plan-validates", (try? plan.layout.validate(minZoneSize: 1)) != nil)
                let before = store.library.document.layouts.count
                let undo = try store.applyGridPlan(plan)
                check("paste-applied", store.library.activeLayout(for: keyC)?.id == plan.layout.id
                      && store.library.document.layouts.count == before + 1)
                try store.undoGridChange(undo)
                check("undo-restores-none", store.library.activeLayout(for: keyC) == nil
                      && store.library.document.layouts.count == before)
            } catch {
                check("paste-plan-adjusted", false, (error as? LocalizedError)?.errorDescription ?? "\(error)")
            }
        }

        // 6. What was saved still reads back as a valid layouts.json.
        let file = state.url.appendingPathComponent("layouts.json")
        check("layouts-file-valid", (try? LayoutDocument.decode(Data(contentsOf: file))) != nil)

        print("GRIDTRANSFER_SELFTEST \(failures == 0 ? "PASS" : "FAIL")")
        return failures == 0
    }

    // MARK: Pasteboard save/restore

    private typealias Snapshot = [[(NSPasteboard.PasteboardType, Data)]]

    private static func snapshot(_ pb: NSPasteboard) -> Snapshot {
        (pb.pasteboardItems ?? []).map { item in
            item.types.compactMap { t in item.data(forType: t).map { (t, $0) } }
        }
    }

    private static func restore(_ pb: NSPasteboard, _ s: Snapshot) {
        pb.clearContents()
        guard !s.isEmpty else { return }
        let items: [NSPasteboardItem] = s.map { pairs in
            let item = NSPasteboardItem()
            for (t, d) in pairs { item.setData(d, forType: t) }
            return item
        }
        pb.writeObjects(items)
    }
}
