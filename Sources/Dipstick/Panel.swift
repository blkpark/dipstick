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
    static let dsGauge = Font.system(size: 17, weight: .medium, design: .monospaced)
    static let dsMono = Font.system(size: 10, weight: .regular, design: .monospaced)
}

func stateColor(_ state: String) -> Color {
    switch state {
    case "GO": return .green
    case "TIGHT": return .yellow
    case "LOW": return .orange
    case "BLOCKED": return .red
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

/// The headline reading: a ring is read at a glance where a number needs focus.
struct Gauge: View {
    let remaining: Double
    let state: String
    let caption: String

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.secondary.opacity(0.18), lineWidth: 7)
            Circle()
                .trim(from: 0, to: max(0.01, min(1, remaining / 100)))
                .stroke(stateColor(state), style: StrokeStyle(lineWidth: 7, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int(remaining.rounded()))%")
                    .font(.dsGauge)
                Text(caption)
                    .font(.system(size: 8.5))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 76, height: 76)
    }
}

/// One window on one dense line: name, an inline track, the figure, the reset.
/// Instrument-panel compression rather than a card per reading -- the tile
/// layout spent ~90pt on what this says in 18.
struct WindowRow: View {
    let window: Window
    let strings: [String: String]

    private var tint: Color { stateColor(window.state) }
    private var alarming: Bool { ["LOW", "BLOCKED"].contains(window.state) }

    var body: some View {
        HStack(spacing: 6) {
            Text(window.name)
                .font(.system(size: 11))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .layoutPriority(1)
            if window.binds {
                Text(strings["binds"] ?? "binds")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(tint)
                    .fixedSize()
                    .padding(.horizontal, 4).padding(.vertical, 1)
                    .background(tint.opacity(0.14), in: Capsule())
            }
            Spacer(minLength: 6)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.16))
                Capsule().fill(tint)
                    .frame(width: max(2, 44 * window.remaining / 100))
            }
            .frame(width: 44, height: 3)
            Text("\(Int(window.remaining.rounded()))%")
                .font(.system(size: 12, weight: .medium, design: .monospaced))
                .foregroundStyle(alarming ? tint : Color.primary)
                .frame(width: 40, alignment: .trailing)
            Text(window.resetsIn)
                .font(.system(size: 9.5, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(width: 74, alignment: .trailing)
                .lineLimit(1)
        }
        .padding(.vertical, 1.5)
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
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(sub.sub).font(.dsTitle)
                if sub.isMain {
                    Text("MAIN")
                        .font(.system(size: 8.5, weight: .semibold)).kerning(0.5)
                        .foregroundStyle(Color.accentColor)
                    .padding(.horizontal, 4).padding(.vertical, 1)
                        .overlay(RoundedRectangle(cornerRadius: 3)
                            .stroke(Color.accentColor, lineWidth: 1))
                }
                Spacer(minLength: 6)
                Text(sub.account)
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            ForEach(Array(sub.windows.enumerated()), id: \.offset) { i, win in
                // The pool heads its windows: beside each name it did not fit,
                // and the cut left rows that could not be told apart.
                if let pool = win.pool, i == 0 || sub.windows[i - 1].pool != pool {
                    Text(pool)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.top, i == 0 ? 0 : 3)
                }
                WindowRow(window: win, strings: strings)
                if let out = win.runsOut {
                    Text(out).font(.system(size: 10)).foregroundStyle(.secondary)
                }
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
            if sub.codexActive == false {
                // Read for display only: one Codex account takes launches.
                Button(strings["useCodex"] ?? "Use this Codex") { onCodex(sub.key) }
                    .buttonStyle(.link)
                    .font(.system(size: 11))
                    .padding(.top, 1)
            } else if sub.selectable {
                Button(sub.isMain ? (strings["unsetMain"] ?? "Unset as main")
                                  : (strings["setAsMain"] ?? "Set as main")) {
                    onPick(sub.isMain ? "auto" : sub.key)
                }
                .buttonStyle(.link)
                .font(.system(size: 11))
                .padding(.top, 1)
            }
        }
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

    private var headline: Subscription? {
        guard let subs = snapshot?.subscriptions.filter({ !$0.windows.isEmpty }) else { return nil }
        return subs.first(where: \.isMain)
            ?? subs.min { ($0.binding?.remaining ?? 101) < ($1.binding?.remaining ?? 101) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            scrollingBody
            footer
        }
        .padding(14)
        .frame(width: 340)
    }

    private var header: some View {
        Group {
            HStack {
                Image(systemName: "gauge.with.dots.needle.bottom.50percent")
                    .foregroundStyle(.secondary)
                Text("dipstick").font(.dsTitle)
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

            if let lead = headline, let win = lead.binding {
                HStack(spacing: 14) {
                    Gauge(remaining: win.remaining, state: win.state, caption: win.name)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(lead.sub).font(.system(size: 13, weight: .semibold))
                        Text(win.why)
                            .font(.dsCaption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 12)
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

                // Which horizon the bar leads with, on its own row: a segmented
                // control next to the pin toggle overran the 340pt panel. A bar
                // mixing 7-day and 5-hour columns has to be read twice, so the
                // axis is a choice rather than whatever each pool happens to bind on.
                HStack(spacing: 8) {
                    Text(strings["barWindowLabel"] ?? "Menu bar")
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
                HStack(spacing: 4) {
                    Text(strings["systemLabel"] ?? "System").font(.system(size: 11))
                    Spacer(minLength: 8)
                    ForEach(Metric.allCases) { m in
                        let on = systemShown.contains(m)
                        Button { onSystem(m) } label: {
                            Text(m.label).font(.system(size: 9.5, weight: on ? .semibold : .regular))
                                .foregroundStyle(on ? Color.white : Color.secondary)
                                .fixedSize()
                                .padding(.horizontal, 5).padding(.vertical, 2.5)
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

    /// The list is the only part that can grow without bound -- four
    /// subscriptions with several windows each already overflows a screen -- so
    /// it scrolls while the gauge and the actions stay put.
    /// Fits the content when it is short and scrolls only when it is not — a
    /// greedy ScrollView otherwise pads the panel to its cap with empty space.
    private var scrollingBody: some View {
        ViewThatFits(in: .vertical) {
            listBody
            ScrollView(.vertical) { listBody }
        }
        .frame(maxHeight: 400)
        .scrollIndicators(.automatic)
    }

    private var listBody: some View {
            VStack(alignment: .leading, spacing: 0) {
            if let snap = snapshot {
                SectionHeader(title: strings["subscriptions"] ?? "subscriptions")
                VStack(alignment: .leading, spacing: 10) {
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
