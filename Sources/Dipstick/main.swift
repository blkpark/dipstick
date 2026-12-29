// Dipstick — menu bar readout of what your AI coding subscriptions have left.
//
// The app is deliberately thin: `dipstick --json` already knows how to read Codex
// rollout files, the Claude usage endpoint and agy's local RPC, so this process
// shells out to it rather than reimplementing three collectors in Swift. That
// keeps one source of truth and means the CLI, the web UI and the menu bar can
// never disagree about a number.

import AppKit
import SwiftUI
import UserNotifications

// MARK: - Snapshot decoded from `dipstick --json`

struct Snapshot: Decodable {
    let takenAt: String
    let main: String
    let subscriptions: [Subscription]
    let runningCodex: [Running]
    /// Optional so a snapshot from an older CLI still decodes.
    let mainMode: String?
    let barWindow: String?
    let nextLaunch: String?
    /// Rendered verbatim. The CLI already localises everything it prints, so the
    /// app borrows those strings instead of formatting its own -- otherwise a
    /// Korean reading ends up next to an English "resets in 1h 28m".
    let strings: [String: String]
    let lang: String?
    let langSetting: String?
}

struct Subscription: Decodable {
    let sub: String
    let key: String
    let account: String
    let isMain: Bool
    /// nil for other vendors, and from an older CLI.
    let codexActive: Bool?
    let selectable: Bool
    let reserve: Reserve?
    let windows: [Window]
    let note: String
    /// Optional so a snapshot from an older CLI still decodes.
    let credits: Credits?
    let login: Login?
    /// Why the figures are not current, when they are not.
    let problem: String?
    let brief: String?          // `note` without what `facts` says; nil from an older CLI
    let facts: [Fact]?
}

/// Resets held, credits, free tokens: a title with a value, figures or rows.
struct Fact: Decodable {
    struct Item: Decodable { let label: String, value: String }
    struct Row: Decodable { let title: String, about: String, when: String, soon: Bool, used: Bool? }
    let icon: String, title: String, value: String, about: String
    let items: [Item]
    let rows: [Row]
    let fold: Bool?         // rows show on a click
}

/// Sign-in state. `needed` means the figures are frozen until someone signs in.
struct Login: Decodable {
    let id: String
    let needed: Bool
    let daysLeft: Int?
    let command: String
}

struct Credits: Decodable {
    let enabled: Bool
    let text: String?
    let remaining: Double?
}

struct Reserve: Decodable {
    let state: String
    let text: String
}

struct Window: Decodable {
    let name: String
    let pool: String?
    let remaining: Double
    let state: String
    let why: String
    let pace: String?       // the same in everyday words
    let resetsAt: String?
    let resetsIn: String
    let imminent: Bool
    let binds: Bool
    let minutes: Double?
    /// Set when, at the present rate, the window empties before it resets.
    let runsOut: String?
}

struct Running: Decodable {
    let home: String
    let count: Int
}

// MARK: - Status bar rendering

func shortName(_ sub: String) -> String {
    sub.hasPrefix("Antigravity") ? "AGY" : String(sub.split(separator: " ").first ?? "?").uppercased()
}

/// 36411 -> "36k", 1250 -> "1.2k", 999 -> "999". Rounded down, so the bar never
/// shows more than is left.
func compactCount(_ v: Double) -> String {
    for (div, unit) in [(1e6, "M"), (1e3, "k")] where v >= div {
        let x = v / div
        return x < 10 ? String(format: "%.1f", (x * 10).rounded(.down) / 10) + unit
                      : "\(Int(x.rounded(.down)))" + unit
    }
    return "\(Int(v.rounded(.down)))"
}

/// One quota in the menu bar: a subscription, or one model family of it where
/// the families are metered apart (Antigravity).
struct Lane {
    let id: String              // for the user's own order and picks
    let title: String
    let state: String           // the worst of its windows, shown or not
    let credit: String?
    let windows: [Window]
}

func isTrouble(_ state: String) -> Bool { state == "LOW" || state == "BLOCKED" }

/// What the bar says about a subscription. `prefer` picks the window for quiet
/// times; once any window of a lane runs low, all of them show, whatever was
/// picked, and so do the credits that could stand in.
func lanes(_ sub: Subscription, prefer: String?, logo: Bool) -> [Lane] {
    var pools: [String?] = []
    for w in sub.windows where !pools.contains(w.pool) { pools.append(w.pool) }
    // The logo already names the vendor, so the title is the plan or the family.
    let plan = sub.sub.split(separator: " ").dropFirst().joined(separator: " ").uppercased()
    return pools.map { pool in
        // The plan's own window comes first; per-model caps of the same length
        // (Fable) stay in the panel.
        var ws: [Window] = []
        for w in sub.windows where w.pool == pool && !ws.contains(where: { $0.minutes == w.minutes }) { ws.append(w) }
        ws.sort { ($0.minutes ?? 0) < ($1.minutes ?? 0) }
        let bad = ws.contains { isTrouble($0.state) }
        var shown = ws
        if !bad, prefer != "both" {
            let want: Double? = prefer == "5h" ? 300 : prefer == "7d" ? 10080 : nil
            shown = [ws.first { $0.minutes == want && want != nil } ?? ws.min { $0.remaining < $1.remaining }].compactMap { $0 }
        }
        let family = pool.map {
            $0.replacingOccurrences(of: " 계열", with: "").replacingOccurrences(of: " models", with: "")
                .replacingOccurrences(of: " and ", with: "·").uppercased()
        }
        let own = family ?? plan
        let title = logo && !own.isEmpty ? own : [shortName(sub.sub), own].filter { !$0.isEmpty }.joined(separator: " ")
        let rank = ["BLOCKED", "LOW", "STALE", "TIGHT"]
        var credit: String?
        if bad, let c = sub.credits, c.enabled, let left = c.remaining, left >= 1 { credit = "+" + compactCount(left) }
        return Lane(id: sub.key + "/" + (family ?? ""), title: title, state: rank.first { r in ws.contains { $0.state == r } } ?? "GO", credit: credit, windows: shown)
    }
}

/// Every quota there is to show, in the user's order. The main subscription
/// leads whatever that order is: it is the one work goes to.
func barLanes(_ subs: [Subscription], prefer: String?) -> [(sub: Subscription, lane: Lane)] {
    let all = subs.flatMap { sub -> [(sub: Subscription, lane: Lane)] in
        let logo = Logos.glyph(sub.sub) != nil
        let own = lanes(sub, prefer: prefer, logo: logo)
        // Out of reach before the first reading: nothing to show but that.
        let none = Lane(id: sub.key + "/", title: shortName(sub.sub), state: "LOW", credit: nil, windows: [])
        return (own.isEmpty && sub.problem != nil ? [none] : own).map { (sub, $0) }
    }
    let placed = BarPrefs.arranged(all, by: "aiOrder") { $0.lane.id }
    return placed.filter { $0.sub.isMain } + placed.filter { !$0.sub.isMain }
}

/// "5h", "1w": short enough to sit beside every figure.
func spanLabel(_ minutes: Double?) -> String {
    guard let m = minutes, m > 0 else { return "" }
    return m == 10080 ? "1w" : m >= 1440 ? "\(Int(m / 1440))d" : "\(Int(m / 60))h"
}

/// A figure that has just changed: the number runs to its new value on a blue
/// plate, with the difference where its window's name was. Then all of it fades.
struct Moved {
    let from: Int, to: Int
    let start: Date
    static let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    static let run = 0.7, hold = 3.5, end = 4.2

    var age: Double { Date().timeIntervalSince(start) }
    /// Nothing moves while the plate just stands there.
    var idle: Bool { age > Self.run + 0.1 && age < Self.hold }
    var glow: CGFloat {
        if age >= Self.end { return 0 }
        if Self.still { return 1 }
        return CGFloat(min(1, age / 0.15, max(0, (Self.end - age) / (Self.end - Self.hold))))
    }
    var value: Int {
        if Self.still { return to }
        let t = min(1, age / Self.run)
        return from + Int((Double(to - from) * (1 - pow(1 - t, 3))).rounded())
    }
    var difference: String { (to < from ? "−" : "+") + String(abs(to - from)) }
}

func barKey(_ lane: Lane, _ w: Window) -> String { lane.id + "|" + w.name }

/// Per subscription its logo, then per quota two lines: the plan with a dot for
/// its state, and what is left of each window shown. The figures stay white or
/// black, because the wallpaper shows through the bar and coloured text drowns
/// in it; the one window that is short gets a filled plate instead.
func renderStatus(_ subs: [Subscription], pinned: Bool, prefer: String?, loginText: String,
                  appearance: NSAppearance?, moved: [String: Moved] = [:]) -> NSImage {
    let nameFont = NSFont.systemFont(ofSize: 8.5, weight: .medium)
    let unitFont = NSFont.systemFont(ofSize: 8.5, weight: .medium)
    let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .regular)
    let pinMark = NSImage(systemSymbolName: "pin.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 8, weight: .semibold).applying(.init(paletteColors: [.labelColor])))
    let warnMark = NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 8.5, weight: .semibold).applying(.init(paletteColors: [.systemOrange])))
    let height: CGFloat = 22, logoSize: CGFloat = 15, dot: CGFloat = 7.5, warnGap: CGFloat = 12, figureGap: CGFloat = 6
    let valueY = 2 - abs(valueFont.descender)

    struct Figure { let unit, value: NSAttributedString; let state: String; let width: CGFloat; var moved: Moved? = nil }
    struct Column { let title: NSAttributedString; let state: String; let old: Bool; let pin: NSImage?; let figures: [Figure]; let width: CGFloat }

    func figure(_ unit: String, _ value: String, _ state: String, old: Bool = false) -> Figure {
        let ink: NSColor = old ? .secondaryLabelColor : alarmPlate(state) == nil ? .labelColor : .white
        let u = NSAttributedString(string: unit, attributes: [.font: unitFont, .foregroundColor: ink])
        let v = NSAttributedString(string: value, attributes: [.font: valueFont, .foregroundColor: ink])
        return Figure(unit: u, value: v, state: state, width: (unit.isEmpty ? 0 : u.size().width + 2) + v.size().width)
    }

    var groups: [(sub: String, logo: NSImage?, columns: [Column])] = []
    let hidden = BarPrefs.hidden
    for (sub, lane) in barLanes(subs, prefer: prefer) where !hidden.contains(lane.id) {
        let signIn = sub.login?.needed == true, again = groups.last?.sub == sub.key
        // A frozen figure is worse than none: it reads as current. Once is enough.
        if signIn, groups.contains(where: { $0.sub == sub.key }) { continue }
        let title = NSAttributedString(string: lane.title + (lane.credit.map { "  " + $0 } ?? ""),
                                       attributes: [.font: nameFont, .foregroundColor: NSColor.labelColor, .kern: 0.5])
        // Pinned: this one pool takes every launch.
        let pin = pinned && sub.isMain && !again ? pinMark : nil
        // An old figure is marked and dimmed, and raises no alarm of its own.
        let old = signIn || sub.problem != nil || lane.windows.contains { $0.state == "STALE" }
        let figures = signIn ? [figure("", loginText, "LOW")]
            : lane.windows.isEmpty ? [figure("", "–", "STALE", old: true)]
            : lane.windows.map { w in
                var f = figure(spanLabel(w.minutes), "\(Int(w.remaining.rounded()))%", old ? "STALE" : w.state, old: old)
                if let m = moved[barKey(lane, w)], m.glow > 0 { f.moved = m }
                return f
            }
        let top = (old ? warnGap : dot) + title.size().width + (pin.map { $0.size.width + 3 } ?? 0)
        let bottom = figures.reduce(0) { $0 + $1.width } + figureGap * CGFloat(max(0, figures.count - 1))
        let column = Column(title: title, state: signIn ? "LOW" : lane.state, old: old, pin: pin, figures: figures, width: ceil(max(top, bottom)))
        // Families of one subscription share its logo while they stand together.
        if again { groups[groups.count - 1].columns.append(column) } else { groups.append((sub.key, Logos.glyph(sub.sub), [column])) }
    }
    guard !groups.isEmpty else {
        let empty = NSImage(size: NSSize(width: 46, height: height))
        empty.lockFocus()
        NSAttributedString(string: "dipstick", attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.labelColor.withAlphaComponent(0.7)])
            .draw(at: NSPoint(x: 0, y: 5))
        empty.unlockFocus()
        return empty
    }

    // One plate behind all of them, with the vendors' logos or else a mark: these
    // are AI quotas, not another row of system readings.
    let mark = groups.contains { $0.logo != nil } ? nil : NSImage(systemSymbolName: "sparkles", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10.5, weight: .regular).applying(.init(paletteColors: [.labelColor])))
    let edge: CGFloat = 7, groupGap: CGFloat = 11, laneGap: CGFloat = 9, logoGap: CGFloat = 5
    var total = edge * 2 + (mark.map { $0.size.width + 5 } ?? 0) + groupGap * CGFloat(groups.count - 1)
    for g in groups {
        total += (g.logo == nil ? 0 : logoSize + logoGap) + g.columns.reduce(0) { $0 + $1.width } + laneGap * CGFloat(g.columns.count - 1)
    }
    let image = NSImage(size: NSSize(width: ceil(total), height: height))
    let paint = {
        NSColor.labelColor.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: NSRect(origin: .zero, size: image.size), xRadius: 6, yRadius: 6).fill()
        var x = edge
        if let mark {
            mark.draw(in: NSRect(x: x, y: (height - mark.size.height) / 2, width: mark.size.width, height: mark.size.height))
            x += mark.size.width + 5
        }
        for (_, logo, columns) in groups {
            if let logo {
                logo.drawInk(.labelColor, in: NSRect(x: x, y: (height - logoSize) / 2, width: logoSize, height: logoSize))
                x += logoSize + logoGap
            }
            for column in columns {
                let size = column.title.size(), y = height - size.height
                let lead = column.old ? warnGap : dot
                if column.old, let w = warnMark {
                    w.draw(in: NSRect(x: x - 1, y: y + (size.height - w.size.height) / 2, width: w.size.width, height: w.size.height))
                } else {
                    colour(for: column.state).setFill()
                    NSBezierPath(ovalIn: NSRect(x: x, y: y + size.height / 2 - 2.5, width: 5, height: 5)).fill()
                }
                column.title.draw(at: NSPoint(x: x + lead, y: y))
                if let pin = column.pin {
                    pin.draw(in: NSRect(x: x + lead + size.width + 3, y: y + (size.height - pin.size.height) / 2,
                                        width: pin.size.width, height: pin.size.height))
                }
                var fx = x
                for f in column.figures {
                    if let plate = alarmPlate(f.state) {
                        plate.setFill()
                        NSBezierPath(roundedRect: NSRect(x: fx - 2.5, y: 0.5, width: f.width + 5, height: 12), xRadius: 3, yRadius: 3).fill()
                    }
                    var vx = fx
                    if let m = f.moved {
                        // Laid out for the final figure, so that nothing beside it shifts.
                        let ink: NSColor = m.glow > 0.4 || alarmPlate(f.state) != nil ? .white : .labelColor
                        let right = fx + f.width
                        let v = NSAttributedString(string: "\(m.value)%", attributes: [.font: valueFont, .foregroundColor: ink])
                        let d = NSAttributedString(string: m.glow > 0.4 ? m.difference : f.unit.string,
                                                   attributes: [.font: unitFont, .foregroundColor: ink])
                        let left = min(fx, right - v.size().width - 2 - d.size().width)
                        NSColor.systemBlue.withAlphaComponent(m.glow).setFill()
                        NSBezierPath(roundedRect: NSRect(x: left - 2.5, y: 0.5, width: right - left + 5, height: 12), xRadius: 3, yRadius: 3).fill()
                        d.draw(at: NSPoint(x: left, y: 2 - abs(unitFont.descender)))
                        v.draw(at: NSPoint(x: right - v.size().width, y: valueY))
                        fx += f.width + figureGap
                        continue
                    }
                    if f.unit.length > 0 {
                        f.unit.draw(at: NSPoint(x: fx, y: 2 - abs(unitFont.descender)))
                        vx += f.unit.size().width + 2
                    }
                    f.value.draw(at: NSPoint(x: vx, y: valueY))
                    fx += f.width + figureGap
                }
                x += column.width + laneGap
            }
            x += groupGap - laneGap
        }
    }
    image.lockFocus()
    if let appearance { appearance.performAsCurrentDrawingAppearance(paint) } else { paint() }
    image.unlockFocus()
    image.isTemplate = false
    return image
}

func colour(for state: String) -> NSColor {
    switch state {
    case "GO": return NSColor.systemGreen
    case "TIGHT": return NSColor.systemYellow
    case "LOW": return NSColor.systemOrange
    case "BLOCKED", "FULL": return NSColor.systemRed
    case "STALE": return NSColor.systemPurple
    default: return NSColor.secondaryLabelColor
    }
}

/// A panel hanging from a window that cannot be key cannot be key either, and
/// loses its first press.
final class Hook: NSPanel {
    override var canBecomeKey: Bool { true }
}

/// The panel opens without the app coming forward; its first press must count.
final class PanelHost<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

func inVendorOrder(_ subs: [Subscription]) -> [Subscription] {
    let vendors = ["Claude", "Codex", "Antigravity"]
    func rank(_ s: Subscription) -> Int { vendors.firstIndex { s.sub.hasPrefix($0) } ?? vendors.count }
    return subs.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
}

/// The window that actually constrains new work: the one `--json` marked as
/// binding, falling back to the lowest reading.
func bindingWindow(_ sub: Subscription) -> Window? {
    sub.windows.first(where: { $0.binds }) ?? sub.windows.min(by: { $0.remaining < $1.remaining })
}

// MARK: - Running the CLI

enum CLI {
    /// The app reads through the copy it carries, so dragging it into Applications
    /// is a whole installation and the two are never of different versions.
    static let path: String? = {
        let own = Bundle.main.resourceURL?.appendingPathComponent("dipstick").path
        return [own, installed].compactMap { $0 }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }()

    /// The command people and agents call. A GUI app does not inherit the shell
    /// PATH, so the usual places are probed directly.
    static let installed: String? = [
        "\(NSHomeDirectory())/.local/bin/dipstick",
        "/opt/homebrew/bin/dipstick",
        "/usr/local/bin/dipstick",
    ].first { FileManager.default.isExecutableFile(atPath: $0) }

    /// On a Mac without Apple's command line tools /usr/bin/python3 is a stub that
    /// opens an installer window every time it is run, so ask before running it.
    static var python: String? {
        if let known { return known }
        let ask = Process()
        ask.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
        ask.arguments = ["-p"]
        ask.standardOutput = FileHandle.nullDevice
        ask.standardError = FileHandle.nullDevice
        if (try? ask.run()) != nil {
            ask.waitUntilExit()
            if ask.terminationStatus == 0 { known = "/usr/bin/python3" }
        }
        known = known ?? ["/opt/homebrew/bin/python3", "/usr/local/bin/python3"].first { FileManager.default.isExecutableFile(atPath: $0) }
        return known
    }
    private static var known: String?

    @discardableResult
    static func run(_ args: [String]) -> Data? {
        guard let path, let python else { return nil }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: python)
        task.arguments = [path] + args
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()
        return task.terminationStatus == 0 ? data : nil
    }
}

// MARK: - App

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let popover: NSPopover = {
        let p = NSPopover()
        p.behavior = .transient          // click away to dismiss, like a menu
        p.animates = false
        return p
    }()
    /// The panel hangs from this instead of the status item, whose width changes
    /// as chips are moved or hidden and would drag the open panel along.
    private lazy var hook: NSWindow = {
        let w = Hook(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        w.isReleasedWhenClosed = false
        w.isOpaque = false
        w.backgroundColor = .clear
        w.ignoresMouseEvents = true
        w.level = .statusBar
        w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        w.contentView = NSView()
        return w
    }()
    private var closedAt = Date.distantPast
    private var repaintLater: Timer?
    private var settings: NSWindow?
    private var again = false
    private var timer: Timer?
    let system = SystemItems()
    var snapshot: Snapshot?
    let dashboard = Dashboard()
    let updater = Updater()
    // Sync visibility: a refresh used to happen with no trace, so there was no
    // telling whether the numbers were fresh or the app was quietly stuck.
    var refreshing = false
    var lastSync: Date?
    var lastSyncFailed = false
    // Alerts fire on state *transitions*, never on repeated polls: the map of
    // last-seen states is the debounce. Empty until the first snapshot lands,
    // so launching the app into an already-low pool stays quiet -- the alert is
    // for the moment things change, not for the standing situation.
    var lastStates: [String: String] = [:]
    var lastLogin: [String: String] = [:]
    var loginTimer: Timer?
    var signInUntil: Date?
    var signingInto: String?
    var alertsOn: Bool {
        get { UserDefaults.standard.object(forKey: "alerts") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "alerts") }
    }

    // `--snapshot <dir>`: render the status-bar image and the open panel to PNGs
    // and exit. The app can rasterise its own views without any screen-recording
    // or accessibility permission, which is exactly what a README screenshot
    // needs -- real pixels, real data, no TCC dialog.
    var snapshotDir: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--snapshot"), args.count > i + 1 else { return nil }
        return args[i + 1]
    }()

    func applicationDidFinishLaunching(_ note: Notification) {
        Unfolded.shared.onChange = { [weak self] in self?.repaint() }
        item.button?.target = self
        item.button?.action = #selector(togglePanel)
        if alertsOn {
            UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound]) { _, _ in }
        }
        UNUserNotificationCenter.current().delegate = self
        // Taking pictures is no second app: no items in the bar, one read only.
        guard snapshotDir == nil else {
            NSStatusBar.system.removeStatusItem(item)
            return refresh()
        }
        system.apply()
        refresh()
        updater.onChange = { [weak self] in self?.repaint() }
        updater.isQuiet = { [weak self] in
            guard let self else { return false }
            return !self.popover.isShown && self.settings?.isVisible != true && !self.dashboard.isOpen
                && self.system.monitor.watching == nil
        }
        updater.start()
        // Five minutes: the Claude endpoint rate-limits polling and the CLI caches
        // its response for the same interval, so anything faster only burns CPU.
        timer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    /// A setting the CLI keeps. A reading already under way was made without it.
    private func change(_ args: [String]) {
        CLI.run(args)
        if refreshing { again = true } else { refresh() }
    }

    @objc func refresh() {
        if refreshing { return }        // one in flight is enough
        refreshing = true
        repaint()
        // The status item dims while a sync runs -- visible even with the panel
        // closed, and it recovers on its own when the run finishes.
        item.button?.alphaValue = 0.5
        DispatchQueue.global(qos: .utility).async { [weak self] in
            // A README picture must not publish real usage: it reads example figures.
            let demo = self?.snapshotDir == nil ? nil : ProcessInfo.processInfo.environment["DIPSTICK_DEMO"]
            let data = demo.map { FileManager.default.contents(atPath: $0) } ?? CLI.run(["--json"])
            let snap = data.flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.refreshing = false
                self.lastSyncFailed = (snap == nil)
                if let snap {
                    self.notifyTransitions(snap)
                    self.notifyLogin(snap)
                    self.snapshot = snap    // a failed run keeps the last good numbers
                    self.lastSync = Date()
                    self.system.monitor.ko = snap.lang == "ko"
                    self.dashboard.update(title: self.dashboardTitle)
                }
                self.item.button?.alphaValue = 1
                self.repaint()
                if self.again {
                    self.again = false
                    self.refresh()
                }
                if let dir = self.snapshotDir {
                    if self.snapshot == nil { fputs("dipstick: no snapshot data\n", stderr); exit(1) }
                    self.saveSnapshots(to: dir)
                }
            }
        }
    }

    /// Compare the constraining window per subscription against last poll and
    /// post an alert only when the state crosses in or out of trouble. STALE is
    /// excluded on both sides: an aged reading changing is not news.
    private func notifyTransitions(_ snap: Snapshot) {
        let strings = snap.strings
        var seen: [String: String] = [:]
        for sub in snap.subscriptions {
            guard let win = bindingWindow(sub) else { continue }
            let state = win.state
            seen[sub.sub] = state
            guard alertsOn, let prev = lastStates[sub.sub],
                  prev != state, prev != "STALE", state != "STALE" else { continue }
            let bad = ["LOW", "BLOCKED"]
            var title: String?
            var bodyKey: String?
            if bad.contains(state) && !bad.contains(prev) {
                title = strings[state == "BLOCKED" ? "notifBlockedTitle" : "notifLowTitle"]
                bodyKey = "notifLowBody"
            } else if bad.contains(prev) && !bad.contains(state) {
                title = strings["notifRecoveredTitle"]
                bodyKey = "notifRecoveredBody"
            }
            guard let title, let bodyKey else { continue }
            let body = (strings[bodyKey] ?? "{sub} {win} {pct}%")
                .replacingOccurrences(of: "{sub}", with: sub.sub)
                .replacingOccurrences(of: "{win}", with: win.name)
                .replacingOccurrences(of: "{pct}", with: String(Int(win.remaining.rounded())))
                .replacingOccurrences(of: "{reset}", with: win.resetsIn)
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            // One identifier per subscription: a newer alert replaces a stale
            // one instead of stacking a history nobody asked for.
            let req = UNNotificationRequest(
                identifier: "dipstick-\(sub.sub)", content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req)
        }
        lastStates = seen
    }

    /// Alerts when a sign-in runs out, is about to, or has just been done --
    /// each once. While one is needed the app looks again every few seconds
    /// after the button, every minute otherwise, so finishing the sign-in
    /// anywhere (this button or a terminal) shows up without a manual refresh.
    private func notifyLogin(_ snap: Snapshot) {
        var waiting = false
        for sub in snap.subscriptions {
            guard let login = sub.login else { continue }
            let state = login.needed ? "needed" : login.daysLeft != nil ? "soon" : "ok"
            let prev = lastLogin[login.id]
            lastLogin[login.id] = state
            if login.needed { waiting = true }
            guard alertsOn, prev != state else { continue }
            let text: (String, String)?
            switch state {
            case "needed": text = ("loginNeeded", "notifLoginBody")
            case _ where prev == "needed": text = ("notifLoginDoneTitle", "notifLoginDoneBody")
            case "soon": text = ("notifLoginSoonTitle", "notifLoginSoonBody")
            default: text = nil
            }
            guard let text else { continue }
            let content = UNMutableNotificationContent()
            content.title = snap.strings[text.0] ?? sub.sub
            content.body = (snap.strings[text.1] ?? "{sub}")
                .replacingOccurrences(of: "{sub}", with: sub.sub)
                .replacingOccurrences(of: "{days}", with: String(login.daysLeft ?? 0))
            UNUserNotificationCenter.current().add(UNNotificationRequest(
                identifier: "dipstick-login-\(login.id)", content: content, trigger: nil))
        }
        if !waiting { signInUntil = nil }
        loginTimer?.invalidate()
        loginTimer = nil
        guard waiting, snapshotDir == nil else { return }
        let active = signInUntil.map { $0 > Date() } ?? false
        loginTimer = Timer.scheduledTimer(withTimeInterval: active ? 5 : 60, repeats: false) { [weak self] _ in
            self?.refresh()
        }
    }

    /// Runs the vendor's own sign-in in Terminal. The browser approval and any
    /// code are the user's to give; the app only opens the door and watches.
    func signIn(_ login: Login) {
        let script = FileManager.default.temporaryDirectory.appendingPathComponent("dipstick-login.command")
        let body = """
        #!/bin/zsh
        export PATH="$HOME/.local/bin:/opt/homebrew/bin:/usr/local/bin:$PATH"
        \(login.command) && printf '\\n✓ %s\\n' '\(snapshot?.strings["loginClose"] ?? "Signed in. You can close this window.")'
        """
        do {
            try body.write(to: script, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        } catch { return }
        NSWorkspace.shared.open(script)
        signInUntil = Date().addingTimeInterval(600)
        signingInto = login.id
        refresh()
    }

    private func repaint() {
        updateTitle()
        guard popover.isShown || settings?.isVisible == true else { return }
        guard !ChipRow.held else {
            repaintLater?.invalidate()
            repaintLater = .scheduledTimer(withTimeInterval: 0.3, repeats: false) { [weak self] _ in self?.repaint() }
            return
        }
        if settings?.isVisible == true { repaintSettings() }
        guard popover.isShown, let panel = popover.contentViewController?.view as? PanelHost<PanelView> else { return }
        if let snapshot { Changes.shared.look(snapshot.subscriptions) }
        panel.rootView = panelView()
        popover.contentSize = panel.fittingSize
    }

    /// Every subscription with a reading, always in the same place: Claude, Codex,
    /// Antigravity, then the rest.
    func orderedSubs(_ snap: Snapshot) -> [Subscription] {
        inVendorOrder(snap.subscriptions).filter { !$0.windows.isEmpty || $0.problem != nil }
    }

    private var figures: [String: Int] = [:]        // as last shown in the bar
    private var moved: [String: Moved] = [:]
    private var movedTimer: Timer?

    private func updateTitle() {
        guard let button = item.button else { return }
        guard let snap = snapshot else {
            button.image = nil
            button.title = "dipstick ?"
            // No tooltip: the panel says why. A status-item tooltip that is
            // rewritten while the bar refreshes can detach and drift across the
            // screen on recent macOS without the item ever being hovered.
            button.toolTip = nil
            return
        }
        let bar = snap.barWindow
        let ordered = orderedSubs(snap)
        noteChanges(ordered, prefer: bar)
        button.title = ""
        button.image = renderStatus(ordered, pinned: snap.mainMode == "pinned",
                                    prefer: bar, loginText: snap.strings["loginShort"] ?? "sign in",
                                    appearance: button.effectiveAppearance, moved: moved)
        button.toolTip = nil      // the click panel carries the detail; see above
    }

    private func noteChanges(_ subs: [Subscription], prefer: String?) {
        var now: [String: Int] = [:]
        for (_, lane) in barLanes(subs, prefer: prefer) {
            for w in lane.windows { now[barKey(lane, w)] = Int(w.remaining.rounded()) }
        }
        for (key, to) in now {
            if let from = figures[key], from != to { moved[key] = Moved(from: from, to: to, start: Date()) }
        }
        figures.merge(now) { $1 }
        guard !moved.isEmpty, movedTimer == nil else { return }
        // Some twenty redraws in all, and only when a figure has changed.
        movedTimer = .scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] timer in
            guard let self else { return timer.invalidate() }
            if !self.moved.isEmpty, self.moved.values.allSatisfy(\.idle) { return }
            self.moved = self.moved.filter { $0.value.age < Moved.end }
            if self.moved.isEmpty { timer.invalidate(); self.movedTimer = nil }
            self.updateTitle()
        }
    }

    // MARK: menu actions

    func openDashboard() {
        popover.performClose(nil)
        dashboard.open(title: dashboardTitle) { [weak self] in self?.refresh() }
    }

    private var dashboardTitle: String { "Dipstick " + (snapshot?.strings["openDashboard"] ?? "Dashboard") }

}

// MARK: - Snapshot rendering (`--snapshot <dir>`)

extension AppDelegate {
    /// Writes bar.png (the status-item image) and panel.png (the open panel) at
    /// 2x, both under the dark appearance so the pair composites into one hero
    /// image regardless of the machine's current theme.
    func saveSnapshots(to dir: String) {
        let dark = NSAppearance(named: .darkAqua)
        guard let raw = snapshot else { exit(1) }
        // A README screenshot is public: real account addresses are swapped for
        // example ones before anything is rendered.
        let stand = ["you@example.com", "work@example.com", "team@example.com"]
        var seen: [String: String] = [:]
        let snap = Snapshot(
            takenAt: raw.takenAt, main: raw.main,
            subscriptions: raw.subscriptions.map { s in
                let masked = seen[s.account] ?? stand[min(seen.count, stand.count - 1)]
                seen[s.account] = masked
                return Subscription(sub: s.sub, key: s.key, account: masked,
                                    isMain: s.isMain, codexActive: s.codexActive,
                                    selectable: s.selectable,
                                    reserve: s.reserve, windows: s.windows, note: s.note,
                                    credits: s.credits, login: s.login, problem: s.problem, brief: s.brief, facts: s.facts)
            },
            runningCodex: raw.runningCodex, mainMode: raw.mainMode,
            barWindow: raw.barWindow, nextLaunch: raw.nextLaunch, strings: raw.strings, lang: raw.lang, langSetting: raw.langSetting)
        snapshot = snap
        defer { snapshot = raw }
        try? FileManager.default.createDirectory(
            atPath: dir, withIntermediateDirectories: true)
        let out = URL(fileURLWithPath: dir)

        let barImage = renderStatus(orderedSubs(snap), pinned: snap.mainMode == "pinned",
                                    prefer: snap.barWindow, loginText: snap.strings["loginShort"] ?? "sign in",
                                    appearance: dark)
        writePNG(barImage, scale: 2, to: out.appendingPathComponent("bar.png"))

        // The panel view renders offscreen inside a borderless window: SwiftUI
        // needs a window to lay out, and the window supplies the 2x backing.
        let hosting = makePanel()
        let win = NSWindow(contentRect: NSRect(origin: NSPoint(x: -4000, y: -4000),
                                               size: hosting.frame.size),
                           styleMask: .borderless, backing: .buffered, defer: false)
        win.appearance = dark
        win.isOpaque = true
        win.backgroundColor = .windowBackgroundColor
        win.contentView = hosting
        win.orderBack(nil)
        hosting.layoutSubtreeIfNeeded()
        // One runloop beat so SwiftUI finishes its first layout pass.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
            guard let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) else { exit(1) }
            hosting.cacheDisplay(in: hosting.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?
                .write(to: out.appendingPathComponent("panel.png"))
            // DIPSTICK_WARMUP=300 fills the five-minute graphs before the picture.
            self.system.monitor.wanted = Set(Metric.allCases)
            self.system.monitor.start()
            let warmup = Double(ProcessInfo.processInfo.environment["DIPSTICK_WARMUP"] ?? "") ?? 0
            DispatchQueue.main.asyncAfter(deadline: .now() + warmup) { self.saveSystemSnapshots(to: out, win) }
        }
    }

    /// Each system panel in turn, given time for two looks at the counters.
    private func saveSystemSnapshots(to out: URL, _ win: NSWindow, _ rest: [Metric] = Metric.allCases) {
        guard let m = rest.first else { exit(0) }
        system.monitor.pinging = true
        system.monitor.wanted = Set(Metric.allCases)
        system.monitor.masked = true
        system.monitor.start()
        system.monitor.watching = m
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) {
            let mon = self.system.monitor
            self.writePNG(renderSystemStrip([.cpu, .gpu, .ram, .ssd], mon.now, appearance: win.appearance).0, scale: 2,
                          to: out.appendingPathComponent("bar-system.png"))
            if m == .cpu {
                var bad = mon.now
                bad.cpu = 98; bad.gpu = 86; bad.pressure = 2; bad.diskFree = 3; bad.diskTotal = 100
                self.writePNG(renderSystemStrip([.cpu, .gpu, .ram, .ssd], bad, appearance: win.appearance).0, scale: 2,
                              to: out.appendingPathComponent("bar-levels.png"))
            }
            let view = self.system.panel(m)
            win.setContentSize(view.frame.size)
            win.contentView = view
            view.layoutSubtreeIfNeeded()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                if let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?
                        .write(to: out.appendingPathComponent("system-\(m.rawValue).png"))
                }
                self.saveSystemSnapshots(to: out, win, Array(rest.dropFirst()))
            }
        }
    }

    private func writePNG(_ image: NSImage, scale: CGFloat, to url: URL) {
        let w = Int(image.size.width * scale), h = Int(image.size.height * scale)
        guard w > 0, h > 0, let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = image.size
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        image.draw(in: NSRect(origin: .zero, size: image.size))
        NSGraphicsContext.restoreGraphicsState()
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

// MARK: - Popover

/// Pressing "needs a new sign-in" starts that sign-in.
extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler done: @escaping () -> Void) {
        let id = response.notification.request.identifier
        DispatchQueue.main.async { [self] in
            if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
               let login = snapshot?.subscriptions.compactMap(\.login).first(where: { "dipstick-login-" + $0.id == id && $0.needed }) {
                signIn(login)
            }
            done()
        }
    }
}

extension AppDelegate {
    /// Apple's own installer; the first reading follows by itself once it is done.
    private func installTools() {
        _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/xcode-select"), arguments: ["--install"])
        Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] timer in
            guard CLI.python != nil else { return }
            timer.invalidate()
            self?.refresh()
        }
    }

    private func panelView() -> PanelView {
        PanelView(
            snapshot: snapshot,
            cliMissing: CLI.path == nil,
            toolsMissing: lastSyncFailed && CLI.python == nil,
            onTools: { [weak self] in self?.installTools() },
            refreshing: refreshing,
            lastSync: lastSync,
            lastSyncFailed: lastSyncFailed,
            onPick: { [weak self] key in
                self?.change(["--set-main", key])
            },
            onLogin: { [weak self] login in self?.signIn(login) },
            signingInto: signInUntil.map { $0 > Date() } == true ? signingInto : nil,
            onCodex: { [weak self] key in
                self?.change(["--set-codex", key])
            },
            onMode: { [weak self] mode in
                self?.change(["--main-mode", mode])
            },
            onCardOrder: { [weak self] keys in
                BarPrefs.save("cardOrder", keys)
                self?.repaint()
            },
            onDashboard: { [weak self] in self?.openDashboard() },
            onSettings: { [weak self] in self?.openSettings() },
            updater: updater,
            onRefresh: { [weak self] in self?.refresh() },
            onQuit: { NSApp.terminate(nil) })
    }

    private func settingsView() -> SettingsView {
        SettingsView(
            snapshot: snapshot,
            onLanguage: { [weak self] in self?.change(["--lang", $0]) },
            atLogin: LoginItem.on,
            onAtLogin: { [weak self] in
                LoginItem.on = $0
                self?.repaint()
            },
            alertsOn: alertsOn,
            onAlerts: { [weak self] on in
                guard let self else { return }
                self.alertsOn = on
                if on {
                    UNUserNotificationCenter.current()
                        .requestAuthorization(options: [.alert, .sound]) { _, _ in }
                }
                self.repaint()
            },
            onBarWindow: { [weak self] in self?.change(["--bar-window", $0]) },
            aiChips: snapshot.map { snap in
                let hidden = BarPrefs.hidden
                return barLanes(orderedSubs(snap), prefer: snap.barWindow).map {
                    Chip(id: $0.lane.id, title: $0.lane.title, icon: Logos.icon($0.sub.sub), on: !hidden.contains($0.lane.id))
                }
            } ?? [],
            onAI: { [weak self] id in
                BarPrefs.save("aiHidden", Array(BarPrefs.hidden.symmetricDifference([id])))
                self?.repaint()
            },
            onAIOrder: { [weak self] ids in
                BarPrefs.save("aiOrder", ids)
                self?.repaint()
            },
            systemChips: system.arranged.map { Chip(id: $0.rawValue, title: $0.label, on: system.shown.contains($0)) },
            onSystem: { [weak self] id in
                guard let self, let m = Metric(rawValue: id) else { return }
                self.system.shown.formSymmetricDifference([m])
                self.repaint()
            },
            onSystemOrder: { [weak self] ids in
                guard let self else { return }
                BarPrefs.save("systemOrder", ids)
                self.system.apply()
                self.repaint()
            },
            onReset: { [weak self] in
                guard let self else { return }
                ["aiOrder", "aiHidden", "systemOrder", "systemBar", "cardOrder"].forEach(UserDefaults.standard.removeObject)
                self.system.apply()
                self.repaint()
            },
            updater: updater)
    }

    func openSettings() {
        popover.performClose(nil)
        ChipRow.held = false
        let w = settings ?? {
            let w = AppWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.contentView = PanelHost(rootView: settingsView())
            settings = w
            repaintSettings()
            w.center()
            return w
        }()
        repaintSettings()
        NSApp.activate(ignoringOtherApps: true)
        w.makeKeyAndOrderFront(nil)
    }

    private func repaintSettings() {
        guard let w = settings, let host = w.contentView as? PanelHost<SettingsView> else { return }
        w.title = "Dipstick " + (snapshot?.strings["settings"] ?? "Settings")
        host.rootView = settingsView()
        let size = host.fittingSize
        guard w.contentLayoutRect.size != size else { return }
        let top = w.frame.maxY
        w.setContentSize(size)
        w.setFrameTopLeftPoint(NSPoint(x: w.frame.minX, y: top))      // grows downwards
    }

    func makePanel() -> NSView {
        let hosting = PanelHost(rootView: panelView())
        // NSHostingView does not size a popover for you: without this the panel
        // is clipped to the popover's default height.
        hosting.frame.size = hosting.fittingSize
        popover.contentSize = hosting.fittingSize
        return hosting
    }

    @objc func togglePanel() {
        if popover.isShown { return popover.performClose(nil) }
        // The press on the item has already dismissed the open panel.
        guard Date().timeIntervalSince(closedAt) > 0.4 else { return }
        ChipRow.held = false
        guard let button = item.button, let place = button.window?.frame, let view = hook.contentView else { return }
        popover.contentViewController = {
            let controller = NSViewController()
            if let snapshot { Changes.shared.look(snapshot.subscriptions) }
            controller.view = makePanel()
            return controller
        }()
        popover.delegate = self
        hook.setFrame(place, display: false)
        hook.makeKeyAndOrderFront(nil)
        popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        // Icons carry their names as tooltips, and this app is hardly ever the active one.
        popover.contentViewController?.view.window?.allowsToolTipsWhenApplicationIsInactive = true
        refresh()
    }

    func popoverDidClose(_ note: Notification) {
        closedAt = Date()
        hook.orderOut(nil)
        Changes.shared.forget()
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
