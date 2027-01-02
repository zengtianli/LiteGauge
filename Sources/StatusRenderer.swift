import AppKit
import CoreText

/// The picture in the menu bar (2027-01-02): three upright bars that fill from the bottom like Control Center's sliders, with
/// the percentage written inside like the iPhone battery: processor, memory, disk. Then the AI sessions, working over open,
/// and when it is on the UTC+8 clock. Green while normal, yellow and red once a level is reached; the width never moves.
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

    /// As high as the system's own items; the bars stand on whole points, so a 1× screen shows clean edges.
    static let height: CGFloat = 22, bar = NSSize(width: 18, height: 20), barGap: CGFloat = 3, aiGap: CGFloat = 5, gap: CGFloat = 10
    private static let numberFont = NSFont.systemFont(ofSize: 11, weight: .bold), hundredFont = NSFont.systemFont(ofSize: 9, weight: .bold)
    private static let percentFont = NSFont.systemFont(ofSize: 8, weight: .bold), aiFont = NSFont.monospacedDigitSystemFont(ofSize: 10, weight: .semibold)
    private static let aiWidth = textWidth("88", aiFont)
    private static func nameWidth(_ group: Group) -> CGFloat { group.name.isEmpty ? 0 : textWidth(group.name, tagFont) + 4 }
    static func groupWidth(_ group: Group) -> CGFloat { nameWidth(group) + bar.width * 3 + barGap * 2 + aiGap + aiWidth }
    static func size(for values: Values) -> NSSize {
        var widths = [values.air, values.mini].compactMap { $0 }.map(groupWidth)
        if values.clock != nil { widths.append(clockWidth) }
        return NSSize(width: widths.reduce(0, +) + CGFloat(max(0, widths.count - 1)) * gap, height: height)
    }

    /// One bar: the whole percentage that is written in it, which also sets how far it is filled, and its level.
    struct Part: Equatable {
        let points: Int?
        let level: MetricLevel?
        init(_ percent: Double?, _ level: MetricLevel?) { points = StatusJitter.points(percent).map { min(100, max(0, $0)) }; self.level = level }
    }

    /// Only visible changes produce another bitmap: the written numbers, levels, ratio and appearance.
    struct Group: Equatable {
        /// Named only when both machines are shown.
        var name = ""
        let cpu, memory, disk: Part
        let ratio: String
        init(name: String = "", resources: MiniResources, sessions: SessionSummary) {
            self.name = name
            cpu = Part(resources.cpuPercent, resources.cpuLevel)
            memory = Part(resources.memoryPercent, resources.memoryLevel)
            disk = Part(resources.diskUsedPercent, resources.diskLevel)
            ratio = sessions.menuBarRatio
        }
        func change(from shown: Group) -> StatusChange {
            guard name == shown.name, cpu.level == shown.cpu.level, memory.level == shown.memory.level, disk.level == shown.disk.level, ratio == shown.ratio else { return .state }
            // The disk is read once a minute and does not wobble, so its number follows every step.
            return .most([.number(shown.cpu.points, cpu.points), .number(shown.memory.points, memory.points), .bar(shown.disk.points, disk.points)])
        }
    }
    struct Values: Equatable {
        let air: Group?
        let mini: Group?
        let clock: String?
        let dark: Bool
        var ratio: String { mini?.ratio ?? air?.ratio ?? "—" }
        /// air nil = Air group hidden; showsMini false = Mini group hidden; showsClock false = no clock.
        /// With everything switched off the Mini group stays, so the status item never disappears.
        init(air: MiniResources? = nil, mini: MiniResources, showsMini: Bool = true, sessions: SessionSummary, dark: Bool,
             showsClock: Bool = true, now: Date = Date()) {
            let keepMini = showsMini || (air == nil && !showsClock)
            self.air = air.map { Group(name: "Air", resources: $0, sessions: sessions.forHost("air")) }
            self.mini = keepMini ? Group(name: air == nil ? "" : "Mini", resources: mini, sessions: sessions.forHost("mini")) : nil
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
            return .most([part(air, shown.air) { $0.change(from: $1) }, part(mini, shown.mini) { $0.change(from: $1) }])
        }
        /// Explicit one-machine fixture helper; production reads the Mini slot above.
        init(snapshot: MetricsSnapshot?, sessions: SessionSummary, dark: Bool, now: Date = Date()) {
            self.init(mini: .local(snapshot), sessions: SessionSummary(hosts: ["mini": sessions]), dark: dark, now: now)
        }
    }

    static func isDark(_ appearance: NSAppearance) -> Bool { appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua }

    private static func rgb(_ hex: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    /// Apple's system green, yellow and red, as a dark and as a light menu bar show them; grey when the level is not known.
    static func color(_ level: MetricLevel?, dark: Bool) -> NSColor {
        switch level {
        case .normal?: return rgb(dark ? 0x30d158 : 0x34c759)
        case .warning?: return rgb(dark ? 0xffd600 : 0xffcc00)
        case .critical?: return rgb(dark ? 0xff4245 : 0xff383c)
        case nil: return rgb(0x8e8e93)
        }
    }
    static func ink(dark: Bool) -> NSColor { dark ? NSColor(white: 1, alpha: 0.95) : NSColor(white: 0, alpha: 0.86) }
    static func aiColor(dark: Bool) -> NSColor { rgb(dark ? 0xcdbcff : 0x6a48dd) }

    // Prepared colour bitmaps, one for 2× and one for 1× screens: menu-bar replicas reuse them without invoking a drawing handler.
    static func image(_ values: Values) -> NSImage {
        let size = size(for: values), image = NSImage(size: size)
        for scale: CGFloat in [2, 1] {
            let blank = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(height * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let bitmap = blank.retagging(with: .sRGB) ?? blank
            bitmap.size = size
            // NSGraphicsContext already applies the backing scale that bitmap.size implies.
            draw(values, in: NSGraphicsContext(bitmapImageRep: bitmap)!.cgContext, scale: scale)
            image.addRepresentation(bitmap)
        }
        image.isTemplate = false
        return image
    }
    static func image(snapshot: MetricsSnapshot?, sessions: SessionSummary, dark: Bool = false) -> NSImage { image(Values(snapshot: snapshot, sessions: sessions, dark: dark)) }

    /// Distances are from the top, in points; text starts on a whole pixel.
    private static func draw(_ values: Values, in context: CGContext, scale: CGFloat) {
        let dark = values.dark, plain = ink(dark: dark)
        // The system's own weight for small type; without it the digits come out thin.
        context.setAllowsFontSmoothing(true); context.setShouldSmoothFonts(true)
        func snap(_ value: CGFloat) -> CGFloat { (value * scale).rounded() / scale }
        func fill(_ color: NSColor, x: CGFloat, top: CGFloat, width: CGFloat, height h: CGFloat) {
            context.setFillColor(color.cgColor); context.fill(CGRect(x: x, y: height - top - h, width: width, height: h))
        }
        func text(_ string: String, x: CGFloat, baseline: CGFloat, font: NSFont, color: NSColor, kern: CGFloat = 0, width: CGFloat? = nil) {
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: font, .foregroundColor: color, .kern: kern]))
            let real = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - kern, squeeze = width.map { min(1, $0 / max(1, real)) } ?? 1
            context.saveGState()
            context.translateBy(x: snap(width == nil ? x - real / 2 : x), y: height - baseline); context.scaleBy(x: squeeze, y: 1)
            context.textPosition = .zero; CTLineDraw(line, context)
            context.restoreGState()
        }
        func barAt(_ x: CGFloat, _ part: Part) {
            let middle = x + bar.width / 2, top = (height - bar.height) / 2
            context.saveGState()
            context.addPath(CGPath(roundedRect: CGRect(x: x, y: top, width: bar.width, height: bar.height), cornerWidth: 5, cornerHeight: 5, transform: nil)); context.clip()
            guard let points = part.points else {
                fill(plain.withAlphaComponent(dark ? 0.2 : 0.35), x: x, top: top, width: bar.width, height: bar.height)
                fill(NSColor(white: 1, alpha: 0.85), x: middle - 3, top: 10, width: 6, height: 2)
                return context.restoreGState()
            }
            let color = StatusRenderer.color(part.level, dark: dark)
            // White digits need something under the pale upper part on a light menu bar.
            if !dark { fill(NSColor(white: 0, alpha: 0.34), x: x, top: top, width: bar.width, height: bar.height) }
            fill(color.withAlphaComponent(dark ? 0.38 : 0.42), x: x, top: top, width: bar.width, height: bar.height)
            let filled = points == 100 ? bar.height : points == 0 ? 0 : min(bar.height - 1, max(2, snap(bar.height * CGFloat(points) / 100)))
            fill(color, x: x, top: top + bar.height - filled, width: bar.width, height: filled)
            context.restoreGState()
            let digits = part.level == .warning ? rgb(0x1c1600) : .white
            if points == 100 { text("100", x: middle, baseline: 11, font: hundredFont, color: digits, kern: -0.4) }
            else { text(String(points), x: middle, baseline: 12, font: numberFont, color: digits) }
            text("%", x: middle, baseline: 19, font: percentFont, color: digits.withAlphaComponent(0.9))
        }
        func sessionsAt(_ x: CGFloat, _ ratio: String) {
            let parts = ratio.split(separator: "/").map(String.init), middle = x + aiWidth / 2
            guard parts.count == 2 else { return fill(plain.withAlphaComponent(0.67), x: middle - 3, top: 10, width: 6, height: 2) }
            let color = aiColor(dark: dark)
            // Two digits fit; a longer count is squeezed into the same column.
            func count(_ string: String, _ baseline: CGFloat) {
                string.count > 2 ? text(string, x: x, baseline: baseline, font: aiFont, color: color, width: aiWidth) : text(string, x: middle, baseline: baseline, font: aiFont, color: color)
            }
            count(parts[0], 9)
            fill(color.withAlphaComponent(0.5), x: middle - 5, top: 11, width: 10, height: 1)
            count(parts[1], 20)
        }
        var x: CGFloat = 0
        for value in [values.air, values.mini].compactMap({ $0 }) {
            if !value.name.isEmpty { text(value.name, x: x, baseline: 14, font: tagFont, color: plain.withAlphaComponent(0.6), width: nameWidth(value) - 4) }
            var left = x + nameWidth(value)
            for part in [value.cpu, value.memory, value.disk] { barAt(left, part); left += bar.width + barGap }
            sessionsAt(left - barGap + aiGap, value.ratio)
            x += groupWidth(value) + gap
        }
        guard let clock = values.clock else { return }
        let line = height - snap(6.4)
        text(clockTag, x: x, baseline: line - 1, font: tagFont, color: plain.withAlphaComponent(0.6), width: clockTagWidth)
        text(clock, x: x + clockTagWidth + 4, baseline: line, font: font, color: plain, width: clockWidth - clockTagWidth - 4)
    }
}
