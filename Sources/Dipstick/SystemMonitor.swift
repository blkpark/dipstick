// Sampling, history and the menu bar items for the system gauges.

import AppKit
import Network
import SwiftUI

enum Metric: String, CaseIterable, Identifiable {
    case cpu, gpu, gmem, ram, ssd, net, bat
    var id: String { rawValue }
    var label: String { rawValue.uppercased() }
    static let barDefault: Set<Metric> = [.cpu, .ram, .ssd, .net]
}

/// Every three seconds for five minutes, then one average per minute for a day.
/// In memory only: a restart starts the graphs over.
struct History {
    static let live = 100, day = 1440
    private(set) var recent: [Rates] = []
    private(set) var minutes: [Rates] = []
    private var sum = Rates(), n = 0.0

    mutating func add(_ v: Rates) {
        recent.append(v)
        if recent.count > Self.live { recent.removeFirst() }
        sum.a += v.a; sum.b += v.b; n += 1
        if n == 20 {
            minutes.append(Rates(a: sum.a / n, b: sum.b / n))
            if minutes.count > Self.day { minutes.removeFirst() }
            sum = Rates(); n = 0
        }
    }
}

enum Span {
    case live, hour, day
    var slots: Int { self == .live ? History.live : self == .hour ? 60 : History.day }
}

struct ProcessRow: Identifiable {
    let id: Int
    let name: String
    var values: [String]
}

/// Reachability of the wider internet, timed by a TCP handshake to a fixed
/// address. No data is sent; the connection is closed as soon as it opens.
final class Pinger {
    static let host = "1.1.1.1"
    private let queue = DispatchQueue(label: "dipstick.ping")

    func ping(_ done: @escaping (Double?) -> Void) {
        let c = NWConnection(host: NWEndpoint.Host(Self.host), port: 443, using: .tcp)
        let start = DispatchTime.now()
        var open = true
        func finish(_ ms: Double?) {
            guard open else { return }
            open = false
            c.cancel()
            DispatchQueue.main.async { done(ms) }
        }
        c.stateUpdateHandler = { state in
            switch state {
            case .ready: finish(Double(DispatchTime.now().uptimeNanoseconds - start.uptimeNanoseconds) / 1e6)
            case .failed: finish(nil)
            default: break           // .waiting may still recover inside the deadline
            }
        }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 3) { finish(nil) }
    }
}

final class SystemMonitor: ObservableObject {
    @Published private(set) var now = SystemReading()
    @Published private(set) var history: [Metric: History] = [:]
    @Published private(set) var top: [ProcessRow] = []
    @Published private(set) var pings: [Double?] = []        // newest last, one per thirty seconds
    @Published private(set) var temperature: Double?
    @Published private(set) var clock = Clock()
    @Published private(set) var link = Link()
    @Published private(set) var publicIP: String?
    @Published var span: Span = .live
    var ko = false
    var masked = false                // a picture meant for sharing: no addresses, no process names
    var onSample: (() -> Void)?

    /// The open panel, if any. What is costly to read is read only for it.
    var watching: Metric? {
        didSet {
            guard watching != oldValue else { return }
            top = []; previous = [:]; temperature = nil
            guard let m = watching else { return }
            if m == .net {
                link = Link.current(); lookUpAddress()
                if !pinging { pings = []; ping() }     // an old record would have holes in it
            }
            sample()
            loadDetail()
        }
    }
    var wanted: Set<Metric> = []     // the items in the bar
    var pinging = false               // only while the network item is in use

    static let cells = 90
    private let reader = SystemReader(), pinger = Pinger()
    private lazy var thermometer = Thermometer()
    private lazy var clocks = ClockReader()
    private let work = DispatchQueue(label: "dipstick.system", qos: .utility)
    private var timer: Timer?, beat = 0, loading = false, sampling = false
    private var previous: [String: (at: TimeInterval, v: Rates)] = [:]
    private var addressAt = Date.distantPast

    func start() {
        guard timer == nil else { return }
        sample()
        let t = Timer(timeInterval: 3, repeats: true) { [weak self] _ in self?.sample() }
        t.tolerance = 1                 // lets the system batch wake-ups
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    func stop() { timer?.invalidate(); timer = nil }

    private func ping() {
        pinger.ping { [weak self] ms in
            guard let self else { return }
            self.pings.append(ms)
            if self.pings.count > Self.cells { self.pings.removeFirst() }
        }
    }

    /// Off the main thread: on a loaded machine the registry can take its time,
    /// and the menu bar must not wait for it.
    private func sample() {
        beat += 1
        if (pinging || watching == .net) && beat % 10 == 1 { ping() }
        guard !sampling else { return }
        sampling = true
        let want = wanted, open = watching
        work.async { [weak self] in
            guard let self else { return }
            let r = self.reader.read(want, open: open)
            DispatchQueue.main.async { self.sampling = false; self.take(r, SystemReader.covers(want, open: open)) }
        }
        if watching != nil { loadDetail() }
    }

    private func take(_ r: SystemReading, _ read: Set<Metric>) {
        for m in Metric.allCases {
            // Not read is not zero, and a graph with holes would lie about time.
            guard read.contains(m) else { history[m] = nil; continue }
            let v: Rates?
            switch m {
            case .cpu: v = r.cpu.map { _ in Rates(a: r.system, b: r.user) }
            case .gpu: v = r.gpu.map { Rates(a: $0) }
            case .gmem: v = r.gpuMemUsed.map { Rates(a: $0) }
            case .ram: v = Rates(a: r.mem)
            case .ssd: v = Rates(a: r.disk.b, b: r.disk.a)      // out over in, as the network graph
            case .net: v = r.net
            case .bat: v = r.battery.map { Rates(a: $0) }
            }
            if let v { history[m, default: History()].add(v) }
        }
        now = r
        onSample?()
    }

    var latency: Double? { pings.last ?? nil }
    var jitter: Double? {
        let v = pings.suffix(10).compactMap { $0 }
        guard v.count > 1 else { return nil }
        return zip(v.dropFirst(), v).map { abs($0 - $1) }.reduce(0, +) / Double(v.count - 1)
    }

    // MARK: detail for the open panel

    private func loadDetail() {
        guard !loading, let m = watching else { return }
        loading = true
        work.async { [weak self] in
            guard let self else { return }
            var temp: Double?, clock = Clock(), rows: [ProcessRow] = []
            switch m {
            case .cpu: temp = self.thermometer.cpu; clock = self.clocks.read(); rows = self.topCPU()
            case .ssd: temp = self.thermometer.disk; rows = self.topDisk()
            case .ram: rows = self.topMemory()
            case .net: rows = self.topNetwork()
            case .gpu, .gmem: temp = self.thermometer.gpu
            case .bat: temp = self.thermometer.battery
            }
            DispatchQueue.main.async {
                self.loading = false
                guard self.watching == m else { return self.loadDetail() }
                self.temperature = temp
                if m == .cpu, clock.performance != nil || clock.efficiency != nil { self.clock = clock }
                if !rows.isEmpty { self.top = rows }
            }
        }
    }

    private static func run(_ path: String, _ args: [String]) -> [Substring] {
        let task = Process(), pipe = Pipe()
        task.executableURL = URL(fileURLWithPath: path)
        task.arguments = args
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return [] }
        let out = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()
        return out.split(separator: "\n")
    }

    private func topCPU() -> [ProcessRow] {
        Self.run("/bin/ps", ["-Aceo", "pid=,pcpu=,comm=", "-r"]).prefix(8).compactMap { line in
            let f = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard f.count == 3, let pid = Int(f[0]), let cpu = Double(f[1]) else { return nil }
            return ProcessRow(id: pid, name: f[2].trimmingCharacters(in: .whitespaces), values: [String(format: "%.1f%%", cpu)])
        }
    }

    /// Footprint and disk bytes of every process this user may inspect.
    private func usage() -> [(pid: pid_t, info: rusage_info_v4)] {
        var pids = [pid_t](repeating: 0, count: 8192)
        let n = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        return pids.prefix(Int(max(0, n))).compactMap { pid in
            var info = rusage_info_v4()
            let ok = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
            }
            return ok == 0 ? (pid, info) : nil
        }
    }

    private func name(_ pid: pid_t) -> String {
        var buf = [CChar](repeating: 0, count: 256)
        proc_name(pid, &buf, 256)
        return String(cString: buf)
    }

    private func topMemory() -> [ProcessRow] {
        usage().sorted { $0.info.ri_phys_footprint > $1.info.ri_phys_footprint }.prefix(8).map {
            ProcessRow(id: Int($0.pid), name: name($0.pid), values: [bytes(Double($0.info.ri_phys_footprint), 1024)])
        }
    }

    /// Turns running totals into rates against the previous look.
    private func rates(_ totals: [(key: String, v: Rates)]) -> [(key: String, v: Rates)] {
        let t = ProcessInfo.processInfo.systemUptime
        let before = DispatchQueue.main.sync { previous }
        var next: [String: (at: TimeInterval, v: Rates)] = [:]
        let out = totals.compactMap { k, v -> (key: String, v: Rates)? in
            next[k] = (t, v)
            guard let p = before[k], t > p.at, v.a >= p.v.a, v.b >= p.v.b else { return nil }
            return (k, Rates(a: (v.a - p.v.a) / (t - p.at), b: (v.b - p.v.b) / (t - p.at)))
        }
        DispatchQueue.main.sync { previous = next }
        return out.sorted { $0.v.a + $0.v.b > $1.v.a + $1.v.b }.filter { $0.v.a + $0.v.b >= 1 }
    }

    private func topDisk() -> [ProcessRow] {
        rates(usage().map { (String($0.pid), Rates(a: Double($0.info.ri_diskio_bytesread), b: Double($0.info.ri_diskio_byteswritten))) })
            .prefix(8).map { ProcessRow(id: Int($0.key) ?? 0, name: name(pid_t($0.key) ?? 0), values: [rate($0.v.a), rate($0.v.b)]) }
    }

    private func topNetwork() -> [ProcessRow] {
        // "name.pid,bytes_in,bytes_out," per process, totals since it started.
        let totals = Self.run("/usr/bin/nettop", ["-P", "-L", "1", "-x", "-n", "-J", "bytes_in,bytes_out"]).compactMap { line -> (key: String, v: Rates)? in
            let f = line.split(separator: ",", omittingEmptySubsequences: false)
            guard f.count >= 3, f[0].contains("."), let i = Double(f[1]), let o = Double(f[2]) else { return nil }
            return (String(f[0]), Rates(a: i, b: o))
        }
        return rates(totals).prefix(8).map { k, v in
            let dot = k.lastIndex(of: ".") ?? k.endIndex
            return ProcessRow(id: Int(k[dot...].dropFirst()) ?? 0, name: String(k[..<dot]), values: [rate(v.a), rate(v.b)])
        }
    }

    /// The address the internet sees, asked of the host the latency check already
    /// talks to. Only when the network panel opens, at most every ten minutes.
    private func lookUpAddress() {
        guard Date().timeIntervalSince(addressAt) > 600 || publicIP == nil,
              let url = URL(string: "https://\(Pinger.host)/cdn-cgi/trace") else { return }
        addressAt = Date()
        URLSession.shared.dataTask(with: URLRequest(url: url, timeoutInterval: 6)) { [weak self] data, _, _ in
            let f = String(decoding: data ?? Data(), as: UTF8.self).split(separator: "\n").reduce(into: [String: String]()) {
                let kv = $1.split(separator: "=", maxSplits: 1)
                if kv.count == 2 { $0[String(kv[0])] = String(kv[1]) }
            }
            guard let ip = f["ip"] else { return }
            let flag = (f["loc"] ?? "").unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }.map(String.init).joined()
            DispatchQueue.main.async { self?.publicIP = ip + (flag.isEmpty ? "" : " " + flag) }
        }.resume()
    }
}

// MARK: - Formatting

func bytes(_ v: Double, _ base: Double = 1000) -> String {
    var x = v, i = 0
    let units = ["B", "KB", "MB", "GB", "TB"]
    while x >= base, i < units.count - 1 { x /= base; i += 1 }
    return String(format: i < 2 || x >= 100 ? "%.0f " : i > 2 && x < 10 ? "%.2f " : "%.1f ", x) + units[i]
}

func rate(_ v: Double) -> String { v < 1000 ? "\(v < 1 ? 0 : 1) KB/s" : bytes(v) + "/s" }

/// GO/LOW/BLOCKED, in the quota readout's vocabulary so the colours mean the
/// same thing. CPU and GPU never alarm: a busy build is not a problem.
func systemState(_ m: Metric, _ r: SystemReading) -> String {
    switch m {
    case .gmem:
        let v = r.gpuMemUsed ?? 0
        return v >= 95 ? "BLOCKED" : v >= 85 ? "LOW" : "GO"
    case .ram: return r.pressure >= 4 ? "BLOCKED" : r.pressure >= 2 ? "LOW" : "GO"
    case .ssd: return r.diskUsed >= 95 ? "BLOCKED" : r.diskUsed >= 90 ? "LOW" : "GO"
    case .bat:
        guard let b = r.battery, !r.charging else { return "GO" }
        return b <= 10 ? "BLOCKED" : b <= 20 ? "LOW" : "GO"
    default: return "GO"
    }
}

/// How full a gauge is, as a colour: green, yellow from 80%, red from 95%. Fuller
/// than is healthy (LOW, BLOCKED) overrides it -- that is trouble, this is not.
func systemLevel(_ m: Metric, _ r: SystemReading) -> String {
    let state = systemState(m, r)
    guard state == "GO", m != .bat, let v = systemPercent(m, r) else { return state }
    return v >= 95 ? "FULL" : v >= 80 ? "TIGHT" : "GO"
}

/// Trouble, or a gauge at its limit, fills the whole gauge or column behind its
/// text: over a wallpaper a coloured sliver or figure alone goes unseen.
func alarmPlate(_ state: String) -> NSColor? {
    state == "BLOCKED" || state == "FULL" ? NSColor(srgbRed: 0.85, green: 0.15, blue: 0.15, alpha: 1)
        : state == "LOW" ? NSColor(srgbRed: 0.80, green: 0.38, blue: 0.0, alpha: 1) : nil
}

func systemPercent(_ m: Metric, _ r: SystemReading) -> Double? {
    switch m {
    case .cpu: return r.cpu
    case .gpu: return r.gpu
    case .gmem: return r.gpuMemUsed
    case .ram: return r.mem
    case .ssd: return r.diskUsed
    case .bat: return r.battery
    case .net: return nil
    }
}

// MARK: - Menu bar

/// What an item says. The picture is redrawn only when this changes.
func systemText(_ m: Metric, _ r: SystemReading) -> [String] {
    m == .net ? [rate(r.net.a), rate(r.net.b)] : [systemPercent(m, r).map { "\(Int($0.rounded()))%" } ?? "–", systemLevel(m, r)]
}

/// A level that fills with use, beside a small figure: unlike the quota columns,
/// which count what is left. The width is that of the widest possible text, so
/// an item does not push its neighbours at every sample.
func renderSystem(_ m: Metric, _ r: SystemReading, appearance: NSAppearance?) -> NSImage {
    let nameFont = NSFont.systemFont(ofSize: 9, weight: .semibold)
    let valueFont = NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular)
    let netFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .regular)
    let height: CGFloat = 22
    func text(_ s: String, _ f: NSFont, _ c: NSColor = .labelColor, kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .kern: kern])
    }
    let level = systemLevel(m, r), ink: NSColor = alarmPlate(level) == nil ? .labelColor : .white
    let name = text(m.label, nameFont, ink, kern: 0.3)
    let bar: CGFloat = 5, gap: CGFloat = 3
    let width = m == .net ? text("↑ 888 MB/s", netFont).size().width
        : bar + gap + max(name.size().width, text("100%", valueFont).size().width)
    let image = NSImage(size: NSSize(width: ceil(width), height: height))
    let paint = {
        if m == .net {
            for (arrow, v, y) in [("↑", r.net.a, CGFloat(11)), ("↓", r.net.b, CGFloat(0.5))] {
                text(arrow, netFont).draw(at: NSPoint(x: 0, y: y))
                let s = text(rate(v), netFont)
                s.draw(at: NSPoint(x: width - s.size().width, y: y))
            }
            return
        }
        let percent = systemPercent(m, r)
        let track = NSRect(x: 0, y: 2, width: bar, height: 18)
        let shape = NSBezierPath(roundedRect: track, xRadius: bar / 2, yRadius: bar / 2)
        ink.withAlphaComponent(0.28).setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        (alarmPlate(level) == nil ? colour(for: level) : .white).setFill()
        NSRect(x: 0, y: 2, width: bar, height: 18 * min(100, max(0, percent ?? 0)) / 100).fill()
        NSGraphicsContext.restoreGraphicsState()
        name.draw(at: NSPoint(x: bar + gap, y: 11))
        text(percent.map { "\(Int($0.rounded()))%" } ?? "–", valueFont, ink).draw(at: NSPoint(x: bar + gap, y: -1))
    }
    image.lockFocus()
    if let appearance { appearance.performAsCurrentDrawingAppearance(paint) } else { paint() }
    image.unlockFocus()
    return image
}

/// The gauges side by side in one strip, and where each one sits. One
/// item, not one per gauge: macOS lets other apps' icons in between items.
func renderSystemStrip(_ metrics: [Metric], _ r: SystemReading, appearance: NSAppearance?, glow: [Metric: CGFloat] = [:]) -> (NSImage, [(Metric, NSRect)]) {
    let parts = metrics.map { ($0, renderSystem($0, r, appearance: appearance)) }
    let pad: CGFloat = 4, gap: CGFloat = 9, height: CGFloat = 22
    var x = pad, spots: [(Metric, NSRect)] = []
    for (m, image) in parts {
        spots.append((m, NSRect(x: x, y: 0, width: image.size.width, height: height)))
        x += image.size.width + gap
    }
    let strip = NSImage(size: NSSize(width: max(1, x - gap + pad), height: height))
    let paint = {
        for ((m, image), spot) in zip(parts, spots) {
            if let plate = alarmPlate(systemLevel(m, r)) {
                plate.setFill()
                NSBezierPath(roundedRect: spot.1.insetBy(dx: -4, dy: 1), xRadius: 4, yRadius: 4).fill()
            }
            if let g = glow[m], g > 0 {
                let full = alarmPlate(systemLevel(m, r)) != nil
                (full ? NSColor.white : colour(for: systemLevel(m, r))).withAlphaComponent(g * 0.55).setFill()
                NSBezierPath(roundedRect: spot.1.insetBy(dx: -4, dy: 1), xRadius: 4, yRadius: 4).fill()
            }
            image.draw(in: spot.1)
        }
    }
    strip.lockFocus()
    if let appearance { appearance.performAsCurrentDrawingAppearance(paint) } else { paint() }
    strip.unlockFocus()
    return (strip, spots)
}

/// The one status item for this Mac. Each gauge in it opens its own panel.
final class SystemItems: NSObject, NSPopoverDelegate {
    let monitor = SystemMonitor()
    private var item: NSStatusItem?
    private var spots: [(Metric, NSRect)] = []
    private var drawn: [String] = []
    private var last: Metric?
    private var closed: (m: Metric, at: Date)?
    private lazy var popover: NSPopover = {
        let p = NSPopover()
        p.behavior = .transient
        p.animates = false
        p.delegate = self
        return p
    }()

    var shown: Set<Metric> {
        get {
            BarPrefs.list("systemBar").map { Set($0.compactMap(Metric.init)) } ?? Metric.barDefault
        }
        set { UserDefaults.standard.set(newValue.map(\.rawValue), forKey: "systemBar"); apply() }
    }
    var arranged: [Metric] { BarPrefs.arranged(Metric.allCases, by: "systemOrder") { $0.rawValue } }
    private var ordered: [Metric] { arranged.filter(shown.contains) }
    /// The panel leads everywhere, whatever the bar shows.
    private var tabs: [Metric] { arranged.filter { $0 != .bat || SystemReader.hasBattery } }

    func apply() {
        let want = shown
        if want.isEmpty { popover.performClose(nil) }
        if want.isEmpty, let old = item {
            NSStatusBar.system.removeStatusItem(old)
            item = nil
        } else if !want.isEmpty, item == nil {
            let new = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
            new.autosaveName = "dipstick-mac"
            new.button?.target = self
            new.button?.action = #selector(toggle(_:))
            item = new
        }
        drawn = []
        monitor.wanted = want
        monitor.pinging = want.contains(.net)
        monitor.onSample = { [weak self] in self?.paint() }
        if want.isEmpty { monitor.stop() } else { monitor.start(); paint() }
    }

    override init() {
        super.init()
        // Nobody reads a dark screen.
        let c = NSWorkspace.shared.notificationCenter
        c.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
            self?.monitor.stop()
        }
        c.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.item != nil else { return }
            self.monitor.start()
        }
    }

    private var levels: [Metric: Int] = [:]
    private var pulses: [Metric: Date] = [:]
    private var pulseTimer: Timer?

    /// A gauge that has just turned yellow or red blinks twice. Its figure moves
    /// every other second, so the figure alone is nothing to blink about.
    private func noteLevels() {
        guard !Moved.still else { return }
        let rank = ["GO": 0, "TIGHT": 1, "LOW": 2, "FULL": 3, "BLOCKED": 3]
        for m in ordered {
            let now = rank[systemLevel(m, monitor.now)] ?? 0
            defer { levels[m] = now }
            // One that hovers at the line says so once a minute.
            if let before = levels[m], now > before, pulses[m].map({ -$0.timeIntervalSinceNow > 60 }) ?? true { pulses[m] = Date() }
        }
        guard pulseTimer == nil, pulses.values.contains(where: { -$0.timeIntervalSinceNow < 1.6 }) else { return }
        pulseTimer = .scheduledTimer(withTimeInterval: 1.0 / 24, repeats: true) { [weak self] timer in
            guard let self, let button = self.item?.button else { return timer.invalidate() }
            let glow = self.pulses.compactMapValues { at -> CGFloat? in
                let t = -at.timeIntervalSinceNow
                return t < 1.6 ? CGFloat((1 - cos(t / 0.8 * 2 * .pi)) / 2) : nil
            }
            button.image = renderSystemStrip(self.ordered, self.monitor.now, appearance: button.effectiveAppearance, glow: glow).0
            if glow.isEmpty { timer.invalidate(); self.pulseTimer = nil }
        }
    }

    private func paint() {
        guard let button = item?.button else { return }
        noteLevels()
        let texts = ordered.map { [$0.label] + systemText($0, monitor.now) }
        let now = texts.flatMap { $0 } + [button.effectiveAppearance.name.rawValue]
        guard drawn != now else { return }
        drawn = now
        let (image, at) = renderSystemStrip(ordered, monitor.now, appearance: button.effectiveAppearance)
        button.image = image
        spots = at
        button.setAccessibilityLabel(texts.map { $0.prefix(2).joined(separator: " ") }.joined(separator: ", "))
    }

    func panel(_ m: Metric) -> NSView {
        let hosting = NSHostingView(rootView: SystemPanel(monitor: monitor, metric: m, tabs: tabs) { _ in })
        hosting.frame.size = hosting.fittingSize
        return hosting
    }

    /// The image is centred in the button; its spots are in image coordinates.
    private func inset(_ button: NSButton) -> CGFloat { (button.bounds.width - (button.image?.size.width ?? 0)) / 2 }

    @objc private func toggle(_ sender: NSStatusBarButton) {
        var m = last.flatMap { shown.contains($0) ? $0 : nil } ?? ordered.first     // keyboard and VoiceOver have no place
        // The event itself always says the middle of the item; the pointer does not.
        if let w = sender.window {
            let at = sender.convert(w.convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)
            if sender.bounds.insetBy(dx: -2, dy: -6).contains(at) {
                let x = at.x - inset(sender)
                m = spots.min { abs($0.1.midX - x) < abs($1.1.midX - x) }?.0 ?? m
            }
        }
        guard let m else { return }
        // The press may already have dismissed the panel, as any click outside does.
        let justClosed = closed.map { $0.m == m && Date().timeIntervalSince($0.at) < 0.6 } ?? false
        if popover.isShown && monitor.watching == m { popover.performClose(nil) } else if !justClosed { open(m) }
    }

    private func open(_ m: Metric) {
        // A gauge that is not in the bar opens where the panel already is.
        let home = shown.contains(m) ? m : last.flatMap { shown.contains($0) ? $0 : nil } ?? ordered.first
        guard let button = item?.button, let spot = spots.first(where: { $0.0 == home })?.1 else { return }
        last = home
        monitor.watching = m
        let view = SystemPanel(monitor: monitor, metric: m, tabs: tabs) { [weak self] in self?.open($0) }
        // A sliver at the button's edge, not the gauge itself: macOS reports every
        // press at the item's middle, and one inside the anchor only dismisses.
        let edge = button.isFlipped ? button.bounds.maxY - 1 : 0
        let anchor = NSRect(x: inset(button) + spot.midX, y: edge, width: 1, height: 1)
        if popover.isShown, let c = popover.contentViewController as? NSHostingController<SystemPanel> {
            c.rootView = view                         // another tab: same panel, so it can move there
            popover.positioningRect = anchor
            return
        }
        let c = NSHostingController(rootView: view)
        c.sizingOptions = .preferredContentSize       // the process list arrives a moment later
        popover.contentViewController = c
        popover.show(relativeTo: anchor, of: button, preferredEdge: .minY)
        c.view.window?.makeKey()
    }

    func popoverDidClose(_ note: Notification) {
        guard !popover.isShown else { return }
        if let m = monitor.watching { closed = (m, Date()) }
        monitor.watching = nil
        popover.contentViewController = nil      // a closed panel must not keep redrawing
    }
}
