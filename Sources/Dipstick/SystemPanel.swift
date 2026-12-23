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
                ctx.fill(fill, with: .color(c.opacity(0.45)))
                ctx.stroke(line, with: .color(c), lineWidth: 1)
            }
            if kind == .mirrored {
                let mid = size.height / 2
                area(\.a, top: peak, base: mid, span: mid - 1, .red)
                area(\.b, top: peak, base: mid, span: -(mid - 1), .blue)
            } else {
                area({ $0.a + $0.b }, top: 100, base: size.height, span: size.height - 1, .blue)
                if pts.contains(where: { $0.b > 0 }) { area(\.a, top: 100, base: size.height, span: size.height - 1, .red) }
            }
        }
        .frame(height: kind == .mirrored ? 78 : 66)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
        .overlay(alignment: .topLeading) {
            if kind == .mirrored { Text(rate(peak)).font(.system(size: 9)).foregroundStyle(.secondary).padding(4) }
        }
        .accessibilityHidden(true)
    }
}

struct Ring: View {
    let parts: [(Double, Color)]
    let text: String
    var body: some View {
        ZStack {
            Circle().stroke(Color.secondary.opacity(0.25), lineWidth: 9)
            ForEach(Array(parts.enumerated()), id: \.offset) { i, p in
                let from = parts.prefix(i).map(\.0).reduce(0, +) / 100
                Circle().trim(from: min(1, from), to: min(1, from + p.0 / 100))
                    .stroke(p.1, lineWidth: 9).rotationEffect(.degrees(-90))
            }
            Text(text).font(.system(size: 17, weight: .medium).monospacedDigit())
        }
        .frame(width: 88, height: 88)
    }
}

struct SystemPanel: View {
    @ObservedObject var monitor: SystemMonitor
    let metric: Metric
    private var r: SystemReading { monitor.now }
    private func t(_ ko: String, _ en: String) -> String { monitor.ko ? ko : en }
    private let teal = Color.teal, violet = Color.indigo

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.dsTitle).frame(maxWidth: .infinity)
            summary.padding(.vertical, 6)
            HStack {
                section(t("사용 기록", "Usage history"))
                Picker("", selection: $monitor.span) {
                    Text(t("5분", "5m")).tag(Span.live)
                    Text(t("1시간", "1h")).tag(Span.hour)
                    Text(t("24시간", "24h")).tag(Span.day)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.mini).fixedSize()
            }
            let h = monitor.history[metric] ?? History()
            Graph(points: monitor.span == .live ? h.recent : h.minutes, slots: monitor.span.slots,
                  kind: metric == .net || metric == .ssd ? .mirrored : .stacked)
            details
            if metric != .gpu && metric != .bat && !monitor.masked { processes }
        }
        .padding(14)
        .frame(width: 300)
    }

    private var title: String {
        switch metric {
        case .cpu: return "CPU"
        case .gpu: return "GPU"
        case .ram: return t("메모리", "Memory")
        case .ssd: return t("디스크", "Disk")
        case .net: return t("네트워크", "Network")
        case .bat: return t("배터리", "Battery")
        }
    }

    // MARK: top

    @ViewBuilder private var summary: some View {
        switch metric {
        case .cpu:
            head([(r.system, .red), (r.user, .blue)], r.cpu) {
                fact("thermometer.medium", monitor.temperature.map { String(format: "%.0f°C", $0) }, t("온도", "Temperature"))
                fact("waveform.path.ecg", clockAll.map { String(format: "%.2f GHz", $0 / 1000) }, t("클럭", "Frequency"))
                fact("clock", uptime, t("켜진 시간", "Uptime"))
            }
        case .gpu:
            head([(r.gpu ?? 0, .blue)], r.gpu) {
                fact("thermometer.medium", monitor.temperature.map { String(format: "%.0f°C", $0) }, t("온도", "Temperature"))
            }
        case .ram:
            let k = 100 / max(1, r.memTotal)
            head([(r.app * k, .blue), (r.wired * k, .orange), (r.compressed * k, .pink)], r.mem) {
                fact("memorychip", bytes(r.memUsed, 1024), t("사용 중", "Usage"))
                fact("waveform.path.ecg", r.memLevel.map { "\(Int($0))%" }, t("메모리 압력", "Memory pressure"))
                fact("arrow.left.arrow.right", bytes(r.swapUsed, 1024), t("스왑", "Swap"))
            }
        case .ssd:
            head([(r.diskUsed, .blue)], r.diskUsed) {
                fact("circle", bytes(r.diskFree), t("남음", "Free"))
                fact("circle.fill", bytes(r.diskTotal - r.diskFree), t("사용 중", "Used"))
                fact("arrow.up", rate(r.disk.b), t("쓰기", "Write"))
                fact("arrow.down", rate(r.disk.a), t("읽기", "Read"))
            }
        case .net:
            HStack(alignment: .top, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    flow("arrow.up", r.net.a, .red, t("업로드", "Upload"))
                    flow("arrow.down", r.net.b, .blue, t("다운로드", "Download"))
                }
                Spacer(minLength: 0)
                VStack(alignment: .leading, spacing: 5) {
                    fact("globe", monitor.pings.isEmpty ? nil : monitor.latency != nil ? t("온라인", "Online") : t("오프라인", "Offline"), t("인터넷 연결", "Internet"))
                    fact("speedometer", monitor.latency.map { String(format: "%.0f ms", $0) }, t("지연", "Latency"))
                    fact("waveform.path.ecg", monitor.jitter.map { String(format: "%.0f ms", $0) }, t("흔들림", "Jitter"))
                }
            }
        case .bat:
            head([(r.battery ?? 0, .green)], r.battery) {
                fact(r.charging ? "powerplug" : "battery.75", r.charging ? t("전원 연결", "Plugged in") : t("배터리 사용", "On battery"), t("상태", "State"))
                fact("clock", r.batteryMinutes.map { "\($0 / 60):" + String(format: "%02d", $0 % 60) },
                     r.charging ? t("완충까지", "Until full") : t("남은 시간", "Remaining"))
            }
        }
    }

    private func head<V: View>(_ parts: [(Double, Color)], _ percent: Double?, @ViewBuilder _ facts: () -> V) -> some View {
        HStack(spacing: 18) {
            Ring(parts: parts, text: percent.map { "\(Int($0.rounded()))%" } ?? "–")
            VStack(alignment: .leading, spacing: 5) { facts() }
        }
        .frame(maxWidth: .infinity)
    }

    private func fact(_ icon: String, _ value: String?, _ label: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: icon).font(.system(size: 11)).foregroundStyle(.secondary).frame(width: 14)
            VStack(alignment: .leading, spacing: 0) {
                Text(value ?? "–").font(.system(size: 12, weight: .medium).monospacedDigit())
                Text(label).font(.system(size: 8.5)).foregroundStyle(.secondary)
            }
        }
    }

    private func flow(_ icon: String, _ v: Double, _ c: Color, _ label: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon).foregroundStyle(c).frame(width: 26, height: 26)
                .background(c.opacity(0.18), in: RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 0) {
                Text(rate(v)).font(.system(size: 16, weight: .semibold).monospacedDigit()).foregroundStyle(c)
                Text(label).font(.system(size: 9.5)).foregroundStyle(.secondary)
            }
        }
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
                            Rectangle().fill(efficiencyCores.contains(i) ? teal : violet).frame(height: g.size.height * v / 100)
                        }
                    }
                    .background(Color.secondary.opacity(0.12))
                    .clipShape(RoundedRectangle(cornerRadius: 2))
                }
            }
            .frame(height: 40)
            section(t("상세", "Details"))
            row(t("시스템", "System"), pct(r.system), .red)
            row(t("사용자", "User"), pct(r.user), .blue)
            row(t("유휴", "Idle"), pct(max(0, 100 - r.system - r.user)), .gray)
            if let e = mean(true) { row(t("효율 코어", "Efficiency cores"), pct(e) + mhz(monitor.clock.efficiency), teal) }
            if let p = mean(false) { row(t("성능 코어", "Performance cores"), pct(p) + mhz(monitor.clock.performance), violet) }
            section(t("평균 부하", "Average load"))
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
            section(t("상세", "Details"))
            row(t("앱", "App"), bytes(r.app, 1024), .blue)
            row(t("고정", "Wired"), bytes(r.wired, 1024), .orange)
            row(t("압축", "Compressed"), bytes(r.compressed, 1024), .pink)
            row(t("남음", "Free"), bytes(max(0, r.memTotal - r.memUsed), 1024), .gray)
            row(t("메모리 압력", "Memory pressure"),
                r.pressure >= 4 ? t("위험", "Critical") : r.pressure >= 2 ? t("경고", "Warning") : t("정상", "Normal"))
        case .ssd:
            section(t("상세", "Details"))
            row(t("켜진 뒤 읽기", "Read since start"), bytes(r.diskTotals.a))
            row(t("켜진 뒤 쓰기", "Written since start"), bytes(r.diskTotals.b))
            if let c = monitor.temperature { row(t("온도", "Temperature"), String(format: "%.0f°C", c)) }
        case .net:
            section(t("연결 기록 (15분)", "Connectivity (15 min)"))
            cells
            section(t("상세", "Details"))
            row(t("켜진 뒤 업로드", "Uploaded since start"), bytes(r.netTotals.a), .red)
            row(t("켜진 뒤 다운로드", "Downloaded since start"), bytes(r.netTotals.b), .blue)
            row(t("인터페이스", "Interface"), monitor.link.device.isEmpty ? "–" : monitor.link.name.isEmpty ? monitor.link.device : "\(monitor.link.name) (\(monitor.link.device))")
            if !monitor.link.mac.isEmpty && !monitor.masked { row(t("물리 주소", "Physical address"), monitor.link.mac) }
            row(t("내부 IP", "Local IP"), monitor.link.address.isEmpty ? "–" : monitor.masked ? "10.0.0.2" : monitor.link.address)
            row(t("공인 IP", "Public IP"), monitor.masked ? "203.0.113.7" : monitor.publicIP ?? "–")
        case .bat:
            section(t("상세", "Details"))
            if let v = r.batteryHealth { row(t("최대 용량", "Health"), pct(v)) }
            if let v = r.batteryCycles { row(t("충전 횟수", "Cycles"), "\(v)") }
            if let v = monitor.temperature { row(t("온도", "Temperature"), String(format: "%.0f°C", v)) }
        case .gpu:
            EmptyView()
        }
    }

    private func pct(_ v: Double) -> String { "\(Int(v.rounded()))%" }
    private func mhz(_ v: Double?) -> String { v.map { String(format: " · %.0f MHz", $0) } ?? "" }

    private var cells: some View {
        let pad = SystemMonitor.cells - monitor.pings.count
        return VStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { y in
                HStack(spacing: 2) {
                    ForEach(0..<30, id: \.self) { x in
                        let i = y * 30 + x - pad
                        RoundedRectangle(cornerRadius: 1.5)
                            .fill(i < 0 ? Color.secondary.opacity(0.2) : monitor.pings[i] != nil ? .green : .red)
                            .frame(height: 7)
                    }
                }
            }
        }
    }

    private func section(_ title: String) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
            Rectangle().fill(Color.secondary.opacity(0.25)).frame(height: 1)
        }
        .padding(.top, 5)
    }

    private func row(_ label: String, _ value: String, _ c: Color? = nil) -> some View {
        HStack(spacing: 6) {
            if let c { RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 9, height: 9) }
            Text(label).font(.system(size: 11.5))
            Spacer(minLength: 8)
            Text(value).font(.system(size: 11.5, weight: .medium).monospacedDigit()).lineLimit(1).textSelection(.enabled)
        }
    }

    // MARK: bottom

    @ViewBuilder private var processes: some View {
        section(t("상위 프로세스", "Top processes"))
        if metric == .net || metric == .ssd {
            HStack(spacing: 0) {
                Spacer()
                Text(metric == .net ? t("다운로드", "Down") : t("읽기", "Read")).frame(width: 66, alignment: .trailing)
                Text(metric == .net ? t("업로드", "Up") : t("쓰기", "Write")).frame(width: 66, alignment: .trailing)
            }
            .font(.system(size: 9)).foregroundStyle(.secondary)
        }
        if monitor.top.isEmpty {
            Text(t("재는 중…", "measuring…")).font(.dsCaption).foregroundStyle(.tertiary)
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
