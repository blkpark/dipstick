// The dropdown panel.
//
// This is a popover with a SwiftUI view rather than an NSMenu. A menu fixes the
// font, the row height and the layout, so the readings could only ever be a list
// of sentences; a panel can put a label on the left and its figure on the right,
// align the columns, and group things under quiet section headings.

import SwiftUI

// MARK: - Type scale
//
// Four sizes only. Hierarchy comes from weight and colour, not from a new size
// per element -- that is what made the earlier menu read as noise.

extension Font {
    static let dsSection = Font.system(size: 9.5, weight: .medium).width(.expanded)
    static let dsLabel = Font.system(size: 12)
    /// SF Mono for every figure: fixed advance widths keep the percentage and the
    /// recovery columns from shifting as the numbers change.
    static let dsValue = Font.system(size: 11.5, weight: .regular, design: .monospaced)
    static let dsTitle = Font.system(size: 13, weight: .semibold)
    static let dsCaption = Font.system(size: 10.5)
    static let dsMono = Font.system(size: 10, weight: .regular, design: .monospaced)
}

func stateColor(_ state: String) -> Color {
    switch state {
    case "GO": return .green
    case "TIGHT": return .yellow
    case "LOW": return .orange
    case "BLOCKED", "FULL": return .red
    case "STALE": return .purple
    default: return .secondary
    }
}

// MARK: - Pieces

/// Quiet uppercase rule between groups, as in the system's own panels.
struct SectionHeader: View {
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
            Text(title.uppercased())
                .font(.dsSection)
                .foregroundStyle(.secondary)
                .fixedSize()
            Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
        }
        .padding(.top, 10)
        .padding(.bottom, 6)
    }
}

func vendorTint(_ sub: String) -> NSColor {
    if sub.hasPrefix("Claude") { return NSColor(srgbRed: 0.87, green: 0.47, blue: 0.34, alpha: 1) }
    if sub.hasPrefix("Codex") { return NSColor(srgbRed: 0.10, green: 0.66, blue: 0.52, alpha: 1) }
    if sub.hasPrefix("Antigravity") { return NSColor(srgbRed: 0.33, green: 0.54, blue: 0.96, alpha: 1) }
    return NSColor(srgbRed: 0.60, green: 0.50, blue: 0.85, alpha: 1)
}

/// Whose quota this is, before anything is read.
struct VendorBadge: View {
    let sub: String

    /// Stands in when the vendor's app, and so its logo, is not on this Mac.
    private var symbol: String {
        sub.hasPrefix("Claude") ? "asterisk" : sub.hasPrefix("Codex") ? "terminal"
            : sub.hasPrefix("Antigravity") ? "arrow.up" : "curlybraces"
    }

    var body: some View {
        Group {
            if let icon = Logos.icon(sub) {
                Image(nsImage: icon).resizable().interpolation(.high)
                    .frame(width: 32, height: 32).padding(-3)        // app icons carry their own margin
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(Color(nsColor: vendorTint(sub)).gradient, in: RoundedRectangle(cornerRadius: 7))
            }
        }
        .accessibilityHidden(true)
    }
}

/// One window: what is left, as a tank that drains. Thick and full width on
/// purpose -- the system panels count what is used, on notches, and the two
/// must not be mistaken for each other.
struct WindowRow: View {
    let window: Window
    let lead: Bool              // the main subscription's deciding window
    let flag: Bool              // worth saying which of several runs out first
    let strings: [String: String]

    private var tint: Color { stateColor(window.state) }
    private var alarming: Bool { ["LOW", "BLOCKED"].contains(window.state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(window.name).font(.system(size: 11.5, weight: .medium)).fixedSize()
                if flag && window.binds {
                    Text(strings["binds"] ?? "binds")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.secondary.opacity(0.16), in: Capsule())
                }
                if !window.resetsIn.isEmpty {
                    Text((strings["resetsAt"] ?? "{t}").replacingOccurrences(of: "{t}", with: window.resetsIn))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                Text("\(Int(window.remaining.rounded()))%")
                    .font(.system(size: lead ? 22 : 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(alarming ? tint : Color.primary)
                    .fixedSize()
                Text(strings["left"] ?? "left").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(tint.gradient)
                        .frame(width: max(window.remaining > 0 ? 8 : 0, g.size.width * min(100, window.remaining) / 100))
                }
            }
            .frame(height: lead ? 10 : 8)
            .accessibilityHidden(true)
            if let out = window.runsOut {
                Text(out).font(.system(size: 10)).foregroundStyle(alarming ? tint : Color.secondary)
            }
            if lead {
                Text(window.why).font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct SubscriptionBlock: View {
    let sub: Subscription
    let strings: [String: String]
    let onPick: (String) -> Void
    let onLogin: (Login) -> Void
    let signingIn: Bool
    let onCodex: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                VendorBadge(sub: sub.sub)
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Text(sub.sub).font(.dsTitle)
                        if sub.isMain {
                            Text("MAIN")
                                .font(.system(size: 8.5, weight: .bold)).kerning(0.4)
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5).padding(.vertical, 1)
                                .background(Color.accentColor, in: Capsule())
                        }
                    }
                    Text(sub.account).font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 6)
                pick
            }
            ForEach(Array(sub.windows.enumerated()), id: \.offset) { i, win in
                // The pool heads its windows: beside each name it did not fit,
                // and the cut left rows that could not be told apart.
                if let pool = win.pool, i == 0 || sub.windows[i - 1].pool != pool {
                    Text(pool)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, i == 0 ? 0 : 2)
                }
                WindowRow(window: win, lead: sub.isMain && win.binds, flag: sub.windows.count > 1, strings: strings)
            }
            if let reserve = sub.reserve, reserve.state != "GO" {
                Label(reserve.text, systemImage: "exclamationmark.triangle.fill")
                    .font(.dsCaption)
                    .foregroundStyle(stateColor(reserve.state))
                    .padding(.top, 2)
            }
            if let login = sub.login, login.needed || login.daysLeft != nil {
                HStack(spacing: 6) {
                    if login.needed {
                        Label(signingIn ? (strings["loginWaiting"] ?? "waiting for sign-in")
                                        : (strings["loginNeeded"] ?? "Login expired"),
                              systemImage: "person.crop.circle.badge.exclamationmark")
                            .font(.dsCaption).foregroundStyle(stateColor("LOW"))
                    }
                    Button(strings["login"] ?? "Sign in…") { onLogin(login) }
                        .controlSize(.small)
                }
                .padding(.vertical, 2)
            }
            if !sub.note.isEmpty {
                Text(sub.note).font(.dsCaption).foregroundStyle(.tertiary)
            }
            // Credits are shown, never weighed: spending past a plan limit is a
            // money decision, so they stay out of the pace pick entirely.
            if let credits = sub.credits, let text = credits.text, !text.isEmpty {
                Label(text, systemImage: "creditcard")
                    .font(.dsCaption)
                    .foregroundStyle(credits.enabled ? .secondary : .tertiary)
            }
        }
        .padding(11)
        .background(Color.secondary.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
        .overlay {
            if sub.isMain {
                RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.55), lineWidth: 1)
            }
        }
    }

    @ViewBuilder private var pick: some View {
        Group {
            if sub.codexActive == false {
                // Read for display only: one Codex account takes launches.
                Button(strings["useCodex"] ?? "Use this Codex") { onCodex(sub.key) }
            } else if sub.selectable {
                Button(sub.isMain ? (strings["unsetMain"] ?? "Unset as main")
                                  : (strings["setAsMain"] ?? "Set as main")) {
                    onPick(sub.isMain ? "auto" : sub.key)
                }
            }
        }
        .controlSize(.small)
        .fixedSize()
    }
}

// MARK: - Panel

struct PanelView: View {
    let snapshot: Snapshot?
    let cliMissing: Bool
    let refreshing: Bool
    let lastSync: Date?
    let lastSyncFailed: Bool
    let onPick: (String) -> Void
    let onLogin: (Login) -> Void
    let signingIn: Bool
    let onCodex: (String) -> Void
    let onMode: (String) -> Void
    let onBarWindow: (String) -> Void
    let systemShown: Set<Metric>
    let onSystem: (Metric) -> Void
    let onDashboard: () -> Void
    let alertsOn: Bool
    let onAlerts: (Bool) -> Void
    let onRefresh: () -> Void
    let onQuit: () -> Void

    private var strings: [String: String] { snapshot?.strings ?? [:] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            scrollingBody
            barSettings
            footer
        }
        .fontDesign(.rounded)
        .padding(14)
        .frame(width: 340)
    }

    private var header: some View {
        Group {
            HStack {
                Image(systemName: "sparkles").foregroundStyle(.purple)
                Text(strings["aiTitle"] ?? "AI quota left").font(.system(size: 15, weight: .bold))
                Spacer()
                if let snap = snapshot {
                    Text(String(snap.takenAt.suffix(8)))
                        .font(.dsMono)
                        .foregroundStyle(.tertiary)
                }
            }

            if cliMissing {
                Text(strings["notFound"] ?? "dipstick CLI not found in ~/.local/bin")
                    .font(.dsLabel).foregroundStyle(.secondary).padding(.vertical, 20)
            } else if snapshot == nil {
                Text(strings["noReading"] ?? "No reading yet")
                    .font(.dsLabel).foregroundStyle(.secondary).padding(.vertical, 20)
            }

            if let snap = snapshot {
                HStack(spacing: 8) {
                    // The pin toggle lives here, not in a settings sheet: whether
                    // one subscription takes everything is the panel's main lever.
                    Toggle(isOn: Binding(
                        get: { snap.mainMode == "pinned" },
                        set: { onMode($0 ? "pinned" : "weighted") })) {
                        Text(strings["pinnedMode"] ?? "Pinned main")
                            .font(.system(size: 11))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    Spacer(minLength: 8)
                    if let next = snap.nextLaunch {
                        Text((strings["nextLaunch"] ?? "Next launch") + ":")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                        Text(next)
                            .font(.system(size: 10, weight: .semibold))
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    /// The list is the only part that can grow without bound -- four
    /// subscriptions with several windows each already overflows a screen -- so
    /// it scrolls while the header and the actions stay put.
    /// Fits the content when it is short and scrolls only when it is not — a
    /// greedy ScrollView otherwise pads the panel to its cap with empty space.
    private var scrollingBody: some View {
        ViewThatFits(in: .vertical) {
            listBody
            ScrollView(.vertical) { listBody }
        }
        .frame(maxHeight: 510)
        .padding(.top, 10)
        .scrollIndicators(.automatic)
    }

    private var listBody: some View {
            VStack(alignment: .leading, spacing: 0) {
            if let snap = snapshot {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(snap.subscriptions.enumerated()), id: \.offset) { _, sub in
                        SubscriptionBlock(sub: sub, strings: strings, onPick: onPick,
                                          onLogin: onLogin, signingIn: signingIn, onCodex: onCodex)
                    }
                }

                let running = snap.runningCodex.reduce(0) { $0 + $1.count }
                if running > 0 {
                    SectionHeader(title: strings["runningSection"] ?? "running")
                    ForEach(Array(snap.runningCodex.prefix(4).enumerated()), id: \.offset) { _, proc in
                        HStack {
                            Text(proc.home.replacingOccurrences(
                                of: NSHomeDirectory(), with: "~"))
                                .font(.dsMono)
                                .foregroundStyle(.secondary)
                                .lineLimit(1).truncationMode(.middle)
                            Spacer(minLength: 8)
                            Text("\(proc.count)").font(.dsValue)
                        }
                        .padding(.vertical, 1)
                    }
                }
            }
            }
    }

    /// What the menu bar shows: the AI side and this Mac, one row each.
    @ViewBuilder private var barSettings: some View {
        if let snap = snapshot {
            VStack(alignment: .leading, spacing: 0) {
                SectionHeader(title: strings["barWindowLabel"] ?? "Menu bar")
                // Which horizon the bar leads with, on its own row: a segmented
                // control next to the pin toggle overran the 340pt panel. A bar
                // mixing 7-day and 5-hour columns has to be read twice, so the
                // axis is a choice rather than whatever each pool happens to bind on.
                HStack(spacing: 8) {
                    Label("AI", systemImage: "sparkles")
                        .font(.system(size: 11))
                    Spacer(minLength: 8)
                    Picker("", selection: Binding(
                        get: { snap.barWindow ?? "binds" },
                        set: { onBarWindow($0) })) {
                        Text(strings["barBinds"] ?? "binds").tag("binds")
                        Text(strings["bar5h"] ?? "5h").tag("5h")
                        Text(strings["bar7d"] ?? "7d").tag("7d")
                    }
                    .pickerStyle(.segmented)
                    .controlSize(.mini)
                    .labelsHidden()
                    .frame(width: 180)
                }
                .padding(.top, 7)

                // This Mac's own gauges: one menu bar item each, on or off.
                HStack(spacing: 3) {
                    Label(strings["systemLabel"] ?? "This Mac", systemImage: "laptopcomputer").font(.system(size: 11)).fixedSize()
                    Spacer(minLength: 8)
                    ForEach(Metric.allCases) { m in
                        let on = systemShown.contains(m)
                        Button { onSystem(m) } label: {
                            Text(m.label).font(.system(size: 9.5, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? Color.white : Color.secondary)
                                .fixedSize()
                                .padding(.horizontal, 4).padding(.vertical, 2.5)
                                .background(on ? Color.accentColor : Color.secondary.opacity(0.18),
                                            in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(.top, 7)
            }
        }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 0) {
            Divider().padding(.top, 10).padding(.bottom, 8)
            HStack(spacing: 14) {
                Button(strings["openDashboard"] ?? "Open dashboard…", action: onDashboard)
                Toggle(isOn: Binding(get: { alertsOn }, set: { onAlerts($0) })) {
                    Text(strings["notifications"] ?? "Alerts").font(.system(size: 11))
                }
                .toggleStyle(.checkbox)
                if refreshing {
                    HStack(spacing: 5) {
                        ProgressView().controlSize(.small)
                        Text(strings["refreshing"] ?? "syncing…").foregroundStyle(.secondary)
                    }
                } else {
                    Button(strings["refresh"] ?? "Refresh", action: onRefresh)
                }
                Spacer()
                Button(strings["quit"] ?? "Quit", action: onQuit)
            }
            .buttonStyle(.link)
            .font(.system(size: 11))
            syncLine
        }
    }

    /// When the numbers last actually changed hands -- the whole point of the
    /// line is answering "is this current or stuck?" at a glance.
    @ViewBuilder private var syncLine: some View {
        if lastSyncFailed {
            Label(strings["syncFailed"] ?? "sync failed — showing last values",
                  systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 9.5))
                .foregroundStyle(.orange)
                .padding(.top, 5)
        } else if let t = lastSync {
            Text((strings["syncedAt"] ?? "synced {t}")
                    .replacingOccurrences(of: "{t}",
                        with: t.formatted(date: .omitted, time: .standard)))
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .padding(.top, 5)
        }
    }
}

extension Subscription {
    /// The window a card's verdict comes from: the one the CLI marked as binding,
    /// falling back to the lowest reading.
    var binding: Window? {
        windows.first(where: \.binds) ?? windows.min { $0.remaining < $1.remaining }
    }
}

extension Window {
    var bindsLabel: String { "!" }
}
