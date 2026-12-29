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

/// Grows from empty when the panel opens and glides to each new reading.
struct Fill: View {
    let percent: Double
    let tint: Color
    var from: Double? = nil         // where it stood before; what is gone stays faintly visible
    @State private var shown = BarPrefs.fixed
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                if let from, from > percent {
                    Capsule().fill(tint.opacity(0.35)).frame(width: width(from, g)).transition(.opacity)
                }
                Capsule().fill(tint.gradient)
                    .frame(width: shown || still ? width(percent, g) : from.map { width($0, g) } ?? 0)
            }
            .animation(still ? nil : .spring(response: 0.55, dampingFraction: 0.9), value: percent)
        }
        .onAppear { withAnimation(still ? nil : .spring(response: 0.6, dampingFraction: 0.88)) { shown = true } }
        .accessibilityHidden(true)
    }

    private func width(_ p: Double, _ g: GeometryProxy) -> CGFloat { max(p > 0 ? 8 : 0, g.size.width * min(100, p) / 100) }
}

/// What each window read when it was last on screen, and so what has changed.
/// Kept outside the rows: SwiftUI may build those anew at any time.
final class Changes: ObservableObject {
    static let shared = Changes()
    @Published private(set) var from: [String: Double] = [:]
    private var seen: [String: Double] = [:]
    private var over: Timer?

    static func key(_ sub: Subscription, _ w: Window) -> String { [sub.key, w.pool ?? "", w.name].joined(separator: "|") }

    /// The panel shows these now. A second change adds to a difference still up.
    func look(_ subs: [Subscription]) {
        var next = from, new = false
        for sub in subs {
            for w in sub.windows {
                let key = Self.key(sub, w)
                if let before = seen[key], before.rounded() != w.remaining.rounded() {
                    next[key] = next[key] ?? before
                    new = true
                }
                seen[key] = w.remaining
            }
        }
        guard new else { return }
        set(next, .spring(response: 0.35, dampingFraction: 0.7))
        over?.invalidate()
        over = .scheduledTimer(withTimeInterval: 8, repeats: false) { [weak self] _ in self?.set([:], .easeOut(duration: 0.6)) }
    }

    func forget() { over?.invalidate(); from = [:] }

    private func set(_ v: [String: Double], _ how: Animation) {
        withAnimation(Moved.still ? nil : how) { from = v }
    }
}

/// "▼ 3%p" beside a figure: how far it moved since it was last looked at.
struct Difference: View {
    let points: Int
    let help: String

    var body: some View {
        Label("\(abs(points))%p", systemImage: points < 0 ? "arrow.down" : "arrow.up").labelStyle(.tight)
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 1.5)
            .background(points < 0 ? Color.blue : Color.green, in: Capsule())
            .fixedSize()
            .padding(.vertical, -3)     // never makes its row taller
            .help(help)
    }
}

/// An icon close to its words, at their size: the stock gap is made for menus.
struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            configuration.icon.imageScale(.small).accessibilityHidden(true)
            configuration.title
        }
    }
}

extension LabelStyle where Self == TightLabel {
    static var tight: TightLabel { TightLabel() }
}

/// A plain icon button that shows it can be pressed, and names itself under the pointer.
struct IconButton: View {
    let symbol: String, label: String
    var busy = false
    var tint = Color.primary
    var size: CGFloat = 11
    let action: () -> Void
    @State private var over = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Button(action: action) {
            Group {
                if busy && !still {
                    TimelineView(.animation) { t in
                        Image(systemName: symbol)
                            .rotationEffect(.degrees(t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1) * 360))
                    }
                } else {
                    Image(systemName: symbol).opacity(busy ? 0.4 : 1)
                }
            }
            .font(.system(size: size, weight: .semibold)).foregroundStyle(tint)
            .frame(width: size * 2, height: size * 2)
            .background(Color.secondary.opacity(over ? 0.25 : 0), in: Circle())
            .contentShape(Circle())
        }
        .buttonStyle(.plain).disabled(busy)
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.12), value: over)
        .help(label)
        .accessibilityLabel(label)
    }
}

struct SectionHeader: View {
    let title: String
    var body: some View {
        Label(title, systemImage: "play.circle").labelStyle(.tight)
            .font(.dsSection).foregroundStyle(.secondary)
            .padding(.top, 10).padding(.bottom, 4)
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
    let key: String
    let window: Window
    let lead: Bool              // the main subscription's deciding window
    let flag: Bool              // worth saying which of several runs out first
    let strings: [String: String]
    @ObservedObject private var changes = Changes.shared
    @Environment(\.accessibilityReduceMotion) private var still

    private var from: Double? { changes.from[key] }
    private var now: Int { Int(window.remaining.rounded()) }
    private var points: Int { from.map { now - Int($0.rounded()) } ?? 0 }

    private var tint: Color { stateColor(window.state) }
    private var alarming: Bool { ["LOW", "BLOCKED"].contains(window.state) }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(window.name).font(.system(size: 11.5, weight: .medium)).fixedSize()
                if flag && window.binds {
                    Image(systemName: "flag.checkered").font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .help(strings["binds"] ?? "ends first")
                        .accessibilityLabel(strings["binds"] ?? "ends first")
                }
                if !window.resetsIn.isEmpty {
                    Label(window.resetsIn, systemImage: "clock.arrow.circlepath").labelStyle(.tight)
                        .help((strings["resetsAt"] ?? "{t}").replacingOccurrences(of: "{t}", with: window.resetsIn))
                        .accessibilityLabel((strings["resetsAt"] ?? "{t}").replacingOccurrences(of: "{t}", with: window.resetsIn))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 6)
                if points != 0 {
                    Difference(points: points, help: strings["sinceSeen"] ?? "since you last looked")
                        .transition(.scale(scale: 0.5).combined(with: .opacity))
                }
                Text("\(now)%")
                    .font(.system(size: lead ? 22 : 15, weight: .semibold).monospacedDigit())
                    .foregroundStyle(alarming ? tint : Color.primary)
                    .contentTransition(.numericText())
                    .animation(still ? nil : .easeOut(duration: 0.35), value: now)
                    .fixedSize()
                Text(strings["left"] ?? "left").font(.system(size: 10)).foregroundStyle(.secondary)
            }
            Fill(percent: window.remaining, tint: tint, from: points == 0 ? nil : from).frame(height: lead ? 10 : 8)
            if let out = window.runsOut {
                Label(out, systemImage: "hourglass").labelStyle(.tight).font(.system(size: 10)).foregroundStyle(alarming ? tint : Color.secondary)
            }
            if lead {
                Label(window.pace ?? window.why, systemImage: "speedometer").labelStyle(.tight).font(.system(size: 10)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Which cards show their reset history. Outside the views for the same reason
/// as `Changes`: opening one resizes the list, and that may rebuild its rows.
final class Unfolded: ObservableObject {
    static let shared = Unfolded()
    @Published private(set) var keys: Set<String> = []
    var onChange: () -> Void = {}

    func toggle(_ key: String) {
        keys.formSymmetricDifference([key])
        onChange()
    }
}

/// A name on the left, its figures on the right, each under its own label.
struct FactRow: View {
    let key: String
    let fact: Fact
    @ObservedObject private var unfolded = Unfolded.shared

    private var folds: Bool { fact.fold == true }
    private var open: Bool { unfolded.keys.contains(key) }
    private var rows: ArraySlice<Fact.Row> { folds ? (open ? fact.rows.prefix(8) : []) : fact.rows[...] }

    private var symbol: String {
        ["reset": "ticket", "card": "creditcard", "bars": "chart.bar", "history": "clock.arrow.circlepath"][fact.icon] ?? "info.circle"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Label(fact.title, systemImage: symbol).labelStyle(.tight)
                    .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                if !fact.value.isEmpty {
                    Text(fact.value).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(fact.rows.isEmpty ? .secondary : .primary)
                }
                if folds {
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
                        .rotationEffect(.degrees(open ? 180 : 0)).padding(.leading, -6)
                }
                ForEach(fact.items, id: \.label) { item in
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(item.label).font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(item.value).font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    }
                    .fixedSize()
                    .accessibilityElement(children: .combine)
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 6) {
                    Text(row.title).font(.system(size: 10.5)).padding(.leading, 17)
                    Spacer(minLength: 6)
                    if row.used == true {
                        Image(systemName: "ticket.fill").font(.system(size: 9)).foregroundStyle(Color.accentColor)
                    }
                    Text(row.when).font(.system(size: 10, weight: row.soon ? .semibold : .regular).monospacedDigit())
                        .foregroundStyle(row.soon ? Color.orange : .secondary)
                }
                .help(row.about)
            }
        }
        .contentShape(Rectangle())
        .help(fact.about)
        .onTapGesture { if folds { unfolded.toggle(key) } }
        .accessibilityAddTraits(folds ? .isButton : [])
    }
}

struct SubscriptionBlock: View {
    let sub: Subscription
    let movable: Bool
    let strings: [String: String]
    let onPick: (String) -> Void
    let onLogin: (Login) -> Void
    let signingIn: Bool
    let onRetry: () -> Void
    let refreshing: Bool
    let onCodex: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                VendorBadge(sub: sub.sub)
                VStack(alignment: .leading, spacing: 0) {
                    Text(sub.sub).font(.dsTitle)
                    Text(sub.account).font(.system(size: 10)).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 6)
                pick
                if movable {
                    Image(systemName: "line.3.horizontal").font(.system(size: 11))
                        .foregroundStyle(.secondary).accessibilityHidden(true)
                }
            }
            if sub.problem != nil { trouble }
            ForEach(Array(sub.windows.enumerated()), id: \.offset) { i, win in
                // The pool heads its windows: beside each name it did not fit,
                // and the cut left rows that could not be told apart.
                if let pool = win.pool, i == 0 || sub.windows[i - 1].pool != pool {
                    Text(pool)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.top, i == 0 ? 0 : 2)
                }
                WindowRow(key: Changes.key(sub, win), window: win, lead: sub.isMain && win.binds, flag: sub.windows.count > 1, strings: strings)
                    .opacity(sub.problem == nil ? 1 : 0.5)     // old figures step back
            }
            if let reserve = sub.reserve, reserve.state != "GO" {
                Label(reserve.text, systemImage: "exclamationmark.triangle.fill")
                    .font(.dsCaption)
                    .foregroundStyle(stateColor(reserve.state))
                    .padding(.top, 2)
            }
            if sub.problem == nil, sub.login?.daysLeft != nil { trouble }
            let note = sub.brief ?? sub.note
            if !note.isEmpty, sub.problem == nil {
                Label(note, systemImage: "info.circle").labelStyle(.tight).font(.dsCaption).foregroundStyle(.tertiary)
            }
            // Credits are shown, never weighed: spending past a plan limit is a
            // money decision, so they stay out of the pace pick entirely.
            if let facts = sub.facts {
                let short = facts.filter { $0.items.isEmpty && $0.rows.isEmpty }
                ForEach(facts.filter { !$0.items.isEmpty || !$0.rows.isEmpty }, id: \.title) { FactRow(key: sub.key + $0.title, fact: $0) }
                if !short.isEmpty {
                    HStack(spacing: 16) { ForEach(short, id: \.title) { FactRow(key: sub.key + $0.title, fact: $0) } }
                }
            } else if let credits = sub.credits, let text = credits.text, !text.isEmpty {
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

    /// What is wrong with this one subscription, and the one button that helps.
    private var trouble: some View {
        HStack(spacing: 8) {
            if let problem = sub.problem {
                Image(systemName: sub.login?.needed == true ? "person.crop.circle.badge.exclamationmark" : "exclamationmark.triangle.fill")
                    .font(.system(size: 13)).foregroundStyle(.orange)
                Text(signingIn ? strings["loginWaiting"] ?? "waiting for sign-in" : problem)
                    .font(.system(size: 10.5)).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
            }
            if let login = sub.login, login.needed || login.daysLeft != nil {
                Button { onLogin(login) } label: { Label(strings["login"] ?? "Sign in…", systemImage: "person.badge.key") }
                    .fixedSize()
            } else {
                IconButton(symbol: "arrow.clockwise", label: strings["retry"] ?? "Try again", busy: refreshing, action: onRetry)
            }
        }
        .controlSize(.small)
        .padding(.horizontal, sub.problem == nil ? 0 : 8).padding(.vertical, sub.problem == nil ? 0 : 6)
        .background(Color.orange.opacity(sub.problem == nil ? 0 : 0.14), in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private var pick: some View {
        Group {
            if sub.codexActive == false {
                // Read for display only: one Codex account takes launches.
                Button { onCodex(sub.key) } label: { Label(strings["useCodex"] ?? "Use this Codex", systemImage: "checkmark.circle") }
            } else if sub.selectable {
                // The star is both the mark and the switch.
                IconButton(symbol: sub.isMain ? "star.fill" : "star",
                           label: sub.isMain ? (strings["isMain"] ?? "Main — click to unset") : (strings["setAsMain"] ?? "Set as main"),
                           tint: sub.isMain ? .accentColor : .secondary, size: 13) { onPick(sub.isMain ? "auto" : sub.key) }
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
    let toolsMissing: Bool
    let onTools: () -> Void
    let refreshing: Bool
    let lastSync: Date?
    let lastSyncFailed: Bool
    let onPick: (String) -> Void
    let onLogin: (Login) -> Void
    let signingInto: String?
    let onCodex: (String) -> Void
    let onMode: (String) -> Void
    let onCardOrder: ([String]) -> Void
    let onDashboard: () -> Void
    let onSettings: () -> Void
    @ObservedObject var updater: Updater
    let onRefresh: () -> Void
    let onQuit: () -> Void

    private var strings: [String: String] { snapshot?.strings ?? [:] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            scrollingBody
            updateRow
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
                syncLine
                IconButton(symbol: "arrow.clockwise", label: strings["refresh"] ?? "Refresh", busy: refreshing, action: onRefresh)
            }
            if lastSyncFailed && !toolsMissing {
                Label(strings["syncFailed"] ?? "check failed — showing last values", systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 10)).foregroundStyle(.orange).padding(.top, 4)
            }

            if toolsMissing {
                // No reading has come in, so there are no strings from the CLI yet.
                let ko = Locale.preferredLanguages.contains { $0.hasPrefix("ko") }
                VStack(alignment: .leading, spacing: 8) {
                    Text(ko ? "한 가지만 더 설치하면 됩니다" : "One more thing to install").font(.system(size: 13, weight: .semibold))
                    Text(ko ? "사용량을 읽으려면 Apple의 명령어 도구가 필요합니다. 아래 버튼을 누르고 Apple 창에서 설치를 누르세요. 끝나면 값이 저절로 나옵니다."
                            : "Reading your quotas needs Apple's command line tools. Press the button, then Install in Apple's window. The figures appear by themselves when it is done.")
                        .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Button(action: onTools) { Label(ko ? "Apple 명령어 도구 설치" : "Install Apple's tools", systemImage: "square.and.arrow.down") }
                }
                .padding(.vertical, 16)
            } else if cliMissing {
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
                        Label(strings["pinnedMode"] ?? "Pinned main", systemImage: "pin.fill").labelStyle(.tight)
                            .font(.system(size: 11))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    Spacer(minLength: 8)
                    if let next = snap.nextLaunch {
                        Label(next, systemImage: "arrow.right.circle").labelStyle(.tight)
                            .font(.system(size: 10, weight: .semibold))
                            .help((strings["nextLaunch"] ?? "Next job") + ": " + next)
                            .accessibilityLabel((strings["nextLaunch"] ?? "Next job") + ": " + next)
                    }
                }
                .padding(.top, 10)
            }
        }
    }

    /// The list is the only part that can grow without bound -- four
    /// subscriptions with several windows each already overflows a screen -- so
    /// it scrolls while the header and the actions stay put.
    @ViewBuilder private var scrollingBody: some View {
        if let snap = snapshot {
            CardList(subs: cards(snap), up: strings["moveUp"] ?? "Move up", down: strings["moveDown"] ?? "Move down",
                     onOrder: onCardOrder) { sub, movable in
                SubscriptionBlock(sub: sub, movable: movable, strings: strings, onPick: onPick,
                                  onLogin: onLogin, signingIn: sub.login.map { $0.id == signingInto } ?? false,
                                  onRetry: onRefresh, refreshing: refreshing, onCodex: onCodex)
            } tail: {
                running(snap)
            }
            .frame(maxHeight: 600)
            .padding(.top, 10)
            .scrollIndicators(.automatic)
        }
    }

    @ViewBuilder private func running(_ snap: Snapshot) -> some View {
        if snap.runningCodex.contains(where: { $0.count > 0 }) {
            SectionHeader(title: strings["runningSection"] ?? "running")
            ForEach(Array(snap.runningCodex.prefix(4).enumerated()), id: \.offset) { _, proc in
                HStack {
                    Text(proc.home.replacingOccurrences(of: NSHomeDirectory(), with: "~"))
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

    /// The user's own order, else the usual one; main first either way. Apart from
    /// the menu bar's order, or the cards would jump under the chip being moved.
    private func cards(_ snap: Snapshot) -> [Subscription] {
        let all = BarPrefs.arranged(inVendorOrder(snap.subscriptions), by: "cardOrder", id: \.key)
        return all.filter(\.isMain) + all.filter { !$0.isMain }
    }

    @ViewBuilder private var updateRow: some View {
        if case .available(let v) = updater.state {
            HStack {
                Label((strings["updateFound"] ?? "{v} is out").replacingOccurrences(of: "{v}", with: v), systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 11.5, weight: .medium))
                Spacer()
                Button(action: updater.install) { Label(strings["updateInstall"] ?? "Install", systemImage: "square.and.arrow.down") }.controlSize(.small)
            }
            .padding(.top, 10)
        } else if updater.state == .installing {
            Text(strings["updateInstalling"] ?? "installing…").font(.system(size: 11)).foregroundStyle(.secondary).padding(.top, 10)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            IconButton(symbol: "chart.bar.xaxis", label: strings["openDashboard"] ?? "Dashboard", size: 13, action: onDashboard)
            IconButton(symbol: "gearshape", label: strings["settings"] ?? "Settings", size: 13, action: onSettings)
            Spacer()
            IconButton(symbol: "power", label: strings["quit"] ?? "Quit", size: 13, action: onQuit)
        }
        .controlSize(.small)
        .padding(.top, 11)
    }

    /// When the numbers last changed hands: is this current, or stuck?
    @ViewBuilder private var syncLine: some View {
        if refreshing {
            Text(strings["refreshing"] ?? "checking…").font(.system(size: 10)).foregroundStyle(.secondary)
        } else if let t = lastSync {
            Text((strings["syncedAt"] ?? "checked {t}")
                    .replacingOccurrences(of: "{t}", with: t.formatted(date: .omitted, time: .shortened)))
                .font(.system(size: 10).monospacedDigit()).foregroundStyle(.secondary)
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
