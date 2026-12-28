// This Mac's own gauges: CPU, GPU, memory, disk, network, battery.
//
// Read in process, without a helper or privileges. Temperature and clock speed
// have no public API; those live in Sensors.swift and simply go missing where
// the interface behind them is absent.

import AppKit
import Darwin
import IOKit
import IOKit.ps
import Metal
import SystemConfiguration

// MARK: - Reading the machine

struct Rates { var a: Double = 0, b: Double = 0 }     // up/down or read/write, bytes per second

struct SystemReading {
    var cpu: Double?                 // percent busy since the last sample
    var system = 0.0, user = 0.0
    var cores: [Double] = []
    var load: [Double] = [0, 0, 0]
    var gpu: Double?
    var gpuMem: Double?, gpuMemHeld = 0.0, gpuMemMax = 0.0
    var memUsed = 0.0, memTotal = 0.0, swapUsed = 0.0
    var wired = 0.0, compressed = 0.0, memLevel: Double?
    var pressure = 1                 // kernel's own verdict: 1 normal, 2 warning, 4 critical
    var diskFree = 0.0, diskTotal = 0.0
    var disk = Rates(), net = Rates()
    var diskTotals = Rates(), netTotals = Rates()     // since start-up
    var battery: Double?
    var charging = false
    var batteryMinutes: Int?, batteryHealth: Double?, batteryCycles: Int?

    var app: Double { max(0, memUsed - wired - compressed) }
    var gpuMemUsed: Double? { gpuMem.flatMap { gpuMemMax > 0 ? min(100, $0 / gpuMemMax * 100) : nil } }
    var mem: Double { memTotal > 0 ? memUsed / memTotal * 100 : 0 }
    var diskUsed: Double { diskTotal > 0 ? (1 - diskFree / diskTotal) * 100 : 0 }
}

/// Holds the previous counters: CPU, disk and network are all differences
/// between two readings, so the first sample of each is empty.
final class SystemReader {
    private let host = mach_host_self()
    private var ticks: [Double]?
    private var coreTicks: [(busy: Double, total: Double)] = []
    private var io: (at: TimeInterval, read: Double, written: Double)?
    private var link: (at: TimeInterval, sent: Double, received: Double)?
    private var capacity: (at: TimeInterval, free: Double, total: Double)?

    /// What gets read: the items in the bar, and everything while a panel is
    /// open, whose tabs lead to all of them.
    static func covers(_ want: Set<Metric>, open: Metric?) -> Set<Metric> {
        open == nil ? want : Set(Metric.allCases)
    }

    /// Reads only what is on show. Registry reads cost the most, so they go first.
    func read(_ want: Set<Metric>, open: Metric?) -> SystemReading {
        let want = Self.covers(want, open: open)
        // Counters left from an earlier look would average over the time between.
        if !want.contains(.cpu) { ticks = nil }
        if !want.contains(.ssd) { io = nil }
        if !want.contains(.net) { link = nil }
        var r = SystemReading()
        let t = ProcessInfo.processInfo.systemUptime
        if want.contains(.cpu) { readCPU(&r, cores: open == .cpu) }
        readMemory(&r)
        if want.contains(.gpu) || want.contains(.gmem) || open == .ram { readGPU(&r) }
        if want.contains(.ssd) { readCapacity(&r, t) }
        if want.contains(.ssd), let (rd, wr) = diskCounters() {
            if let p = io { r.disk = Rates(a: rate(rd, p.read, t - p.at), b: rate(wr, p.written, t - p.at)) }
            io = (t, rd, wr)
            r.diskTotals = Rates(a: rd, b: wr)
        }
        if want.contains(.net), let (tx, rx) = networkCounters() {
            if let p = link { r.net = Rates(a: rate(tx, p.sent, t - p.at), b: rate(rx, p.received, t - p.at)) }
            link = (t, tx, rx)
            r.netTotals = Rates(a: tx, b: rx)
        }
        if want.contains(.bat) { readBattery(&r, detail: open == .bat) }
        return r
    }

    /// A counter that went backwards (interface or disk went away) is not traffic.
    private func rate(_ now: Double, _ before: Double, _ dt: TimeInterval) -> Double {
        dt > 0 && now >= before ? (now - before) / dt : 0
    }

    private func readCPU(_ r: inout SystemReading, cores: Bool) {
        var info = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard ok == KERN_SUCCESS else { return }
        let c = info.cpu_ticks           // user, system, idle, nice
        let now = [Double(c.0) + Double(c.3), Double(c.1), Double(c.2)]
        if let p = ticks {
            let d = zip(now, p).map { $0 - $1 }, total = d.reduce(0, +)
            if total > 0, d.allSatisfy({ $0 >= 0 }) {
                r.user = d[0] / total * 100
                r.system = d[1] / total * 100
                r.cpu = r.user + r.system
            }
        }
        ticks = now
        var avg = [0.0, 0.0, 0.0]
        if getloadavg(&avg, 3) == 3 { r.load = avg }
        if cores { readCores(&r) }
    }

    private func readCores(_ r: inout SystemReading) {
        var n: natural_t = 0, info: processor_info_array_t?, count: mach_msg_type_number_t = 0
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &n, &info, &count) == KERN_SUCCESS, let info else { return }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.stride)) }
        let now = (0..<Int(n)).map { i -> (busy: Double, total: Double) in
            let v = (0..<Int(CPU_STATE_MAX)).map { Double(UInt32(bitPattern: info[i * Int(CPU_STATE_MAX) + $0])) }
            let total = v.reduce(0, +)
            return (total - v[Int(CPU_STATE_IDLE)], total)
        }
        if coreTicks.count == now.count {
            r.cores = zip(now, coreTicks).map { a, b in
                a.total > b.total && a.busy >= b.busy ? min(100, (a.busy - b.busy) / (a.total - b.total) * 100) : 0
            }
        }
        coreTicks = now
    }

    private func readMemory(_ r: inout SystemReading) {
        r.memTotal = Double(ProcessInfo.processInfo.physicalMemory)
        var vm = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
        let ok = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        if ok == KERN_SUCCESS {
            // As Activity Monitor counts it: file cache is free for the taking.
            let pages = Double(vm.internal_page_count) - Double(vm.purgeable_count)
                + Double(vm.wire_count) + Double(vm.compressor_page_count)
            let page = Double(vm_kernel_page_size)
            r.memUsed = max(0, pages) * page
            r.wired = Double(vm.wire_count) * page
            r.compressed = Double(vm.compressor_page_count) * page
        }
        var level: Int32 = 1, size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 { r.pressure = Int(level) }
        var free: Int32 = 0
        size = MemoryLayout<Int32>.size
        if sysctlbyname("kern.memorystatus_level", &free, &size, nil, 0) == 0 { r.memLevel = 100 - Double(free) }
        var swap = xsw_usage(), swapSize = MemoryLayout<xsw_usage>.size
        if sysctlbyname("vm.swapusage", &swap, &swapSize, nil, 0) == 0 { r.swapUsed = Double(swap.xsu_used) }
    }

    /// Space that is free right now. Finder adds what macOS could purge, which
    /// is not there yet when a build needs it.
    private func readCapacity(_ r: inout SystemReading, _ t: TimeInterval) {
        if capacity == nil || t - capacity!.at > 30 {
            let url = URL(fileURLWithPath: NSHomeDirectory())
            if let v = try? url.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey]),
               let free = v.volumeAvailableCapacity, let total = v.volumeTotalCapacity {
                capacity = (t, Double(free), Double(total))
            }
        }
        if let c = capacity { r.diskFree = c.free; r.diskTotal = c.total }
    }

    /// The named properties only: copying a whole entry is most of the cost.
    private func services(_ name: String, _ keys: [String], _ body: ([String: Any]) -> Void) {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &it) == KERN_SUCCESS else { return }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            var d: [String: Any] = [:]
            for k in keys {
                d[k] = IORegistryEntryCreateCFProperty(s, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
            }
            body(d)
        }
    }

    /// Apple silicon has no video memory of its own: the GPU works in RAM, up to
    /// a ceiling macOS sets. On a Mac with a separate card this stays empty.
    private let gpuCeiling: Double? = {
        guard let d = MTLCreateSystemDefaultDevice(), d.hasUnifiedMemory, d.recommendedMaxWorkingSetSize > 0 else { return nil }
        return Double(d.recommendedMaxWorkingSetSize)
    }()

    private func readGPU(_ r: inout SystemReading) {
        services("IOAccelerator", ["PerformanceStatistics"]) { d in
            guard let s = d["PerformanceStatistics"] as? [String: Any] else { return }
            func num(_ k: String) -> Double? { (s[k] as? NSNumber)?.doubleValue }
            if let v = num("Device Utilization %") { r.gpu = min(100, max(r.gpu ?? 0, v)) }
            if gpuCeiling != nil, let v = num("In use system memory") {
                r.gpuMem = (r.gpuMem ?? 0) + v
                r.gpuMemHeld += num("Alloc system memory") ?? v
            }
        }
        r.gpuMemMax = gpuCeiling ?? 0
    }

    private func diskCounters() -> (Double, Double)? {
        var rd = 0.0, wr = 0.0, any = false
        services("IOBlockStorageDriver", ["Statistics"]) { d in
            guard let s = d["Statistics"] as? [String: Any] else { return }
            any = true
            rd += (s["Bytes (Read)"] as? NSNumber)?.doubleValue ?? 0
            wr += (s["Bytes (Write)"] as? NSNumber)?.doubleValue ?? 0
        }
        return any ? (rd, wr) : nil
    }

    /// Physical links only: a VPN tunnel's bytes also cross the link under it.
    /// The interface MIB, as netstat reads it: the routing-socket list hands
    /// other programs the byte counts cut to 32 bits.
    private func networkCounters() -> (Double, Double)? {
        var tx = 0.0, rx = 0.0, any = false
        guard let list = if_nameindex() else { return nil }
        defer { if_freenameindex(list) }
        var p = list
        while p.pointee.if_index != 0, let cname = p.pointee.if_name {
            defer { p += 1 }
            let name = String(cString: cname)
            guard name.hasPrefix("en") || name.hasPrefix("pdp_ip") else { continue }
            // IFMIB_IFDATA, IFDATA_GENERAL -> struct ifmibdata, whose if_data64
            // starts at 52; bytes in and out are at 64 and 72 inside that.
            var mib: [Int32] = [CTL_NET, PF_LINK, 0, 2, Int32(p.pointee.if_index), 1]
            var buf = [UInt8](repeating: 0, count: 512), len = buf.count
            guard sysctl(&mib, 6, &buf, &len, nil, 0) == 0, len >= 132 else { continue }
            buf.withUnsafeBytes {
                rx += Double($0.loadUnaligned(fromByteOffset: 116, as: UInt64.self))
                tx += Double($0.loadUnaligned(fromByteOffset: 124, as: UInt64.self))
            }
            any = true
        }
        return any ? (tx, rx) : nil
    }

    static let hasBattery: Bool = {
        var r = SystemReading()
        SystemReader().readBattery(&r, detail: false)
        return r.battery != nil
    }()

    private func readBattery(_ r: inout SystemReading, detail: Bool) {
        guard let blob = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(blob)?.takeRetainedValue() as? [CFTypeRef] else { return }
        for ps in list {
            guard let d = IOPSGetPowerSourceDescription(blob, ps)?.takeUnretainedValue() as? [String: Any],
                  d[kIOPSTypeKey] as? String == kIOPSInternalBatteryType,
                  let now = d[kIOPSCurrentCapacityKey] as? Double, let top = d[kIOPSMaxCapacityKey] as? Double,
                  top > 0 else { continue }
            r.battery = now / top * 100
            r.charging = d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let mins = d[r.charging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey] as? Int
            r.batteryMinutes = mins.flatMap { $0 > 0 ? $0 : nil }
        }
        guard detail, r.battery != nil else { return }
        services("AppleSmartBattery", ["BatteryData", "CycleCount", "NominalChargeCapacity", "AppleRawMaxCapacity", "DesignCapacity"]) { d in
            let inner = d["BatteryData"] as? [String: Any] ?? [:]
            func num(_ k: String) -> Double? { ((d[k] ?? inner[k]) as? NSNumber)?.doubleValue }
            r.batteryCycles = num("CycleCount").map(Int.init)
            if let full = num("NominalChargeCapacity") ?? num("AppleRawMaxCapacity"), let design = num("DesignCapacity"), design > 0 {
                r.batteryHealth = min(100, full / design * 100)
            }
        }
    }
}

// MARK: - The current link

struct Link {
    var name = "", device = "", up = false, mac = "", address = ""

    /// The interface carrying the default route, described once per panel open.
    static func current() -> Link {
        var l = Link()
        guard let store = SCDynamicStoreCreate(nil, "dipstick" as CFString, nil, nil),
              let g = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any],
              let dev = g["PrimaryInterface"] as? String else { return l }
        l.device = dev
        for case let i in (SCNetworkInterfaceCopyAll() as? [SCNetworkInterface]) ?? [] where SCNetworkInterfaceGetBSDName(i) as String? == dev {
            l.name = (SCNetworkInterfaceGetLocalizedDisplayName(i) as String?) ?? dev
            l.mac = (SCNetworkInterfaceGetHardwareAddressString(i) as String?) ?? ""
        }
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return l }
        defer { freeifaddrs(list) }
        var p = list
        while let i = p?.pointee {
            defer { p = i.ifa_next }
            guard String(cString: i.ifa_name) == dev, let sa = i.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            l.up = i.ifa_flags & UInt32(IFF_UP) != 0 && i.ifa_flags & UInt32(IFF_RUNNING) != 0
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                l.address = String(cString: host)
            }
        }
        return l
    }
}
