// Temperature and CPU clock speed.
//
// macOS publishes neither. Every monitor reads them the same ways: the SMC for the
// chip, the HID sensor services for drive and battery, the IOReport library for
// the clock. All are looked up at run time, so a macOS that drops one costs a
// figure, not the launch. Only read while a panel
// that shows them is open.

import Foundation
import IOKit

private func symbol<T>(_ lib: UnsafeMutableRawPointer?, _ name: String, _: T.Type) -> T? {
    dlsym(lib, name).map { unsafeBitCast($0, to: T.self) }
}

final class Thermometer {
    private typealias Create = @convention(c) (CFAllocator?) -> Unmanaged<AnyObject>?
    private typealias Match = @convention(c) (AnyObject, CFDictionary) -> Int32
    private typealias Services = @convention(c) (AnyObject) -> Unmanaged<CFArray>?
    private typealias Property = @convention(c) (AnyObject, CFString) -> Unmanaged<AnyObject>?
    private typealias Event = @convention(c) (AnyObject, Int64, Int32, Int64) -> Unmanaged<AnyObject>?
    private typealias Value = @convention(c) (AnyObject, Int32) -> Double

    private var client: AnyObject?
    private var sensors: [(name: String, service: AnyObject)] = []
    private var event: Event?, value: Value?

    init() {
        let lib = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY)
        guard let create = symbol(lib, "IOHIDEventSystemClientCreate", Create.self),
              let match = symbol(lib, "IOHIDEventSystemClientSetMatching", Match.self),
              let services = symbol(lib, "IOHIDEventSystemClientCopyServices", Services.self),
              let property = symbol(lib, "IOHIDServiceClientCopyProperty", Property.self),
              let c = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        event = symbol(lib, "IOHIDServiceClientCopyEvent", Event.self)
        value = symbol(lib, "IOHIDEventGetFloatValue", Value.self)
        client = c
        _ = match(c, ["PrimaryUsagePage": 0xff00, "PrimaryUsage": 5] as CFDictionary)
        for s in (services(c)?.takeRetainedValue() as? [AnyObject]) ?? [] {
            if let n = property(s, "Product" as CFString)?.takeRetainedValue() as? String { sensors.append((n, s)) }
        }
    }

    private func readings(_ wanted: (String) -> Bool) -> [Double] {
        guard let event, let value else { return [] }
        return sensors.filter { wanted($0.name) }.compactMap { s in
            guard let e = event(s.service, 15, 0, 0)?.takeRetainedValue() else { return nil }
            let v = value(e, 15 << 16)
            return v > 0 && v < 130 ? v : nil        // idle sensors report nonsense
        }
    }

    private let smc = SMC()

    /// Hottest core: the one that throttles.
    var cpu: Double? { smc.hottest("Tp", "Te") ?? readings { $0.contains("tdie") }.max() }
    var gpu: Double? { smc.hottest("Tg") }
    var battery: Double? { readings { $0.contains("battery") }.max() }
    var disk: Double? { readings { $0.hasPrefix("NAND") }.max() }
}

/// Read-only access to the system management controller's temperature keys.
/// Which keys exist differs by chip, so they are listed once rather than assumed.
final class SMC {
    private var port: io_connect_t = 0
    private var keys: [(name: String, key: UInt32, size: UInt32)] = []

    init() {
        let s = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard s != 0 else { return }
        defer { IOObjectRelease(s) }
        guard IOServiceOpen(s, mach_task_self_, 0, &port) == KERN_SUCCESS else { return }
        guard let n = read(Self.code("#KEY"), 4) else { return }
        for i in 0..<n[0..<4].reduce(UInt32(0), { $0 << 8 | UInt32($1) }) {
            guard let o = call(8, { $0[11] = i }) else { continue }
            let key = Self.word(o, 0), name = Self.text(key)
            guard ["Tp", "Te", "Tg"].contains(String(name.prefix(2))), let info = call(9, { $0[0] = key }),
                  Self.text(Self.word(info, 32)) == "flt " else { continue }
            keys.append((name, key, Self.word(info, 28)))
        }
    }

    deinit { if port != 0 { IOServiceClose(port) } }

    func hottest(_ groups: String...) -> Double? {
        keys.filter { groups.contains(String($0.name.prefix(2))) }.compactMap { k in
            guard let b = read(k.key, k.size) else { return nil }
            let v = Double(b.withUnsafeBytes { $0.loadUnaligned(as: Float.self) })
            return v > 10 && v < 130 ? v : nil           // a sleeping core reads as nonsense
        }.max()
    }

    /// SMCKeyData: 80 bytes. key at 0, size at 28, type at 32, result at 40,
    /// command at 42, index at 44, value at 48.
    private func call(_ command: UInt8, _ fill: (inout [UInt32]) -> Void) -> [UInt8]? {
        var words = [UInt32](repeating: 0, count: 20), out = [UInt8](repeating: 0, count: 80), n = 80
        fill(&words)
        words[10] = UInt32(command) << 16
        guard IOConnectCallStructMethod(port, 2, words, 80, &out, &n) == KERN_SUCCESS, out[40] == 0 else { return nil }
        return out
    }
    private func read(_ key: UInt32, _ size: UInt32) -> [UInt8]? {
        call(5) { $0[0] = key; $0[7] = size }.map { Array($0[48..<80]) }
    }
    private static func word(_ b: [UInt8], _ at: Int) -> UInt32 {
        b.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }
    }
    private static func code(_ s: String) -> UInt32 { s.utf8.reduce(0) { $0 << 8 | UInt32($1) } }
    private static func text(_ v: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(v >> UInt32($0) & 255) }, as: UTF8.self)
    }
}

/// Average clock of the running time of each core type, in MHz.
struct Clock { var efficiency: Double?, performance: Double? }

final class ClockReader {
    private typealias Channels = @convention(c) (CFString, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
    private typealias Subscribe = @convention(c) (UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?) -> Unmanaged<AnyObject>?
    private typealias Samples = @convention(c) (AnyObject, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
    private typealias Name = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
    private typealias Count = @convention(c) (CFDictionary) -> Int32
    private typealias StateName = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
    private typealias Residency = @convention(c) (CFDictionary, Int32) -> Int64

    private let lib = dlopen("/usr/lib/libIOReport.dylib", RTLD_LAZY)
    private var subscription: AnyObject?
    private var channels: CFMutableDictionary?
    private var last: CFDictionary?
    private var eTable: [Double] = [], pTable: [Double] = []

    init() {
        guard let lib, let pick = symbol(lib, "IOReportCopyChannelsInGroup", Channels.self),
              let subscribe = symbol(lib, "IOReportCreateSubscription", Subscribe.self),
              let all = pick("CPU Stats" as CFString, "CPU Core Performance States" as CFString, 0, 0, 0)?.takeRetainedValue()
        else { return }
        var kept: Unmanaged<CFMutableDictionary>?
        subscription = subscribe(nil, all, &kept, 0, nil)?.takeRetainedValue()
        channels = kept?.takeRetainedValue()
        eTable = Self.table("voltage-states1-sram")
        pTable = Self.table("voltage-states5-sram")
    }

    /// The clock steps, from the power manager's device-tree node: pairs of
    /// frequency and voltage. Hz up to M3, kHz after.
    private static func table(_ key: String) -> [Double] {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("AppleARMIODevice"), &it) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(it) }
        while case let s = IOIteratorNext(it), s != 0 {
            defer { IOObjectRelease(s) }
            guard let d = IORegistryEntryCreateCFProperty(s, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data
            else { continue }
            return d.withUnsafeBytes { raw in
                stride(from: 0, to: raw.count - 7, by: 8).map { Double(raw.loadUnaligned(fromByteOffset: $0, as: UInt32.self)) }
            }.filter { $0 > 0 }.map { $0 > 50_000_000 ? $0 / 1e6 : $0 / 1e3 }
        }
        return []
    }

    func read() -> Clock {
        var out = Clock()
        guard let lib, let subscription, let channels,
              let take = symbol(lib, "IOReportCreateSamples", Samples.self),
              let delta = symbol(lib, "IOReportCreateSamplesDelta", Delta.self),
              let name = symbol(lib, "IOReportChannelGetChannelName", Name.self),
              let count = symbol(lib, "IOReportStateGetCount", Count.self),
              let stateName = symbol(lib, "IOReportStateGetNameForIndex", StateName.self),
              let residency = symbol(lib, "IOReportStateGetResidency", Residency.self),
              let now = take(subscription, channels, nil)?.takeRetainedValue() else { return out }
        defer { last = now }
        guard let last, let d = delta(last, now, nil)?.takeRetainedValue() as? [String: Any],
              let list = d["IOReportChannels"] as? [CFDictionary] else { return out }
        var sums = [(0.0, 0.0), (0.0, 0.0)]            // (time × MHz, time), efficiency then performance
        for ch in list {
            guard let n = name(ch)?.takeUnretainedValue() as String? else { continue }
            let i = n.contains("ECPU") ? 0 : n.contains("PCPU") ? 1 : -1
            guard i >= 0 else { continue }
            let table = i == 0 ? eTable : pTable
            var step = 0
            for k in 0..<count(ch) {
                let s = (stateName(ch, k)?.takeUnretainedValue() as String?) ?? ""
                if ["IDLE", "DOWN", "OFF"].contains(s) { continue }
                if step < table.count {
                    let t = Double(residency(ch, k))
                    sums[i].0 += t * table[step]
                    sums[i].1 += t
                }
                step += 1
            }
        }
        if sums[0].1 > 0 { out.efficiency = sums[0].0 / sums[0].1 }
        if sums[1].1 > 0 { out.performance = sums[1].0 / sums[1].1 }
        return out
    }
}

/// Which logical CPUs are efficiency cores, from the device tree.
let efficiencyCores: Set<Int> = {
    var out = Set<Int>()
    let cpus = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/cpus")
    guard cpus != 0 else { return out }
    defer { IOObjectRelease(cpus) }
    var it: io_iterator_t = 0
    guard IORegistryEntryGetChildIterator(cpus, kIODeviceTreePlane, &it) == KERN_SUCCESS else { return out }
    defer { IOObjectRelease(it) }
    while case let c = IOIteratorNext(it), c != 0 {
        defer { IOObjectRelease(c) }
        func value(_ k: String) -> AnyObject? {
            IORegistryEntryCreateCFProperty(c, k as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        if (value("cluster-type") as? Data)?.first == UInt8(ascii: "E"),
           let id = (value("logical-cpu-id") as? NSNumber)?.intValue { out.insert(id) }
    }
    return out
}()
