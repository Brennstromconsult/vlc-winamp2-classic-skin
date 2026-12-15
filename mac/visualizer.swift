// MilkDrop for the skin: libprojectM (the open MilkDrop-compatible engine) drawn inside the skin's
// "Winamp Video" window frame, fed with VLC's sound through a Core Audio process tap.
import AppKit
import CoreAudio

let projectMShare: String = {
    for p in ["/opt/homebrew/opt/projectm/share/projectM", "/usr/local/opt/projectm/share/projectM"]
    where FileManager.default.fileExists(atPath: p + "/presets") { return p }
    return ""
}()

// ---------------------------------------------------------------- VLC's sound
// Taps one process (VLC) only; macOS asks once for permission to record system audio.
final class AudioTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "vlcwinamp.tap")
    private let lock = NSLock()
    private var pending: [Float] = []          // interleaved stereo, waiting for the next drawn frame
    private(set) var pid: pid_t = 0
    private(set) var note = ""
    var running: Bool { procID != nil }

    private func global(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }
    private func outputUID() -> String? {
        var dev = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var addr = global(kAudioHardwarePropertyDefaultOutputDevice)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &dev) == noErr else { return nil }
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        addr = global(kAudioDevicePropertyDeviceUID)
        guard AudioObjectGetPropertyData(dev, &addr, 0, nil, &size, &uid) == noErr, let u = uid else { return nil }
        return u.takeRetainedValue() as String
    }

    @discardableResult
    func start(pid target: pid_t) -> Bool {
        stop()
        pid = target
        var p = target
        var obj = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = global(kAudioHardwarePropertyTranslatePIDToProcessObject)
        let e1 = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, UInt32(MemoryLayout<pid_t>.size), &p, &size, &obj)
        guard e1 == noErr, obj != kAudioObjectUnknown else { note = "VLC has no audio yet (\(e1))"; return false }
        guard let out = outputUID() else { note = "no output device"; return false }

        let desc = CATapDescription(stereoMixdownOfProcesses: [obj])
        desc.uuid = UUID()
        desc.isPrivate = true
        desc.muteBehavior = .unmuted
        let e2 = AudioHardwareCreateProcessTap(desc, &tapID)
        guard e2 == noErr else { note = "tap refused (\(e2))"; tapID = AudioObjectID(kAudioObjectUnknown); return false }

        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "VLC Winamp Skin tap",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: out,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: out]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: desc.uuid.uuidString]],
        ]
        let e3 = AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID)
        guard e3 == noErr else { note = "aggregate device refused (\(e3))"; stop(); return false }

        var id: AudioDeviceIOProcID?
        let e4 = AudioDeviceCreateIOProcIDWithBlock(&id, aggID, queue) { [weak self] _, inData, _, _, _ in
            guard let self = self else { return }
            let list = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inData))
            var out: [Float] = []
            if list.count == 1, let d = list[0].mData {                      // interleaved
                let ch = max(1, Int(list[0].mNumberChannels))
                let n = Int(list[0].mDataByteSize) / MemoryLayout<Float>.size / ch
                let f = d.assumingMemoryBound(to: Float.self)
                out.reserveCapacity(n * 2)
                for i in 0..<n { out.append(f[i * ch]); out.append(f[i * ch + (ch > 1 ? 1 : 0)]) }
            } else if list.count >= 2, let l = list[0].mData, let r = list[1].mData {   // one buffer per channel
                let n = Int(min(list[0].mDataByteSize, list[1].mDataByteSize)) / MemoryLayout<Float>.size
                let lf = l.assumingMemoryBound(to: Float.self), rf = r.assumingMemoryBound(to: Float.self)
                out.reserveCapacity(n * 2)
                for i in 0..<n { out.append(lf[i]); out.append(rf[i]) }
            }
            if out.isEmpty { return }
            self.lock.lock()
            self.pending.append(contentsOf: out)
            if self.pending.count > 16384 { self.pending.removeFirst(self.pending.count - 16384) }
            self.lock.unlock()
        }
        guard e4 == noErr, let made = id else { note = "no audio callback (\(e4))"; stop(); return false }
        procID = made
        let e5 = AudioDeviceStart(aggID, made)
        guard e5 == noErr else { note = "tap did not start (\(e5))"; stop(); return false }
        note = "listening to VLC"
        return true
    }
    func stop() {
        if let id = procID, aggID != kAudioObjectUnknown {
            AudioDeviceStop(aggID, id)
            AudioDeviceDestroyIOProcID(aggID, id)
        }
        procID = nil
        if aggID != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(aggID); aggID = AudioObjectID(kAudioObjectUnknown) }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID); tapID = AudioObjectID(kAudioObjectUnknown) }
        lock.lock(); pending.removeAll(); lock.unlock()
    }
    func drain() -> [Float] {
        lock.lock()
        let p = pending
        pending.removeAll(keepingCapacity: true)
        lock.unlock()
        return p
    }
}

// ---------------------------------------------------------------- the picture
final class MilkView: NSOpenGLView {
    unowned let main: SkinView
    let tap = AudioTap()
    var pm: UnsafeMutableRawPointer?
    var timer: Timer?
    var silentFrames = 0
    var frames = 0
    var heard = 0
    var loud = false

    init(main: SkinView) {
        self.main = main
        let attrs: [NSOpenGLPixelFormatAttribute] = [
            UInt32(NSOpenGLPFAAccelerated), UInt32(NSOpenGLPFADoubleBuffer),
            UInt32(NSOpenGLPFAColorSize), 24, UInt32(NSOpenGLPFAAlphaSize), 8,
            UInt32(NSOpenGLPFAOpenGLProfile), UInt32(NSOpenGLProfileVersion3_2Core), 0,
        ]
        super.init(frame: NSRect(x: 0, y: 0, width: 320, height: 240), pixelFormat: NSOpenGLPixelFormat(attributes: attrs))!
        wantsBestResolutionOpenGLSurface = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var pixelSize: (Int32, Int32) {
        let b = convertToBacking(bounds)
        return (Int32(max(16, b.width)), Int32(max(16, b.height)))
    }
    override func prepareOpenGL() {
        super.prepareOpenGL()
        var swap: GLint = 1
        openGLContext?.setValues(&swap, for: .swapInterval)
        guard pm == nil, !projectMShare.isEmpty else { return }
        openGLContext?.makeCurrentContext()
        let (w, h) = pixelSize
        pm = pm_create(projectMShare + "/presets", projectMShare, w, h)
    }
    override func reshape() {
        super.reshape()
        guard let pm = pm else { return }
        openGLContext?.makeCurrentContext()
        let (w, h) = pixelSize
        pm_resize(pm, w, h)
    }
    func start() {
        if timer != nil { return }
        listen()
        let t = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func stop() {
        timer?.invalidate()
        timer = nil
        tap.stop()
    }
    func listen() {
        if let v = NSRunningApplication.runningApplications(withBundleIdentifier: vlcID).first {
            tap.start(pid: v.processIdentifier)
            NSLog("milkdrop: %@", tap.note)
        }
    }
    func frame() {
        guard let pm = pm else { return }
        frames += 1
        let s = tap.drain()
        // samples that are all zero mean the tap runs but macOS is not letting the sound through
        var peak: Float = 0
        for v in s { peak = max(peak, abs(v)) }
        if !loud && peak > 0.001 { loud = true; NSLog("milkdrop: VLC's sound is coming through, peak %.2f", Double(peak)) }
        heard += s.count
        silentFrames = peak > 0.001 ? 0 : silentFrames + 1
        if silentFrames == 300, main.vlc.state.playing {           // five seconds of a playing VLC and nothing heard
            main.hint = "MILKDROP HEARS NOTHING - ALLOW SYSTEM AUDIO RECORDING FOR THIS APP"
            main.hintUntil = main.tick + 40
        }
        // VLC restarted, the output device changed, or the tap never came up: try again every 3 s while VLC plays
        if frames % 180 == 0, main.vlc.state.playing {
            let now = NSRunningApplication.runningApplications(withBundleIdentifier: vlcID).first?.processIdentifier ?? 0
            if !tap.running || now != tap.pid || silentFrames >= 180 { listen() }
        }
        openGLContext?.makeCurrentContext()
        if !s.isEmpty { s.withUnsafeBufferPointer { pm_add_pcm(pm, $0.baseAddress, Int32(s.count)) } }
        pm_render(pm)
        openGLContext?.flushBuffer()
    }
    var presetName: String {
        guard let pm = pm else { return "" }
        var buf = [CChar](repeating: 0, count: 512)
        return pm_preset_name(pm, &buf, 512) == 1 ? String(cString: buf) : ""
    }
    func announce() {
        var n = presetName
        if n.lowercased().hasSuffix(".milk") { n = String(n.dropLast(5)) }
        main.hint = (pm.map { pm_is_locked($0) == 1 } ?? false ? "LOCKED: " : "") + n.uppercased()
        main.hintUntil = main.tick + 20
        main.redraw()
    }
    func toggleFullScreen() {
        if isInFullScreenMode { exitFullScreenMode(options: nil) }
        else if let scr = window?.screen ?? NSScreen.main { enterFullScreenMode(scr, withOptions: nil) }
        window?.makeFirstResponder(self)
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        if e.clickCount == 2 { toggleFullScreen() } else if !isInFullScreenMode { window?.performDrag(with: e) }
    }
    override func keyDown(with e: NSEvent) {
        guard let pm = pm else { return }
        if e.keyCode == 53 { if isInFullScreenMode { toggleFullScreen() }; return }         // esc
        switch e.keyCode {
        case 124, 49: pm_next(pm); announce(); return
        case 123: pm_previous(pm); announce(); return
        default: break
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "n": pm_next(pm); announce()
        case "p": pm_previous(pm); announce()
        case "r": pm_random(pm); announce()
        case "l": pm_set_locked(pm, pm_is_locked(pm) == 1 ? 0 : 1); announce()
        case "f": toggleFullScreen()
        default: main.keyDown(with: e)
        }
    }
}

// ---------------------------------------------------------------- its window frame, from the skin's video window pieces
final class VideoFrameView: NSView {
    enum VDrag { case none, button(Int), resize(Int, Int, NSPoint) }
    unowned let main: SkinView
    let canvas = Canvas(w: 340, h: 298)
    let milk: MilkView
    var vw = max(250, min(2000, UserDefaults.standard.object(forKey: "mdW") as? Int ?? 340))
    var vh = max(116, min(2000, UserDefaults.standard.object(forKey: "mdH") as? Int ?? 298))
    var drag = VDrag.none
    var dragInside = false
    var scale: Int { main.scale }

    init(main: SkinView) {
        self.main = main
        milk = MilkView(main: main)
        super.init(frame: .zero)
        addSubview(milk)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var buttons: [Btn] {
        [
            Btn(x: vw - 13, y: 3, w: 9, h: 9, up: "pl_close_up", down: "video_close_clicked", act: { [unowned self] in self.main.toggleMilk() }),
            Btn(x: 10, y: vh - 27, w: 13, h: 13, up: nil, down: nil, act: { [unowned self] in self.milk.toggleFullScreen() }),
        ]
    }
    func layoutMilk() {
        let s = CGFloat(scale)
        milk.frame = NSRect(x: 11 * s, y: 38 * s, width: CGFloat(vw - 19) * s, height: CGFloat(vh - 58) * s)
    }
    func applySize() {
        guard let win = window else { return }
        let top = win.frame.maxY
        let size = NSSize(width: vw * scale, height: vh * scale)
        win.setFrame(NSRect(x: win.frame.minX, y: top - size.height, width: size.width, height: size.height), display: true)
        layoutMilk()
        redraw()
    }
    func redraw() { render(); needsDisplay = true }
    func render() {
        canvas.resize(vw, vh)
        canvas.fill(0, 0, vw, vh, 0xFF000000)
        for x in stride(from: 25, to: vw - 25, by: 25) { canvas.draw("video_righttop_up", x, 0) }
        canvas.draw("video_lefttop_up", 0, 0)
        canvas.draw("video_title_up", (vw - 100) / 2, 0)
        canvas.draw("video_rightcorn_up", vw - 25, 0)
        for y in stride(from: 20, to: vh - 38, by: 29) {
            canvas.draw("video_center_left", 0, y)
            canvas.draw("video_center_right", vw - 8, y)
        }
        for x in stride(from: 125, to: vw - 125, by: 25) { canvas.draw("video_center_bottom", x, vh - 38) }
        canvas.draw("video_leftbottom", 0, vh - 38)
        canvas.draw("video_rightbottom", vw - 125, vh - 38)
        for (i, b) in buttons.enumerated() {
            var pressed = false
            if case .button(let j) = drag, j == i, dragInside { pressed = true }
            canvas.draw(b.sprite(pressed: pressed), b.x, b.y)
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .none
        ctx.draw(canvas.image(), in: bounds)
    }
    func skinPoint(_ e: NSEvent) -> (Int, Int) {
        let p = convert(e.locationInWindow, from: nil)
        return (Int(floor(p.x / CGFloat(scale))), Int(floor((bounds.height - p.y) / CGFloat(scale))))
    }
    override func mouseDown(with e: NSEvent) {
        let p = skinPoint(e)
        if let i = buttons.firstIndex(where: { $0.hit(p) }) { drag = .button(i); dragInside = true; redraw(); return }
        if p.0 >= vw - 20 && p.1 >= vh - 20 { drag = .resize(vw, vh, NSEvent.mouseLocation); return }
        window?.performDrag(with: e)
    }
    override func mouseDragged(with e: NSEvent) {
        switch drag {
        case .button(let i): dragInside = i < buttons.count && buttons[i].hit(skinPoint(e)); redraw()
        case .resize(let w0, let h0, let start):
            let now = NSEvent.mouseLocation
            let w = max(250, min(2000, w0 + Int(((now.x - start.x) / CGFloat(scale)).rounded())))
            let h = max(116, min(2000, h0 + Int(((start.y - now.y) / CGFloat(scale)).rounded())))
            if w != vw || h != vh { vw = w; vh = h; applySize() }
        case .none: break
        }
    }
    override func mouseUp(with e: NSEvent) {
        let d = drag
        drag = .none
        if case .button(let i) = d {
            let fire = dragInside
            redraw()
            if fire && i < buttons.count { buttons[i].act() }
            return
        }
        if case .resize = d {
            UserDefaults.standard.set(vw, forKey: "mdW")
            UserDefaults.standard.set(vh, forKey: "mdH")
        }
        redraw()
    }
}
