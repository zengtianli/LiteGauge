import Foundation
import IOKit

/// Main-board DC input from the SMC: VD0R volts, ID0R amps. Read-only, no root, no extra process or timer:
/// MetricsSampler reads it on its own 2-second tick.
/// 本人 2026-12-13：Mini 改 USB-C 移动电源供电后反复“主供电欠压”断电（PMU `uv,vddmain_uvlo`），要在菜单栏看输入电压。
/// 实测 Mini 主板输入是 12 V 稳压轨：30 秒内电流 2.1–3.1 A，电压 12.483–12.489 V。
struct PowerInputReading: Encodable, Equatable {
    let volts: Double
    let amps: Double?
    var watts: Double? { amps.map { volts * $0 } }
    var level: MetricLevel? { PowerInputThresholds.level(volts: volts) }

    private enum Keys: String, CodingKey { case volts, amps, watts, level }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: Keys.self)
        try c.encode(volts, forKey: .volts)
        try c.encode(amps, forKey: .amps)
        try c.encode(watts, forKey: .watts)
        try c.encode(level?.rawValue, forKey: .level)
    }
}

enum PowerInputThresholds {
    /// Only a 12 V main rail (desktop Mac) is graded; a laptop's 20 V adapter input stays neutral.
    /// Below 12.0 V is already 0.5 V under the regulated level the Mini normally holds.
    static func level(volts: Double) -> MetricLevel? {
        guard volts > 9, volts < 14 else { return nil }
        if volts >= 12.0 { return .normal }
        return volts >= 11.5 ? .warning : .critical
    }
    /// Under 1 V means no DC input (a laptop on battery): nothing to show.
    static let presentVolts = 1.0
}

enum PowerInputFormat {
    static func volts(_ reading: PowerInputReading) -> String { String(format: "%.2fV", reading.volts) }
    static func watts(_ reading: PowerInputReading) -> String {
        reading.watts.map { String(format: "%.0fW", $0) } ?? "—W"
    }
}

/// AppleSMC user client (selector 2, 80-byte SMCParamStruct). Offsets follow the C struct the SMC expects:
/// key 0, keyInfo.dataSize 28, keyInfo.dataType 32, result 40, data8 42, data32 44, bytes 48.
final class SMCPowerReader {
    private var connection: io_connect_t = 0
    private var sizes: [UInt32: UInt32] = [:]

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == KERN_SUCCESS else { return nil }
    }
    deinit { if connection != 0 { IOServiceClose(connection) } }

    static func key(_ text: String) -> UInt32 { text.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private func call(_ input: [UInt8]) -> [UInt8]? {
        var output = [UInt8](repeating: 0, count: 80)
        var size = 80
        let status = input.withUnsafeBytes { inBytes in
            output.withUnsafeMutableBytes { outBytes in
                IOConnectCallStructMethod(connection, 2, inBytes.baseAddress, 80, outBytes.baseAddress, &size)
            }
        }
        guard status == KERN_SUCCESS, output[40] == 0 else { return nil }
        return output
    }
    private static func put(_ value: UInt32, at offset: Int, in buffer: inout [UInt8]) {
        withUnsafeBytes(of: value.littleEndian) { for (i, b) in $0.enumerated() { buffer[offset + i] = b } }
    }
    private static func get(at offset: Int, in buffer: [UInt8]) -> UInt32 {
        (0..<4).reduce(0) { $0 | UInt32(buffer[offset + $1]) << (8 * $1) }
    }

    /// A 4-byte `flt ` key, or nil when the key does not exist on this Mac.
    func float(_ name: String) -> Double? {
        let key = Self.key(name)
        if sizes[key] == nil {
            var info = [UInt8](repeating: 0, count: 80)
            Self.put(key, at: 0, in: &info); info[42] = 9
            guard let reply = call(info) else { return nil }
            let type = Self.get(at: 32, in: reply)
            guard Self.get(at: 28, in: reply) == 4, type == Self.key("flt ") else { return nil }
            sizes[key] = 4
        }
        var read = [UInt8](repeating: 0, count: 80)
        Self.put(key, at: 0, in: &read); Self.put(4, at: 28, in: &read); read[42] = 5
        guard let reply = call(read) else { return nil }
        let value = Double(Float(bitPattern: Self.get(at: 48, in: reply)))
        return value.isFinite ? value : nil
    }

    func read() -> PowerInputReading? {
        guard let volts = float("VD0R"), volts >= PowerInputThresholds.presentVolts else { return nil }
        return PowerInputReading(volts: volts, amps: float("ID0R"))
    }
}
