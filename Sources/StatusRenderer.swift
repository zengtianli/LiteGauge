import AppKit
import CoreText

/// The picture in the menu bar (2027-01-02, after Tally's item): one line in the menu bar's own type size and ink. A ring
/// with the processor's percentage, two bars for memory and disk, the AI sessions, the supply voltage, and when it is on
/// the UTC+8 clock. A part takes a colour only when it is out of its normal range.
enum StatusRenderer {
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    private static let tagFont = NSFont.systemFont(ofSize: 9, weight: .medium)
    static let clockTag = "UTC+8"
    private static let clockFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        formatter.dateFormat = "EEE MMM d h:mm a"
        return formatter
    }()
    static func clockText(_ date: Date) -> String { clockFormatter.string(from: date) }
    private static func textWidth(_ text: String, _ font: NSFont) -> CGFloat { ceil((text as NSString).size(withAttributes: [.font: font]).width) }
    private static let clockTagWidth = textWidth(clockTag, tagFont)
    /// Fixed width: the widest weekday × month with two-digit day and hour, so the item never jumps.
    static let clockWidth: CGFloat = {
        var widest: CGFloat = 0
        for day in clockFormatter.shortWeekdaySymbols {
            for month in clockFormatter.shortMonthSymbols {
                let sample: String = "\(day) \(month) 28 12:44 PM"
                widest = max(widest, textWidth(sample, font))
            }
        }
        return clockTagWidth + 4 + widest + 2
    }()

    static let height: CGFloat = 18, ring: CGFloat = 15, bar = NSSize(width: 24, height: 5), gap: CGFloat = 10
    /// Two digits are reserved, so the item moves only when 100 % is reached.
    private static func percentWidth(_ text: String) -> CGFloat { text.count > 3 ? textWidth(text, font) : twoDigits }
    private static let twoDigits = textWidth("88%", font), voltWidth = textWidth("88.8V", font)
    /// Ring, percentage, the two bars, the sparkle and the ratio.
    static func groupWidth(_ group: Group) -> CGFloat { (group.name.isEmpty ? 0 : textWidth(group.name, tagFont) + 4) + ring + 4 + percentWidth(group.cpuText) + 7 + bar.width + 8 + 11 + 3 + textWidth(group.ratio, font) }
    static let powerWidth: CGFloat = 8 + 3 + textWidth("88.8V", font)
    static func size(for values: Values) -> NSSize {
        var widths = [values.air, values.mini].compactMap { $0 }.map(groupWidth)
        if values.power != nil { widths.append(powerWidth) }
        if values.clock != nil { widths.append(clockWidth) }
        return NSSize(width: widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * gap + 2, height: height)
    }

    struct Power: Equatable {
        let voltsText: String
        let level: MetricLevel?
        let voltPoints: Int?
        init(_ reading: PowerInputReading) {
            voltsText = String(format: "%.1fV", reading.volts)
            level = reading.level
            voltPoints = StatusJitter.points(reading.volts, scale: 10)
        }
        func change(from shown: Power) -> StatusChange { level != shown.level ? .state : .number(shown.voltPoints, voltPoints) }
    }

    /// Only visible changes produce another bitmap: rounded text, half-point fills, levels, ratio and appearance.
    struct Group: Equatable {
        /// Named only when both machines are shown.
        var name = ""
        let cpuText: String
        let cpuPoints: Int?
        let memorySteps: Int?
        let diskSteps: Int?
        let cpuLevel: MetricLevel?
        let memoryLevel: MetricLevel?
        let diskLevel: MetricLevel?
        let ratio: String
        init(name: String = "", resources: MiniResources, sessions: SessionSummary) {
            self.name = name
            cpuText = MetricFormat.percent(resources.cpuPercent)
            cpuPoints = StatusJitter.points(resources.cpuPercent)
            func steps(_ percent: Double?) -> Int? {
                guard let percent, percent.isFinite else { return nil }
                return Int((Double(StatusRenderer.bar.width) * min(100, max(0, percent)) * 2 / 100).rounded())
            }
            memorySteps = steps(resources.memoryPercent)
            diskSteps = steps(resources.diskUsedPercent)
            cpuLevel = resources.cpuLevel
            memoryLevel = resources.memoryLevel
            diskLevel = resources.diskLevel
            ratio = sessions.menuBarRatio
        }
        func change(from shown: Group) -> StatusChange {
            guard name == shown.name, cpuLevel == shown.cpuLevel, memoryLevel == shown.memoryLevel, diskLevel == shown.diskLevel, ratio == shown.ratio else { return .state }
            return .most([.number(shown.cpuPoints, cpuPoints), .bar(shown.memorySteps, memorySteps), .bar(shown.diskSteps, diskSteps)])
        }
    }
    struct Values: Equatable {
        let air: Group?
        let mini: Group?
        let clock: String?
        let power: Power?
        let dark: Bool
        var ratio: String { mini?.ratio ?? air?.ratio ?? "—" }
        /// air nil = Air group hidden; showsMini false = Mini group hidden; showsClock false = no clock.
        /// With everything switched off the Mini group stays, so the status item never disappears.
        init(air: MiniResources? = nil, mini: MiniResources, showsMini: Bool = true, sessions: SessionSummary, dark: Bool,
             showsClock: Bool = true, power: PowerInputReading? = nil, now: Date = Date()) {
            let keepMini = showsMini || (air == nil && !showsClock && power == nil)
            self.air = air.map { Group(name: "Air", resources: $0, sessions: sessions.forHost("air")) }
            self.mini = keepMini ? Group(name: air == nil ? "" : "Mini", resources: mini, sessions: sessions.forHost("mini")) : nil
            self.power = power.map(Power.init)
            clock = showsClock ? StatusRenderer.clockText(now) : nil
            self.dark = dark
        }
        /// Compared with the picture that is up, not with the previous sample, so a slow drift still gets drawn.
        func change(from shown: Values) -> StatusChange {
            guard dark == shown.dark, clock == shown.clock else { return .state }
            func part<T>(_ now: T?, _ old: T?, _ change: (T, T) -> StatusChange) -> StatusChange {
                guard let now, let old else { return now == nil && old == nil ? .same : .state }
                return change(now, old)
            }
            return .most([part(air, shown.air) { $0.change(from: $1) }, part(mini, shown.mini) { $0.change(from: $1) }, part(power, shown.power) { $0.change(from: $1) }])
        }
        /// Explicit one-machine fixture helper; production reads the Mini slot above.
        init(snapshot: MetricsSnapshot?, sessions: SessionSummary, dark: Bool, now: Date = Date()) {
            self.init(mini: .local(snapshot), sessions: SessionSummary(hosts: ["mini": sessions]), dark: dark, now: now)
        }
    }

    static func isDark(_ appearance: NSAppearance) -> Bool { appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    /// The colours of a level on a plain background (tables, self-tests). The menu bar itself uses `ink`.
    static func color(_ level: MetricLevel?, dark: Bool, fill: Bool = false) -> NSColor {
        let rgb: UInt32
        switch (level, dark, fill) {
        case (.normal?, false, false): rgb = 0x0b7541
        case (.normal?, false, true): rgb = 0x22af6c
        case (.warning?, false, false): rgb = 0x906009
        case (.warning?, false, true): rgb = 0xd6a328
        case (.critical?, false, false): rgb = 0xbc3934
        case (.critical?, false, true): rgb = 0xe05249
        case (.normal?, true, _): rgb = 0x54d995
        case (.warning?, true, _): rgb = 0xf1c451
        case (.critical?, true, _): rgb = 0xff7a70
        case (nil, true, _): rgb = 0xa1abb9
        case (nil, false, _): rgb = fill ? 0x8b939e : 0x626d7b
        }
        return NSColor(srgbRed: CGFloat((rgb >> 16) & 255) / 255, green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
    /// Plain ink while normal or unknown; the level's colour once it is not.
    static func ink(_ level: MetricLevel?, dark: Bool) -> NSColor {
        level == .warning || level == .critical ? color(level, dark: dark, fill: !dark) : dark ? NSColor(white: 1, alpha: 0.95) : NSColor(white: 0, alpha: 0.86)
    }

    // Prepared colour bitmap: menu-bar replicas reuse it without invoking a drawing handler.
    static func image(_ values: Values) -> NSImage {
        let size = size(for: values)
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                      hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        bitmap.size = size
        let context = NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext
        // NSGraphicsContext already applies bitmap.size's 2× backing scale.
        draw(values, in: context)
        let image = NSImage(size: size)
        image.addRepresentation(bitmap)
        image.isTemplate = false
        return image
    }
    static func image(snapshot: MetricsSnapshot?, sessions: SessionSummary, dark: Bool = false) -> NSImage { image(Values(snapshot: snapshot, sessions: sessions, dark: dark)) }

    static func draw(_ values: Values, in context: CGContext) {
        let plain = ink(nil, dark: values.dark), middle = height / 2, base: CGFloat = 4.5
        func text(_ string: String, x: CGFloat, width: CGFloat, font: NSFont = font, baseline: CGFloat = base, color: NSColor, right: Bool = false) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color]))
            let real = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)), scale = min(1, width / max(1, real))
            context.saveGState()
            context.translateBy(x: right ? x + width - real * scale : x, y: baseline); context.scaleBy(x: scale, y: 1)
            context.textPosition = .zero; CTLineDraw(line, context)
            context.restoreGState()
        }
        func ringAt(_ x: CGFloat, _ percent: Int?, _ color: NSColor) {
            let line: CGFloat = 2.2, radius = (ring - line) / 2, center = CGPoint(x: x + ring / 2, y: middle)
            context.saveGState(); context.setLineWidth(line); context.setLineCap(.round)
            context.setStrokeColor(color.withAlphaComponent(color.alphaComponent * 0.32).cgColor)
            if percent == nil { context.setLineDash(phase: 0, lengths: [2, 3.4]) }
            context.addArc(center: center, radius: radius, startAngle: 0, endAngle: 2 * .pi, clockwise: false); context.strokePath()
            if let percent, percent > 0 {
                context.setStrokeColor(color.cgColor)
                context.addArc(center: center, radius: radius, startAngle: .pi / 2, endAngle: .pi / 2 - 2 * .pi * CGFloat(min(100, percent)) / 100, clockwise: true); context.strokePath()
            }
            context.restoreGState()
        }
        func barAt(_ x: CGFloat, _ y: CGFloat, _ steps: Int?, _ color: NSColor) {
            let frame = CGRect(x: x, y: y, width: bar.width, height: bar.height)
            context.setFillColor(color.withAlphaComponent(color.alphaComponent * 0.32).cgColor)
            context.addPath(CGPath(roundedRect: frame, cornerWidth: bar.height / 2, cornerHeight: bar.height / 2, transform: nil)); context.fillPath()
            guard let steps, steps > 0 else { return }
            context.saveGState()
            context.addPath(CGPath(roundedRect: frame, cornerWidth: bar.height / 2, cornerHeight: bar.height / 2, transform: nil)); context.clip()
            context.setFillColor(color.cgColor); context.fill(CGRect(x: x, y: y, width: max(2, CGFloat(steps) / 2), height: bar.height))
            context.restoreGState()
        }
        func star(_ center: CGPoint, _ size: CGFloat) {
            let path = CGMutablePath(), inner = size * 0.3
            for i in 0..<8 {
                let angle = CGFloat.pi / 4 * CGFloat(i), r = i % 2 == 0 ? size : inner
                let point = CGPoint(x: center.x + cos(angle) * r, y: center.y + sin(angle) * r)
                i == 0 ? path.move(to: point) : path.addLine(to: point)
            }
            path.closeSubpath(); context.addPath(path); context.fillPath()
        }
        func group(_ value: Group, x start: CGFloat) {
            var x = start
            if !value.name.isEmpty { let width = textWidth(value.name, tagFont); text(value.name, x: x, width: width, font: tagFont, baseline: 5.8, color: plain.withAlphaComponent(0.6)); x += width + 4 }
            let cpu = ink(value.cpuLevel, dark: values.dark)
            ringAt(x, value.cpuPoints, cpu); x += ring + 4
            text(value.cpuText, x: x, width: percentWidth(value.cpuText), color: cpu); x += percentWidth(value.cpuText) + 7
            barAt(x, middle + 1, value.memorySteps, ink(value.memoryLevel, dark: values.dark))
            barAt(x, middle - 1 - bar.height, value.diskSteps, ink(value.diskLevel, dark: values.dark)); x += bar.width + 8
            context.setFillColor(plain.cgColor)
            star(CGPoint(x: x + 4.5, y: middle - 0.5), 5); star(CGPoint(x: x + 9.3, y: middle + 4), 2.4); x += 14
            text(value.ratio, x: x, width: textWidth(value.ratio, font), color: plain)
        }
        var x: CGFloat = 1
        for value in [values.air, values.mini].compactMap({ $0 }) { group(value, x: x); x += groupWidth(value) + gap }
        if let power = values.power {
            let color = ink(power.level, dark: values.dark)
            context.setFillColor(color.cgColor)
            let bolt = CGMutablePath()
            for (i, p) in [(5.2, 12.0), (0.6, 5.4), (3.2, 5.4), (2.6, 0.0), (7.4, 7.0), (4.6, 7.0)].enumerated() {
                let point = CGPoint(x: x + CGFloat(p.0), y: middle - 6 + CGFloat(p.1))
                i == 0 ? bolt.move(to: point) : bolt.addLine(to: point)
            }
            bolt.closeSubpath(); context.addPath(bolt); context.fillPath()
            text(power.voltsText, x: x + 11, width: voltWidth, color: color); x += powerWidth + gap
        }
        guard let clock = values.clock else { return }
        text(clockTag, x: x, width: clockTagWidth, font: tagFont, baseline: 5.8, color: plain.withAlphaComponent(0.6))
        text(clock, x: x + clockTagWidth + 4, width: clockWidth - clockTagWidth - 4, color: plain)
    }
}
