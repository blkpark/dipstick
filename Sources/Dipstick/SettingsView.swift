import AppKit
import SwiftUI

/// Start at login, through the same LaunchAgent as scripts/install-login.sh, so
/// that the two can never start the app twice. Only the file changes here: it is
/// read at the next login, and unloading the agent now would quit the app.
enum LoginItem {
    private static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/dev.blkpark.dipstick.plist")

    static var on: Bool {
        get { FileManager.default.fileExists(atPath: file.path) }
        set {
            guard newValue else { try? FileManager.default.removeItem(at: file); return }
            guard let app = Bundle.main.executablePath,
                  let data = try? PropertyListSerialization.data(
                    fromPropertyList: ["Label": "dev.blkpark.dipstick", "ProgramArguments": [app],
                                       "RunAtLoad": true, "KeepAlive": false] as [String: Any],
                    format: .xml, options: 0) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }
}

struct SettingsView: View {
    let snapshot: Snapshot?
    let onLanguage: (String) -> Void
    let atLogin: Bool
    let onAtLogin: (Bool) -> Void
    let alertsOn: Bool
    let onAlerts: (Bool) -> Void
    let onBarWindow: (String) -> Void
    let aiChips: [Chip]
    let onAI: (String) -> Void
    let onAIOrder: ([String]) -> Void
    let systemChips: [Chip]
    let onSystem: (String) -> Void
    let onSystemOrder: ([String]) -> Void
    let onReset: () -> Void
    @ObservedObject var updater: Updater

    private func t(_ key: String, _ en: String) -> String { snapshot?.strings[key] ?? en }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            group(t("setGeneral", "General")) {
                line("globe", t("setLanguage", "Language")) {
                    Picker("", selection: Binding(get: { snapshot?.langSetting ?? "auto" }, set: onLanguage)) {
                        Text(t("setLangAuto", "Same as this Mac")).tag("auto")
                        // Each in its own language, to be found from the wrong one.
                        Text("한국어").tag("ko")
                        Text("English").tag("en")
                    }
                    .labelsHidden().fixedSize()
                    .accessibilityLabel(t("setLanguage", "Language"))
                }
                Divider()
                toggle("power", t("setAtLogin", "Start at login"), atLogin, onAtLogin)
                Divider()
                toggle("bell", t("setAlerts", "Notify when a limit runs low or recovers"), alertsOn, onAlerts)
            }
            group(t("barWindowLabel", "In the menu bar"), note: t("chipHint", "Click to show or hide, drag to reorder")) {
                line("calendar.badge.clock", t("setBarLimit", "Limit to show")) {
                    Picker("", selection: Binding(get: { snapshot?.barWindow ?? "binds" }, set: onBarWindow)) {
                        Text(t("barBinds", "Auto")).tag("binds")
                        Text(t("bar5h", "5h")).tag("5h")
                        Text(t("bar7d", "7d")).tag("7d")
                        Text(t("barBoth", "Both")).tag("both")
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 230)
                    .accessibilityLabel(t("setBarLimit", "Limit to show"))
                }
                Divider()
                line("sparkles", "AI") { chips(aiChips, onAI, onAIOrder) }
                Divider()
                line("laptopcomputer", "Mac") { chips(systemChips, onSystem, onSystemOrder) }
            }
            group(t("setUpdates", "Updates")) {
                toggle("magnifyingglass", t("setUpdateCheck", "Check for new versions daily"), updater.checks) { updater.checks = $0 }
                Divider()
                toggle("arrow.down.circle", t("setUpdateInstall", "Install them automatically"), updater.checks && updater.installs) { updater.installs = $0 }
                    .disabled(!updater.checks).opacity(updater.checks ? 1 : 0.5)
                Divider()
                line("info.circle", "Dipstick " + Updater.version) {
                    Text(updateText).font(.system(size: 11)).foregroundStyle(.secondary)
                        .lineLimit(2).multilineTextAlignment(.trailing).help(updateText)
                    if case .available = updater.state {
                        Button(action: updater.install) { Label(t("updateInstall", "Install"), systemImage: "square.and.arrow.down") }
                    } else {
                        IconButton(symbol: "arrow.clockwise", label: t("updateCheck", "Check now"), busy: updater.state == .checking) { updater.check(asked: true) }
                            .disabled(updater.state == .checking || updater.state == .installing)
                    }
                }
            }
            HStack {
                Button(action: onReset) { Label(t("setReset", "Reset order and items"), systemImage: "arrow.counterclockwise") }
                Spacer()
            }
        }
        .padding(20)
        .frame(width: 460)
    }

    private var updateText: String {
        switch updater.state {
        case .idle: return ""
        case .checking: return t("refreshing", "checking…")
        case .current: return t("updateCurrent", "Up to date")
        case .installing: return t("updateInstalling", "installing…")
        case .available(let v): return t("updateFound", "{v} is out").replacingOccurrences(of: "{v}", with: v)
        case .failed(let why): return t("updateFailed", "Could not update") + " — " + why
        }
    }

    private func group<V: View>(_ title: String, note: String? = nil, @ViewBuilder _ rows: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer()
                if let note { Text(note).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
            VStack(alignment: .leading, spacing: 9, content: rows)
                .padding(12)
                .background(Color.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func line<V: View>(_ icon: String, _ label: String, @ViewBuilder _ control: () -> V) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 13)).foregroundStyle(.secondary).frame(width: 18).accessibilityHidden(true)
            Text(label).font(.system(size: 13)).fixedSize()
            Spacer(minLength: 0)
            control()
        }
        .frame(minHeight: 22)
    }

    private func toggle(_ icon: String, _ label: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        line(icon, label) {
            Toggle(label, isOn: Binding(get: { on }, set: set)).toggleStyle(.switch).controlSize(.small).labelsHidden()
        }
    }

    private func chips(_ all: [Chip], _ toggle: @escaping (String) -> Void, _ order: @escaping ([String]) -> Void) -> ChipRow {
        ChipRow(chips: all, left: t("moveLeft", "Move left"), right: t("moveRight", "Move right"), onToggle: toggle, onOrder: order)
    }
}
