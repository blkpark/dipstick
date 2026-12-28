// The panel behind each system gauge.

import AppKit
import SwiftUI

/// Newest at the right edge; a young history fills from the right instead of
/// stretching, so the time scale never lies.
struct Graph: View {
    enum Kind { case stacked, mirrored }       // parts of 100%, or two rates about the middle
    let points: [Rates]
    let slots: Int
    let kind: Kind
    let tint: Color

    /// One scale for both halves, never under 100 KB/s: idle chatter looks idle.
    private var peak: Double { max(100_000, points.suffix(slots).map { max($0.a, $0.b) }.max() ?? 0) }

    var body: some View {
        Canvas { ctx, size in
            let pts = Array(points.suffix(slots))
            guard pts.count > 1 else { return }
            let step = size.width / CGFloat(slots - 1)
            let x0 = size.width - step * CGFloat(pts.count - 1)
            func area(_ get: (Rates) -> Double, top: Double, base: CGFloat, span: CGFloat, _ c: Color) {
                var line = Path()
                for (i, p) in pts.enumerated() {
                    let at = CGPoint(x: x0 + step * CGFloat(i), y: base - span * CGFloat(min(1, get(p) / top)))
                    if i == 0 { line.move(to: at) } else { line.addLine(to: at) }
                }
                var fill = line
                fill.addLine(to: CGPoint(x: size.width, y: base))
                fill.addLine(to: CGPoint(x: x0, y: base))
                fill.closeSubpath()
                ctx.fill(fill, with: .linearGradient(Gradient(colors: [c.opacity(0.35), c.opacity(0.04)]),
                                                    startPoint: CGPoint(x: 0, y: base - span), endPoint: CGPoint(x: 0, y: base)))
                ctx.stroke(line, with: .color(c), lineWidth: 1.4)
            }
            if kind == .mirrored {
                let mid = size.height / 2
                area(\.a, top: peak, base: mid, span: mid - 1, .dsWarm)
                area(\.b, top: peak, base: mid, span: -(mid - 1), tint)
            } else {
                area({ $0.a + $0.b }, top: 100, base: size.height, span: size.height - 1, tint)
                if pts.contains(where: { $0.b > 0 }) { area(\.a, top: 100, base: size.height, span: size.height - 1, .dsWarm) }
            }
        }
        .frame(height: kind == .mirrored ? 78 : 66)
        .background(alignment: kind == .mirrored ? .center : .bottom) {
            Rectangle().fill(Color.secondary.opacity(0.3)).frame(height: 1)
        }
        .background { grid }
        .overlay(alignment: .topLeading) {
            if kind == .mirrored { Text(rate(peak)).font(.system(size: 9)).foregroundStyle(.secondary).padding(4) }
        }
        .accessibilityHidden(true)
    }

    /// Chart paper: quarters of the scale by tenths of the time.
    private var grid: some View {
        Canvas { ctx, size in
            var p = Path()
            for i in 0...10 { let x = size.width * CGFloat(i) / 10; p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)) }
            for i in 0...4 { let y = size.height * CGFloat(i) / 4; p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
            ctx.stroke(p, with: .color(.secondary.opacity(0.16)), lineWidth: 0.5)
        }
    }
}

/// The dipstick itself: a notched level, filled part by part.
struct Level: View {
    let parts: [(Double, Color)]
    private let notches = 40

    private func colour(_ i: Int) -> Color {
        let at = (Double(i) + 0.5) / Double(notches) * 100
        var end = 0.0
        for p in parts {
            end += p.0
            if at < end { return p.1 }
        }
        return Color.secondary.opacity(0.2)
    }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<notches, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(colour(i))
                    .frame(height: i % 10 == 0 ? 16 : 11)
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}

extension Color {
    static let dsWarm = Color.orange, dsThird = Color.indigo
}

struct SystemPanel: View {
    @ObservedObject var monitor: SystemMonitor
    let metric: Metric
    let tabs: [Metric]
    let onSelect: (Metric) -> Void
    @Namespace private var tabLine
    @Environment(\.accessibilityReduceMotion) private var still
    private var tint: Color { Color.teal }
    private var r: SystemReading { monitor.now }
    private func t(_ ko: String, _ en: String) -> String { monitor.ko ? ko : en }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if tabs.count > 1 { tabRow.padding(.bottom, 5) }
            HStack(spacing: 7) {
                Image(systemName: symbol(metric)).frame(width: 20).font(.system(size: 15, weight: .medium)).foregroundStyle(tint)
                Text(title).font(.dsTitle)
                Spacer()
                Picker("", selection: $monitor.span) {
                    Text(t("5분", "5m")).tag(Span.live)
                    Text(t("1시간", "1h")).tag(Span.hour)
                    Text(t("24시간", "24h")).tag(Span.day)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.mini).fixedSize()
                .accessibilityLabel(t("기록 범위", "History range"))
            }
            summary.padding(.top, 6).padding(.bottom, 4)
            let h = monitor.history[metric] ?? History()
            Graph(points: monitor.span == .live ? h.recent : h.minutes, slots: monitor.span.slots,
                  kind: metric == .net || metric == .ssd ? .mirrored : .stacked, tint: tint)
            details
            if ![.gpu, .gmem, .bat].contains(metric) && !monitor.masked { processes }
        }
        .fontDesign(.monospaced)         // a meter, not a card: the AI panel is the rounded one
        .padding(14)
        .frame(width: 300)
    }

    private var tabRow: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { m in
                Button { if m != metric { onSelect(m) } } label: {
                    VStack(spacing: 3) {
                        Image(systemName: symbol(m)).font(.system(size: 12)).frame(height: 14)
                            .foregroundStyle(m == metric ? tint : Color.secondary).accessibilityHidden(true)
                        Text(m.label).font(.system(size: 10.5, weight: m == metric ? .bold : .regular))
                            .foregroundStyle(m == metric ? Color.primary : Color.secondary)
                        ZStack(alignment: .bottom) {
                            Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
                            if m == metric { Rectangle().fill(tint).frame(height: 2).matchedGeometryEffect(id: "line", in: tabLine) }
                        }
                        .frame(height: 2, alignment: .bottom)
                    }
                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(m == metric ? .isSelected : [])
            }
        }
        .animation(still ? nil : .spring(response: 0.3, dampingFraction: 0.85), value: metric)
    }

    private var title: String {
        switch metric {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .gmem: return t("GPU 메모리", "GPU Memory")
        case .ram: return t("메모리", "Memory")
        case .ssd: return t("저장 공간", "Storage")
        case .net: return t("네트워크", "Network")
        case .bat: return t("배터리", "Battery")
        }
    }

    private func symbol(_ metric: Metric) -> String {
        switch metric {
        case .cpu: return "cpu"
        case .gpu: return "display"
        case .gmem: return "square.stack.3d.up"
        case .ram: return "memorychip"
        case .ssd: return "internaldrive"
        case .net: return "network"
        case .bat: return "battery.75"
        }
    }

    // MARK: top

    @ViewBuilder private var summary: some View {
        switch metric {
        case .cpu:
            head([(r.system, .dsWarm), (r.user, tint)], r.cpu) {
                fact(monitor.temperature.map { String(format: "%.0f°C", $0) }, "thermometer.medium", t("온도", "Temperature"))
                fact(clockAll.map { String(format: "%.2f GHz", $0 / 1000) }, "speedometer", t("속도", "Speed"))
                fact(uptime, "clock", t("켜진 시간", "Uptime"))
            }
        case .gpu:
            head([(r.gpu ?? 0, tint)], r.gpu) {
                fact(monitor.temperature.map { String(format: "%.0f°C", $0) }, "thermometer.medium", t("온도", "Temperature"))
            }
        case .gmem:
            head([(r.gpuMemUsed ?? 0, tint)], r.gpuMemUsed) {
                fact(r.gpuMem.map { bytes($0, 1024) }, "chart.pie", t("사용 중", "In use"))
                fact(bytes(r.gpuMemHeld, 1024), "tray.full", t("할당됨", "Allocated"))
                fact(bytes(r.gpuMemMax, 1024), "arrow.up.to.line", t("권장 최대", "Recommended max"))
            }
        case .ram:
            let k = 100 / max(1, r.memTotal)
            head([(r.app * k, tint), (r.wired * k, .dsWarm), (r.compressed * k, .dsThird)], r.mem) {
                fact(bytes(r.memUsed, 1024), "chart.pie", t("사용 중", "Usage"))
                fact(r.memLevel.map { "\(Int($0))%" }, "barometer", t("메모리 압력", "Memory pressure"))
                fact(bytes(r.swapUsed, 1024), "arrow.left.arrow.right", t("스왑", "Swap"))
            }
        case .ssd:
            head([(r.diskUsed, tint)], r.diskUsed) {
                fact(bytes(r.diskFree), "circle.dashed", t("남음", "Free"))
                fact(bytes(r.diskTotal - r.diskFree), "chart.pie", t("사용 중", "Used"))
                fact(rate(r.disk.b), "square.and.pencil", t("쓰기", "Write"))
                fact(rate(r.disk.a), "book", t("읽기", "Read"))
            }
        case .net:
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 0) {
                    flow("arrow.up", r.net.a, .dsWarm, t("업로드", "Upload"))
                    flow("arrow.down", r.net.b, tint, t("다운로드", "Download"))
                }
                HStack(spacing: 0) {
                    fact(monitor.pings.isEmpty ? nil : monitor.latency != nil ? t("온라인", "Online") : t("오프라인", "Offline"), "globe", t("인터넷", "Internet"))
                    fact(monitor.latency.map { String(format: "%.0f ms", $0) }, "timer", t("응답 시간", "Latency"))
                    fact(monitor.jitter.map { String(format: "%.0f ms", $0) }, "waveform.path", t("응답 편차", "Jitter"))
                }
            }
        case .bat:
            head([(r.battery ?? 0, tint)], r.battery) {
                fact(r.charging ? t("전원 연결", "Plugged in") : t("배터리 사용", "On battery"), "powerplug", t("상태", "State"))
                fact(r.batteryMinutes.map { "\($0 / 60):" + String(format: "%02d", $0 % 60) }, "clock",
                     r.charging ? t("완충까지", "Until full") : t("남은 시간", "Remaining"))
            }
        }
    }

    /// Big figure, the level under it, then the facts in one row.
    private func head<V: View>(_ parts: [(Double, Color)], _ percent: Double?, @ViewBuilder _ facts: () -> V) -> some View {
        let level = systemLevel(metric, r)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(percent.map { "\(Int($0.rounded()))%" } ?? "–")
                    .font(.system(size: 30, weight: .light))
                    .foregroundStyle(["GO", "TIGHT"].contains(level) ? Color.primary : stateColor(level))
                    .contentTransition(.numericText())
                    .animation(still ? nil : .easeOut(duration: 0.3), value: percent.map { Int($0.rounded()) })
                Text(metric == .bat ? t("남음", "left") : t("사용 중", "in use"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if let words = levelWords(level) {
                    Label(words, systemImage: "exclamationmark.triangle.fill").labelStyle(.tight).font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(level == "TIGHT" ? Color.black : .white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(level == "TIGHT" ? Color.yellow : Color(nsColor: alarmPlate(level) ?? .systemRed),
                                    in: RoundedRectangle(cornerRadius: 4))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .animation(still ? nil : .spring(response: 0.35, dampingFraction: 0.65), value: level)
            Level(parts: parts).animation(still ? nil : .easeOut(duration: 0.3), value: parts.map(\.0))
            HStack(alignment: .top, spacing: 0) { facts() }
        }
    }

    /// Says what the colour means, and only then.
    private func levelWords(_ level: String) -> String? {
        switch level {
        case "TIGHT": return metric == .cpu || metric == .gpu ? t("바쁨", "busy") : t("많이 참", "filling up")
        case "FULL": return metric == .cpu || metric == .gpu ? t("풀가동", "flat out") : t("거의 꽉 참", "nearly full")
        case "LOW", "BLOCKED":
            let bad = level == "BLOCKED"
            switch metric {
            case .ssd: return bad ? t("공간 거의 없음", "almost no space") : t("공간 부족", "low on space")
            case .bat: return bad ? t("곧 꺼짐", "about to die") : t("충전 필요", "needs charging")
            default: return bad ? t("메모리 매우 부족", "out of memory") : t("메모리 부족", "short of memory")
            }
        default: return nil
        }
    }

    private func fact(_ value: String?, _ icon: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Label(label, systemImage: icon).labelStyle(.tight).font(.system(size: 9)).foregroundStyle(.secondary).lineLimit(1)
            Text(value ?? "–").font(.system(size: 11.5, weight: .medium).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.75)
        }
        .padding(.trailing, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func flow(_ icon: String, _ v: Double, _ c: Color, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 9, weight: .semibold)).foregroundStyle(c)
                Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary)
            }
            Text(rate(v)).font(.system(size: 21, weight: .light).monospacedDigit()).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: middle

    private func mean(_ efficient: Bool) -> Double? {
        let v = r.cores.enumerated().filter { efficiencyCores.contains($0.offset) == efficient }.map(\.element)
        return v.isEmpty ? nil : v.reduce(0, +) / Double(v.count)
    }

    private var clockAll: Double? {
        let e = Double(efficiencyCores.count), p = Double(r.cores.count) - e
        switch (monitor.clock.efficiency, monitor.clock.performance) {
        case let (a?, b?) where e + p > 0: return (a * e + b * p) / (e + p)
        case let (a, b): return b ?? a
        }
    }

    private var uptime: String {
        let m = Int(ProcessInfo.processInfo.systemUptimeWithSleep / 60)
        return (m >= 1440 ? "\(m / 1440)" + t("일 ", "d ") : "") + "\(m % 1440 / 60)" + t("시간 ", "h ") + "\(m % 60)" + t("분", "m")
    }

    @ViewBuilder private var details: some View {
        switch metric {
        case .cpu:
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(r.cores.enumerated()), id: \.offset) { i, v in
                    GeometryReader { g in
                        VStack(spacing: 0) {
                            Spacer(minLength: 0)
                            Rectangle().fill(efficiencyCores.contains(i) ? tint : Color.dsThird).frame(height: g.size.height * v / 100)
                                .animation(still ? nil : .easeOut(duration: 0.3), value: v)
                        }
                    }
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                }
            }
            .frame(height: 26).padding(.top, 4)
            section("list.bullet", t("상세", "Details"))
            row("", t("시스템", "System"), pct(r.system), .dsWarm)
            row("", t("사용자", "User"), pct(r.user), tint)
            row("", t("쉬는 중", "Idle"), pct(max(0, 100 - r.system - r.user)), .gray)
            if let e = mean(true) { row("leaf", t("효율 코어", "Efficiency cores"), pct(e) + mhz(monitor.clock.efficiency), tint) }
            if let p = mean(false) { row("bolt", t("성능 코어", "Performance cores"), pct(p) + mhz(monitor.clock.performance), .dsThird) }
            section("chart.bar", t("평균 부하", "Average load"))
            HStack {
                ForEach(Array(zip([1, 5, 15], r.load)), id: \.0) { n, v in
                    VStack(spacing: 1) {
                        Text("\(n)" + t("분", " min")).font(.system(size: 9)).foregroundStyle(.secondary)
                        Text(String(format: "%.2f", v)).font(.system(size: 13, weight: .semibold).monospacedDigit())
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        case .ram:
            section("list.bullet", t("상세", "Details"))
            row("", t("앱", "App"), bytes(r.app, 1024), tint)
            row("", t("시스템 전용", "Wired"), bytes(r.wired, 1024), .dsWarm)
            row("", t("압축됨", "Compressed"), bytes(r.compressed, 1024), .dsThird)
            row("circle.dashed", t("남음", "Free"), bytes(max(0, r.memTotal - r.memUsed), 1024), .gray)
            if let v = r.gpuMem { row("display", t("GPU가 쓰는 메모리", "Used by the GPU"), bytes(v, 1024)) }
            row("barometer", t("메모리 압력", "Memory pressure"),
                r.pressure >= 4 ? t("위험", "Critical") : r.pressure >= 2 ? t("경고", "Warning") : t("정상", "Normal"))
        case .ssd:
            section("list.bullet", t("상세", "Details"))
            row("book", t("부팅 후 읽기", "Read since start"), bytes(r.diskTotals.a))
            row("square.and.pencil", t("부팅 후 쓰기", "Written since start"), bytes(r.diskTotals.b))
            if let c = monitor.temperature { row("thermometer.medium", t("온도", "Temperature"), String(format: "%.0f°C", c)) }
        case .net:
            section("wifi", t("연결 기록 (45분)", "Connectivity (45 min)"))
            cells
            section("list.bullet", t("상세", "Details"))
            row("", t("부팅 후 업로드", "Uploaded since start"), bytes(r.netTotals.a), .dsWarm)
            row("", t("부팅 후 다운로드", "Downloaded since start"), bytes(r.netTotals.b), tint)
            row("cable.connector", t("연결 방식", "Interface"), monitor.link.device.isEmpty ? "–" : monitor.link.name.isEmpty ? monitor.link.device : "\(monitor.link.name) (\(monitor.link.device))")
            if !monitor.link.mac.isEmpty && !monitor.masked { row("number", t("MAC 주소", "MAC address"), monitor.link.mac) }
            row("house", t("내부 IP", "Local IP"), monitor.link.address.isEmpty ? "–" : monitor.masked ? "10.0.0.2" : monitor.link.address)
            row("globe", t("공인 IP", "Public IP"), monitor.masked ? "203.0.113.7" : monitor.publicIP ?? "–")
        case .bat:
            section("list.bullet", t("상세", "Details"))
            if let v = r.batteryHealth { row("heart", t("최대 용량", "Health"), pct(v)) }
            if let v = r.batteryCycles { row("arrow.triangle.2.circlepath", t("충전 횟수", "Cycles"), "\(v)") }
            if let v = monitor.temperature { row("thermometer.medium", t("온도", "Temperature"), String(format: "%.0f°C", v)) }
        case .gpu:
            if let v = r.gpuMem {
                section("list.bullet", t("상세", "Details"))
                row("square.stack.3d.up", t("GPU 메모리", "GPU memory"), bytes(v, 1024) + " / " + bytes(r.gpuMemMax, 1024))
            }
        case .gmem:
            section("memorychip", t("Mac 전체 메모리", "Unified memory"))
            row("memorychip", t("전체", "Total"), bytes(r.memTotal, 1024))
            row("chart.pie", t("전체 사용 중", "In use, all"), bytes(r.memUsed, 1024))
            row("circle.dashed", t("남음", "Free"), bytes(max(0, r.memTotal - r.memUsed), 1024))
            row("display", t("GPU 사용률", "GPU load"), r.gpu.map(pct) ?? "–")
            if let c = monitor.temperature { row("thermometer.medium", t("GPU 온도", "GPU temperature"), String(format: "%.0f°C", c)) }
        }
    }

    private func pct(_ v: Double) -> String { "\(Int(v.rounded()))%" }
    private func mhz(_ v: Double?) -> String { v.map { String(format: " · %.0f MHz", $0) } ?? "" }

    private var cells: some View {
        let pad = SystemMonitor.cells - monitor.pings.count
        return HStack(spacing: 1) {
            ForEach(0..<SystemMonitor.cells, id: \.self) { x in
                Rectangle()
                    .fill(x < pad ? Color.secondary.opacity(0.2) : monitor.pings[x - pad] != nil ? tint : Color.red)
            }
        }
        .frame(height: 12)
    }

    private func section(_ icon: String, _ title: String) -> some View {
        Label(title, systemImage: icon).labelStyle(.tight).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary).padding(.top, 9)
    }

    private func row(_ icon: String, _ label: String, _ value: String, _ c: Color? = nil) -> some View {
        HStack(spacing: 6) {
            // A colour is a key to the graph above; the rest get a picture.
            if let c {
                Capsule().fill(c).frame(width: 3, height: 11)
            } else if !icon.isEmpty {
                Image(systemName: icon).font(.system(size: 9.5)).foregroundStyle(.secondary).frame(width: 13).accessibilityHidden(true)
            }
            Text(label).font(.system(size: 11.5))
            Spacer(minLength: 8)
            Text(value).font(.system(size: 11.5, weight: .medium).monospacedDigit()).lineLimit(1).textSelection(.enabled)
        }
    }

    // MARK: bottom

    @ViewBuilder private var processes: some View {
        section("square.grid.2x2", t("많이 쓰는 앱", "Top apps"))
        if metric == .net || metric == .ssd {
            HStack(spacing: 0) {
                Spacer()
                Text(metric == .net ? t("다운로드", "Down") : t("읽기", "Read")).frame(width: 66, alignment: .trailing)
                Text(metric == .net ? t("업로드", "Up") : t("쓰기", "Write")).frame(width: 66, alignment: .trailing)
            }
            .font(.system(size: 9)).foregroundStyle(.secondary)
        }
        if monitor.top.isEmpty {
            Text(t("측정 중…", "measuring…")).font(.dsCaption).foregroundStyle(.tertiary)
        }
        ForEach(monitor.top) { p in
            HStack(spacing: 6) {
                Image(nsImage: NSRunningApplication(processIdentifier: pid_t(p.id))?.icon ?? Self.tool)
                    .resizable().frame(width: 13, height: 13)
                Text(p.name).font(.system(size: 11)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                ForEach(Array(p.values.enumerated()), id: \.offset) { _, v in
                    Text(v).font(.system(size: 11).monospacedDigit()).fixedSize()
                        .frame(width: p.values.count > 1 ? 66 : nil, alignment: .trailing)
                }
            }
        }
    }

    private static let tool = NSWorkspace.shared.icon(for: .unixExecutable)
}

extension ProcessInfo {
    /// Time since start-up including sleep, as people count it.
    var systemUptimeWithSleep: TimeInterval {
        var boot = timeval(), size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0 else { return systemUptime }
        return Date().timeIntervalSince1970 - Double(boot.tv_sec)
    }
}
