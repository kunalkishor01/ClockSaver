import ScreenSaver
import AppKit
import Darwin

// MARK: - System stats (CPU / RAM / top processes)

struct ProcInfo { let pid: Int32; let name: String; let cpu: Double; let memMB: Double }

final class SysStats {
    private var prevCPU: [UInt32] = []
    private var prevProcTimes: [Int32: UInt64] = [:]
    private var lastSample = Date.distantPast
    private let timebase: Double = {
        var tb = mach_timebase_info_data_t(); mach_timebase_info(&tb)
        return Double(tb.numer) / Double(tb.denom)
    }()
    private(set) var cpuPercent: Double = 0
    private(set) var memUsedGB: Double = 0
    let memTotalGB: Double = Double(ProcessInfo.processInfo.physicalMemory) / 1_073_741_824
    private(set) var top: [ProcInfo] = []
    private(set) var procError = false

    @discardableResult func sampleIfNeeded() -> Bool {
        let now = Date()
        let dt = now.timeIntervalSince(lastSample)
        guard dt >= 2 else { return false }
        lastSample = now
        sampleCPU(); sampleMem(); sampleProcs(dt: dt)
        return true
    }

    private func sampleCPU() {
        var numCPU: natural_t = 0
        var info: processor_info_array_t? = nil
        var count: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &numCPU, &info, &count) == KERN_SUCCESS,
              let info = info else { return }
        var ticks = [UInt32](repeating: 0, count: Int(count))
        for i in 0..<Int(count) { ticks[i] = UInt32(bitPattern: info[i]) }
        vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(count) * vm_size_t(MemoryLayout<integer_t>.size))
        if prevCPU.count == ticks.count {
            var busy = 0.0, total = 0.0
            for c in 0..<Int(numCPU) {
                let b = c * Int(CPU_STATE_MAX)
                let u = Double(ticks[b + Int(CPU_STATE_USER)]   &- prevCPU[b + Int(CPU_STATE_USER)])
                let s = Double(ticks[b + Int(CPU_STATE_SYSTEM)] &- prevCPU[b + Int(CPU_STATE_SYSTEM)])
                let n = Double(ticks[b + Int(CPU_STATE_NICE)]   &- prevCPU[b + Int(CPU_STATE_NICE)])
                let i = Double(ticks[b + Int(CPU_STATE_IDLE)]   &- prevCPU[b + Int(CPU_STATE_IDLE)])
                busy += u + s + n; total += u + s + n + i
            }
            if total > 0 { cpuPercent = busy / total * 100 }
        }
        prevCPU = ticks
    }

    private func sampleMem() {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let kr = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return }
        let page = Double(vm_kernel_page_size)
        let used = (Double(stats.active_count) + Double(stats.wire_count) + Double(stats.compressor_page_count)) * page
        memUsedGB = used / 1_073_741_824
    }

    private func sampleProcs(dt: TimeInterval) {
        let need = proc_listpids(UInt32(PROC_ALL_PIDS), 0, nil, 0)
        guard need > 0 else { procError = true; return }
        var pids = [pid_t](repeating: 0, count: Int(need) / MemoryLayout<pid_t>.size + 64)
        let got = proc_listpids(UInt32(PROC_ALL_PIDS), 0, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        let cnt = Int(got) / MemoryLayout<pid_t>.size
        var newTimes: [Int32: UInt64] = [:]
        var list: [ProcInfo] = []
        let sz = Int32(MemoryLayout<proc_taskinfo>.size)
        for i in 0..<cnt {
            let pid = pids[i]; if pid <= 0 { continue }
            var ti = proc_taskinfo()
            let r = withUnsafeMutablePointer(to: &ti) { proc_pidinfo(pid, PROC_PIDTASKINFO, 0, UnsafeMutableRawPointer($0), sz) }
            guard r == sz else { continue }
            let t = ti.pti_total_user &+ ti.pti_total_system
            newTimes[pid] = t
            var cpu = 0.0
            if let p = prevProcTimes[pid], t >= p { cpu = Double(t - p) * timebase / 1e9 / dt * 100 }
            var nameBuf = [CChar](repeating: 0, count: 256)
            proc_name(pid, &nameBuf, UInt32(nameBuf.count))
            let name = String(cString: nameBuf)
            list.append(ProcInfo(pid: pid, name: name.isEmpty ? "pid \(pid)" : name, cpu: cpu, memMB: Double(ti.pti_resident_size) / 1_048_576))
        }
        prevProcTimes = newTimes
        procError = list.isEmpty
        if !prevProcTimes.isEmpty { top = Array(list.sorted { $0.cpu > $1.cpu }.prefix(6)) }
    }
}

// MARK: - Screen saver view (Bento design)

@objc(ClockSaverView)
class ClockSaverView: ScreenSaverView {
    override var isFlipped: Bool { true }

    private let stats = SysStats()
    private var history: [Double] = []      // CPU %, one sample every 2s, newest last
    private var sampleCount = 0

    private let host: String = {
        var h = ProcessInfo.processInfo.hostName.lowercased()
        if h.hasSuffix(".local") { h = String(h.dropLast(6)) }
        return NSUserName() + "@" + h
    }()

    private static func fmt(_ f: String) -> DateFormatter {
        let d = DateFormatter(); d.locale = Locale(identifier: "en_US_POSIX"); d.dateFormat = f; return d
    }
    private let timeFmt = ClockSaverView.fmt("HH:mm")
    private let secFmt = ClockSaverView.fmt("ss")
    private let dayFmt = ClockSaverView.fmt("EEEE")
    private let monthFmt = ClockSaverView.fmt("MMMM")
    private let dayNumFmt = ClockSaverView.fmt("d")
    private let dateFmt = ClockSaverView.fmt("d MMMM yyyy")

    private enum C {
        static func hex(_ v: UInt32, _ a: CGFloat = 1) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: a)
        }
        static let bg = C.hex(0x0A0A0C)
        static let tile = C.hex(0x151518)
        static let text = C.hex(0xF3F3F5)
        static let label = C.hex(0x96969E)
        static let soft = C.hex(0xC9C9CF)
        static let row = C.hex(0xDDDDE2)
        static let coral = C.hex(0xFF6B4A)
        static let coralSoft = C.hex(0xFF8A6E)
        static let onCoral = C.hex(0x1A0A05)
        static let track = C.hex(0x26262B)
    }

    private enum Face { case sans, digits, mono }

    override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        animationTimeInterval = 0.25
    }
    required init?(coder: NSCoder) { super.init(coder: coder); animationTimeInterval = 0.25 }

    // MARK: text helpers

    private func font(_ size: CGFloat, _ w: NSFont.Weight, _ f: Face) -> NSFont {
        switch f {
        case .sans: return NSFont.systemFont(ofSize: size, weight: w)
        case .digits: return NSFont.monospacedDigitSystemFont(ofSize: size, weight: w)
        case .mono: return NSFont.monospacedSystemFont(ofSize: size, weight: w)
        }
    }

    /// Draws `s` with its baseline at `base`. Returns the drawn width.
    @discardableResult
    private func putBase(_ s: String, x: CGFloat, base: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular,
                         color: NSColor, kern: CGFloat = 0, face: Face = .sans, right: Bool = false) -> CGFloat {
        let f = font(size, weight, face)
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color, .kern: kern])
        let w = max(0, a.size().width - kern)
        let px = right ? x - w : x
        a.draw(at: NSPoint(x: px, y: base - f.ascender))
        return w
    }

    /// Draws `s` with the top of its capital letters at `cap`. Returns the drawn width.
    @discardableResult
    private func put(_ s: String, x: CGFloat, cap: CGFloat, size: CGFloat, weight: NSFont.Weight = .regular,
                     color: NSColor, kern: CGFloat = 0, face: Face = .sans, right: Bool = false) -> CGFloat {
        let f = font(size, weight, face)
        return putBase(s, x: x, base: cap + f.capHeight, size: size, weight: weight, color: color, kern: kern, face: face, right: right)
    }

    private func capHeight(_ size: CGFloat, _ w: NSFont.Weight, _ f: Face = .sans) -> CGFloat { font(size, w, f).capHeight }

    private func tile(_ r: NSRect, _ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: r, xRadius: 28, yRadius: 28).fill()
    }

    private func label(_ s: String, x: CGFloat, cap: CGFloat, color: NSColor = C.label, weight: NSFont.Weight = .regular) {
        put(s.uppercased(), x: x, cap: cap, size: 12, weight: weight, color: color, kern: 4)
    }

    // MARK: drawing

    override func draw(_ rect: NSRect) {
        let b = bounds
        C.bg.setFill(); b.fill()
        let u = min(b.width / 1440.0, b.height / 900.0)
        guard u > 0 else { return }
        NSGraphicsContext.saveGraphicsState()
        let t = NSAffineTransform()
        t.translateX(by: (b.width - 1440.0 * u) / 2, yBy: (b.height - 900.0 * u) / 2)
        t.scale(by: u)
        t.concat()
        drawBoard()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Everything below is laid out on a fixed 1440 x 900 board.
    private func drawBoard() {
        let now = Date()
        let colW: CGFloat = 321, rowH: CGFloat = 764.0 / 3.0, gap: CGFloat = 20
        func cx(_ i: Int) -> CGFloat { 48 + CGFloat(i) * (colW + gap) }
        func ry(_ j: Int) -> CGFloat { 48 + CGFloat(j) * (rowH + gap) }
        let wide = colW * 2 + gap, tall = rowH * 2 + gap

        // ---- clock tile ----
        let clock = NSRect(x: cx(0), y: ry(0), width: wide, height: tall)
        tile(clock, C.tile)
        label(dayFmt.string(from: now), x: clock.minX + 34, cap: clock.minY + 36)
        put(host, x: clock.maxX - 34, cap: clock.minY + 36, size: 12, color: C.label, face: .mono, right: true)
        let timeCap = capHeight(196, .semibold, .digits)
        put(timeFmt.string(from: now), x: clock.minX + 28, cap: clock.midY - timeCap / 2, size: 196, weight: .semibold,
            color: C.text, kern: -8, face: .digits)
        putBase(dateFmt.string(from: now), x: clock.minX + 34, base: clock.maxY - 38, size: 26, weight: .medium, color: C.soft)

        // ---- date tile ----
        let date = NSRect(x: cx(2), y: ry(0), width: colW, height: rowH)
        tile(date, C.coral)
        label(monthFmt.string(from: now), x: date.minX + 26, cap: date.minY + 28, color: C.onCoral, weight: .semibold)
        putBase(dayNumFmt.string(from: now), x: date.minX + 22, base: date.maxY - 28, size: 130, weight: .heavy,
                color: C.onCoral, kern: -5, face: .digits)

        // ---- CPU tile ----
        let cpuT = NSRect(x: cx(3), y: ry(0), width: colW, height: rowH)
        tile(cpuT, C.tile)
        label("CPU", x: cpuT.minX + 26, cap: cpuT.minY + 28)
        let n = 30, barGap: CGFloat = 4
        let gx = cpuT.minX + 26, gw = colW - 52, gh: CGFloat = 70, gBottom = cpuT.midY + 16
        let bw = (gw - CGFloat(n - 1) * barGap) / CGFloat(n)
        let peak = max(history.max() ?? 0, 25)
        for i in 0..<n {
            let hi = i - (n - history.count)
            var h: CGFloat = 4
            var color = C.track
            if hi >= 0 {
                h = max(4, CGFloat(history[hi] / peak) * gh)
                color = C.coral.withAlphaComponent(0.35 + CGFloat(i) / CGFloat(n) * 0.65)
            }
            color.setFill()
            NSBezierPath(roundedRect: NSRect(x: gx + CGFloat(i) * (bw + barGap), y: gBottom - h, width: bw, height: h),
                         xRadius: 2, yRadius: 2).fill()
        }
        let cpuBase = cpuT.maxY - 28
        let cw = putBase(String(Int(stats.cpuPercent.rounded())), x: cpuT.minX + 26, base: cpuBase, size: 52, weight: .bold,
                         color: C.text, face: .digits)
        putBase("%", x: cpuT.minX + 26 + cw + 8, base: cpuBase, size: 22, weight: .semibold, color: C.label)

        // ---- memory tile ----
        let mem = NSRect(x: cx(2), y: ry(1), width: colW, height: rowH)
        tile(mem, C.tile)
        let center = NSPoint(x: mem.minX + 26 + 60, y: mem.midY)
        let ring = NSBezierPath()
        ring.appendArc(withCenter: center, radius: 50, startAngle: 0, endAngle: 360)
        ring.lineWidth = 12
        C.track.setStroke(); ring.stroke()
        let frac = max(0, min(1, stats.memUsedGB / max(stats.memTotalGB, 1)))
        if frac > 0.005 {
            let arc = NSBezierPath()
            arc.appendArc(withCenter: center, radius: 50, startAngle: -90, endAngle: -90 + 360 * CGFloat(frac), clockwise: false)
            arc.lineWidth = 12
            arc.lineCapStyle = .round
            C.text.setStroke(); arc.stroke()
        }
        let mx = center.x + 60 + 22
        label("Memory", x: mx, cap: mem.midY - 44)
        put(String(format: "%.1f", stats.memUsedGB), x: mx, cap: mem.midY - 14, size: 40, weight: .bold, color: C.text, face: .digits)
        put(String(format: "of %.0f GB", stats.memTotalGB), x: mx, cap: mem.midY + 32, size: 15, color: C.label)

        // ---- uptime tile ----
        let upT = NSRect(x: cx(3), y: ry(1), width: colW, height: rowH)
        tile(upT, C.tile)
        label("Uptime", x: upT.minX + 26, cap: upT.minY + 28)
        let up = Int(ProcessInfo.processInfo.systemUptime)
        let d = up / 86400, h = (up % 86400) / 3600, m = (up % 3600) / 60
        let upStr = d > 0 ? "\(d)d \(h)h" : (h > 0 ? "\(h)h \(m)m" : "\(m)m")
        put(upStr, x: upT.minX + 26, cap: upT.midY - capHeight(52, .bold) / 2, size: 52, weight: .bold, color: C.text, face: .digits)
        putBase("\(ProcessInfo.processInfo.activeProcessorCount) cores · online", x: upT.minX + 26, base: upT.maxY - 28,
                size: 13, color: C.label, face: .mono)

        // ---- processes tile ----
        let pr = NSRect(x: cx(0), y: ry(2), width: wide, height: rowH)
        tile(pr, C.tile)
        label("Top processes", x: pr.minX + 26, cap: pr.minY + 28)
        var py = pr.minY + 60
        if stats.top.isEmpty {
            put(stats.procError ? "process list unavailable" : "sampling…", x: pr.minX + 26, cap: py, size: 16, color: C.label)
        } else {
            for p in stats.top.prefix(5) {
                let name = p.name.count > 44 ? String(p.name.prefix(43)) + "…" : p.name
                put(name, x: pr.minX + 26, cap: py, size: 16, color: C.row)
                put(String(format: "%.1f%%", p.cpu), x: pr.maxX - 26, cap: py, size: 16, weight: .semibold, color: C.coralSoft,
                    face: .digits, right: true)
                py += 30
            }
        }

        // ---- seconds tile ----
        let sc = NSRect(x: cx(2), y: ry(2), width: wide, height: rowH)
        tile(sc, C.tile)
        label("Seconds", x: sc.minX + 26, cap: sc.minY + 28)
        let ticksTop = sc.maxY - 26 - 22
        let secCap = capHeight(96, .bold, .digits)
        let secMid = (sc.minY + 42 + ticksTop) / 2
        put(secFmt.string(from: now), x: sc.minX + 22, cap: secMid - secCap / 2, size: 96, weight: .bold, color: C.text,
            kern: -3, face: .digits)
        let sec = Calendar.current.component(.second, from: now)
        let tw = (wide - 52 - 59 * 4) / 60
        for i in 0..<60 {
            (i <= sec ? C.coral : C.track).setFill()
            NSBezierPath(roundedRect: NSRect(x: sc.minX + 26 + CGFloat(i) * (tw + 4), y: ticksTop, width: tw, height: 22),
                         xRadius: 2, yRadius: 2).fill()
        }
    }

    override func animateOneFrame() {
        if stats.sampleIfNeeded() {
            sampleCount += 1
            if sampleCount > 1 {            // the first sample has no previous reading to diff against
                history.append(stats.cpuPercent)
                if history.count > 30 { history.removeFirst(history.count - 30) }
            }
        }
        needsDisplay = true
    }

    override var hasConfigureSheet: Bool { false }
}
