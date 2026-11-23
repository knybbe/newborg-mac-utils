import Foundation
import NewborgCore

/// `NewborgMacUtils --caps2ctrl status|on|off`: runs the same engine the Settings toggle uses against
/// the live system (connected keyboards, the -currentHost preference, hidutil), prints one line per
/// connected keyboard plus the status, and exits. For testing and scripting; it does not change the
/// app's own auto-apply setting, starts no modules and shows no UI.
enum Caps2CtrlCLI {
    static func runIfRequested() {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--caps2ctrl") else { return }
        let verb = args.indices.contains(i + 1) ? args[i + 1] : "status"
        let system = LiveModifierMappingSystem()
        let engine = Caps2CtrlEngine(system: system, stash: UserDefaultsCaps2CtrlStash())
        let status: Caps2CtrlStatus
        switch verb {
        case "status": status = engine.status()
        case "on": status = engine.enable()
        case "off": status = engine.disable()
        default:
            FileHandle.standardError.write(Data("usage: --caps2ctrl status|on|off\n".utf8))
            exit(64)
        }
        for kb in system.connectedKeyboards() {
            let state: String
            switch system.storedMapping(for: kb) {
            case .missing: state = "missing"
            case .unrecognized: state = "unrecognized"
            case .pairs(let p): state = "\(ModifierMapping.caps2ctrlState(p)) pairs=\(p.count)"
            }
            print("CAPS2CTRL_KEYBOARD \(kb.description) \(state)")
        }
        print("CAPS2CTRL_STATUS connected=\(status.connected) on=\(status.on) failed=\(status.failed) isOn=\(status.isOn) allOn=\(status.allOn)")
        exit(status.failed == 0 ? 0 : 1)
    }
}
