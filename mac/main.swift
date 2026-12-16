// Winamp2 Classic skin (VLC skins2 theme by Christopher Conley / Baegus, CC BY-NC 3.0)
// drawn as a macOS window that drives the running VLC over AppleScript.
// VLC for macOS has no skins module, so the skin lives in this window instead.
import AppKit

let W = 275, H = 116, SH = 14
let vlcID = "org.videolan.vlc"
let args = CommandLine.arguments
let skinDir: URL = {
    if let i = args.firstIndex(of: "--skin"), i + 1 < args.count { return URL(fileURLWithPath: args[i + 1]) }
    return (Bundle.main.resourceURL ?? URL(fileURLWithPath: ".")).appendingPathComponent("skin")
}()

// ---------------------------------------------------------------- pixels
struct Sheet { let w: Int; let h: Int; var px: [UInt32] }          // bytes R,G,B,A
struct Sprite { let sheet: String; let x: Int; let y: Int; let w: Int; let h: Int }

func loadSheet(_ file: String, key: (Int, Int, Int)) -> Sheet {
    let url = skinDir.appendingPathComponent(file)
    guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
          let img = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
        FileHandle.standardError.write("missing skin image \(url.path)\n".data(using: .utf8)!); exit(1)
    }
    let w = img.width, h = img.height
    var px = [UInt32](repeating: 0, count: w * h)
    px.withUnsafeMutableBytes { buf in
        let ctx = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    }
    for i in 0..<px.count {                                           // the skin's transparent colour
        let p = px[i]
        let r = Int(p & 0xff), g = Int((p >> 8) & 0xff), b = Int((p >> 16) & 0xff)
        if abs(r - key.0) <= 3 && abs(g - key.1) <= 3 && abs(b - key.2) <= 3 { px[i] = 0 }
    }
    return Sheet(w: w, h: h, px: px)
}

final class Skin: NSObject, XMLParserDelegate {
    var sheets: [String: Sheet] = [:]
    var sprites: [String: Sprite] = [:]
    private var cur: String?

    override init() {
        super.init()
        guard let p = XMLParser(contentsOf: skinDir.appendingPathComponent("theme.xml")) else {
            FileHandle.standardError.write("missing theme.xml in \(skinDir.path)\n".data(using: .utf8)!); exit(1)
        }
        p.delegate = self
        p.parse()
        for (id, file) in [("nums", "nums_ex.png"), ("text", "text.png")] {
            sheets[id] = loadSheet(file, key: (0x00, 0xc6, 0xff))
        }
    }
    func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?,
                attributes a: [String: String] = [:]) {
        if el == "Bitmap", let id = a["id"], let f = a["file"] {
            var key = (0x00, 0xc6, 0xff)
            if let c = a["alphacolor"], c.count == 7, let v = Int(c.dropFirst(), radix: 16) {
                key = ((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff)
            }
            let s = loadSheet(f, key: key)
            sheets[id] = s
            sprites[id] = Sprite(sheet: id, x: 0, y: 0, w: s.w, h: s.h)
            cur = id
        } else if el == "SubBitmap", let c = cur, let id = a["id"],
                  let x = Int(a["x"] ?? ""), let y = Int(a["y"] ?? ""),
                  let w = Int(a["width"] ?? ""), let h = Int(a["height"] ?? "") {
            sprites[id] = Sprite(sheet: c, x: x, y: y, w: w, h: h)
        }
    }
    func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
        if el == "Bitmap" { cur = nil }
    }
}

// ---------------------------------------------------------------- VLC
struct VState {
    var running = false, denied = false
    var playing = false, hasItem = false
    var title = ""
    var time = 0, dur = 0, vol = 256
    var path = ""
}

final class VLC {
    var state = VState()
    private let pollScript = NSAppleScript(source: """
    tell application id "\(vlcID)"
      with timeout of 2 seconds
        set p to playing
        set n to ""
        set hasItem to false
        try
          set x to name of current item
          if x is not missing value then
            set n to x as text
            set hasItem to true
          end if
        end try
        set t to 0
        set d to 0
        try
          set y to current time
          set t to y as integer
          set z to duration of current item
          set d to z as integer
        end try
        set v to 256
        try
          set w to audio volume
          set v to w as integer
        end try
        set f to ""
        try
          set q to path of current item
          set f to q as text
        end try
        return {p, hasItem, n, t, d, v, f}
      end timeout
    end tell
    """)

    var isRunning: Bool { !NSRunningApplication.runningApplications(withBundleIdentifier: vlcID).isEmpty }

    func poll() {
        var s = VState()
        s.running = isRunning
        if s.running {
            var err: NSDictionary?
            if let r = pollScript?.executeAndReturnError(&err), r.numberOfItems == 7 {
                s.playing = r.atIndex(1)?.booleanValue ?? false
                s.hasItem = r.atIndex(2)?.booleanValue ?? false
                s.title = r.atIndex(3)?.stringValue ?? ""
                s.time = Int(r.atIndex(4)?.int32Value ?? 0)
                s.dur = Int(r.atIndex(5)?.int32Value ?? 0)
                s.vol = Int(r.atIndex(6)?.int32Value ?? 256)
                s.path = r.atIndex(7)?.stringValue ?? ""
            } else if let n = err?[NSAppleScript.errorNumber] as? Int, n == -1743 {
                s.denied = true
            }
        }
        state = s
    }
    func send(_ cmd: String) {
        guard isRunning else { return }
        var err: NSDictionary?
        NSAppleScript(source: "tell application id \"\(vlcID)\" to \(cmd)")?.executeAndReturnError(&err)
    }
    // VLC's own window is hidden when VLC starts (the skin stands in for it); these bring it back or put it away
    func reopenWindow() { send("reopen") }
    func show() {
        if let app = NSRunningApplication.runningApplications(withBundleIdentifier: vlcID).first {
            reopenWindow()
            app.activate(options: [])
        } else { launch() }
    }
    func hideWindow() -> Int {
        guard isRunning else { return 0 }
        var err: NSDictionary?
        let r = NSAppleScript(source: """
        tell application id "\(vlcID)"
          set ws to (every window whose closeable is true and resizable is true and visible is true)
          repeat with w in ws
            set visible of w to false
          end repeat
          return (count of ws)
        end tell
        """)?.executeAndReturnError(&err)
        return Int(r?.int32Value ?? 0)
    }
    var showsVideo: Bool { videoExt.contains((state.path as NSString).pathExtension.lowercased()) }
    func launch(_ files: [URL] = []) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: vlcID) else { return }
        NSWorkspace.shared.open(files, withApplicationAt: url, configuration: NSWorkspace.OpenConfiguration())
    }
}


// ---------------------------------------------------------------- VLC's local web interface
// Shuffle, repeat, the playlist and the stream details are not in VLC's AppleScript; they come from
// http://127.0.0.1:<http-port>/requests/, with the port and password read from VLC's own settings file.
struct PLItem {
    let id: String; let name: String; let dur: Int; let uri: String
    var file: URL? { uri.hasPrefix("file://") ? URL(string: uri) : nil }        // nil for a stream
}

let videoExt: Set<String> = ["mp4", "mkv", "mov", "avi", "webm", "m4v", "mpg", "mpeg", "wmv", "flv", "ts"]
let mediaExt: Set<String> = ["mp3", "flac", "wav", "aiff", "aif", "m4a", "aac", "ogg", "oga", "opus", "wma", "ape", "mka", "wv", "mpc",
                             "mp4", "mkv", "mov", "avi", "webm", "m4v", "mpg", "mpeg", "wmv", "flv", "ts"]
func expandMedia(_ urls: [URL]) -> [URL] {
    var out: [URL] = []
    for u in urls {
        var isDir: ObjCBool = false
        if FileManager.default.fileExists(atPath: u.path, isDirectory: &isDir), isDir.boolValue {
            var found: [URL] = []
            if let en = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                for case let f as URL in en where mediaExt.contains(f.pathExtension.lowercased()) { found.append(f) }
            }
            found.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
            out += found.isEmpty ? [u] : found          // unreadable or no known media: let VLC open the folder itself
        } else {
            out.append(u)
        }
    }
    return out
}

final class VLCWeb {
    var port = 8080, password = "", configured = false
    var available = false
    var random = false, loop = false
    var kbps = 0, khz = 0
    var currentID = ""
    var items: [PLItem] = []
    var wantPlaylist = false
    var onChange: (() -> Void)?
    // equalizer: dB, -20...20; VLC's neutral preamp is 12. The curve is remembered here while the EQ is off.
    var eqOn = false
    var eqHold = false
    var eqPreamp = UserDefaults.standard.object(forKey: "eqPreamp") as? Double ?? 12
    var eqBands: [Double] = {
        let a = UserDefaults.standard.array(forKey: "eqBands") as? [Double] ?? []
        return a.count == 10 ? a : [Double](repeating: 0, count: 10)
    }()
    private var queue: [String] = []
    private var sending = false
    var pending: Int { queue.count + (sending ? 1 : 0) }
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 2
        return URLSession(configuration: c)
    }()

    func readConfig() {
        if let i = args.firstIndex(of: "--http"), i + 1 < args.count {
            let p = args[i + 1].split(separator: ":", maxSplits: 1)
            port = Int(p[0]) ?? 8080
            password = p.count > 1 ? String(p[1]) : ""
            configured = !password.isEmpty
            return
        }
        let rc = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Preferences/org.videolan.vlc/vlcrc")
        guard let data = try? Data(contentsOf: rc) else { configured = false; return }
        let text = String(decoding: data, as: UTF8.self)
        var pw = "", pt = 8080, intf = ""
        for line in text.split(separator: "\n") {
            if line.hasPrefix("http-password=") { pw = String(line.dropFirst(14)) }
            else if line.hasPrefix("http-port=") { pt = Int(line.dropFirst(10)) ?? 8080 }
            else if line.hasPrefix("extraintf=") { intf = String(line.dropFirst(10)) }
        }
        port = pt; password = pw
        configured = !pw.isEmpty && intf.contains("http")
    }
    private func get(_ path: String, _ done: @escaping (Any?) -> Void) {
        guard configured, let url = URL(string: "http://127.0.0.1:\(port)/requests/\(path)") else { done(nil); return }
        var r = URLRequest(url: url)
        r.setValue("Basic " + Data(":\(password)".utf8).base64EncodedString(), forHTTPHeaderField: "Authorization")
        session.dataTask(with: r) { data, resp, _ in
            var obj: Any? = nil
            if let d = data, (resp as? HTTPURLResponse)?.statusCode == 200 { obj = try? JSONSerialization.jsonObject(with: d) }
            DispatchQueue.main.async { done(obj) }
        }.resume()
    }
    func pollStatus() { get("status.json") { [weak self] o in self?.applyStatus(o) } }
    func pollPlaylist() { get("playlist.json") { [weak self] o in self?.applyPlaylist(o) } }
    func command(_ c: String, playlist: Bool = true) {
        get("status.json?command=\(c)") { [weak self] o in
            self?.applyStatus(o)
            if playlist && self?.wantPlaylist == true { self?.pollPlaylist() }
        }
    }
    // files are queued one request at a time so they land in order; a folder becomes its media files
    func enqueue(_ urls: [URL]) {
        for u in expandMedia(urls) {
            if let q = u.absoluteString.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { queue.append("in_enqueue&input=\(q)") }
        }
        pump()
    }
    private func pump() {
        if sending { return }
        guard !queue.isEmpty else { pollPlaylist(); return }
        sending = true
        let c = queue.removeFirst()
        get("status.json?command=\(c)") { [weak self] _ in self?.sending = false; self?.pump() }
    }
    func remove(_ ids: [String]) {
        queue += ids.map { "pl_delete&id=\($0)" }
        pump()
    }
    func saveEQ() {
        UserDefaults.standard.set(eqBands, forKey: "eqBands")
        UserDefaults.standard.set(eqPreamp, forKey: "eqPreamp")
    }
    func setEQ(on: Bool) {
        guard available else { return }
        if !on { eqOn = false; command("enableeq&val=0", playlist: false); return }
        let bands = eqBands, pre = eqPreamp
        eqHold = true; eqOn = true
        get("status.json?command=enableeq&val=1") { [weak self] _ in      // then hand VLC the remembered curve
            self?.command("preamp&val=\(pre)", playlist: false)
            for (i, b) in bands.enumerated() { self?.command("equalizer&band=\(i)&val=\(b)", playlist: false) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.eqHold = false; self?.pollStatus() }
        }
    }
    func setEQValue(_ i: Int, _ db: Double) {                               // 0 = preamp, 1...10 = bands
        let v = (db * 10).rounded() / 10
        if i == 0 { if v == eqPreamp { return }; eqPreamp = v } else { if v == eqBands[i - 1] { return }; eqBands[i - 1] = v }
        if eqOn { command(i == 0 ? "preamp&val=\(v)" : "equalizer&band=\(i - 1)&val=\(v)", playlist: false) }
    }
    private func applyStatus(_ obj: Any?) {
        guard let d = obj as? [String: Any] else {
            if available { available = false; random = false; loop = false; eqOn = false; kbps = 0; khz = 0; items = []; onChange?() }
            return
        }
        available = true
        random = d["random"] as? Bool ?? false
        loop = d["loop"] as? Bool ?? false
        currentID = (d["currentplid"] as? Int).map { String($0) } ?? ""
        kbps = 0; khz = 0
        if let cat = (d["information"] as? [String: Any])?["category"] as? [String: Any] {
            for (k, v) in cat where k != "meta" {
                guard let st = v as? [String: Any], let sr = st["Sample_rate"] as? String else { continue }
                if let n = Int(sr.split(separator: " ").first ?? "") { khz = n / 1000 }
                if let br = st["Bitrate"] as? String, let n = Int(br.split(separator: " ").first ?? "") { kbps = n }
            }
        }
        if !eqHold {
            let filters = (d["audiofilters"] as? [String: Any])?.values.compactMap { $0 as? String } ?? []
            eqOn = filters.contains { $0.contains("equalizer") }
            if eqOn, let e = d["equalizer"] as? [String: Any] {
                var changed = false
                for (k, v) in e["bands"] as? [String: Any] ?? [:] {
                    if let n = Int(k.filter { $0.isNumber }), n < 10, let x = v as? Double, eqBands[n] != x { eqBands[n] = x; changed = true }
                }
                if let x = e["preamp"] as? Double, x != eqPreamp { eqPreamp = x; changed = true }
                if changed { saveEQ() }
            }
        }
        if kbps == 0, khz > 0, let st = d["stats"] as? [String: Any], let b = st["demuxbitrate"] as? Double {
            kbps = Int((b * 8000).rounded())
        }
        onChange?()
    }
    private func applyPlaylist(_ obj: Any?) {
        guard let root = obj as? [String: Any] else { return }
        var out: [PLItem] = []
        func walk(_ n: [String: Any]) {
            if (n["type"] as? String) == "leaf" {
                var name = n["name"] as? String ?? ""
                let uri = n["uri"] as? String ?? ""
                if uri.hasPrefix("file://"), let url = URL(string: uri) {
                    name = url.deletingPathExtension().lastPathComponent
                }
                out.append(PLItem(id: n["id"] as? String ?? "", name: name, dur: n["duration"] as? Int ?? -1, uri: uri))
            } else {
                for c in n["children"] as? [[String: Any]] ?? [] { walk(c) }
            }
        }
        if let first = (root["children"] as? [[String: Any]])?.first { walk(first) }
        items = out
        onChange?()
    }
}

// ---------------------------------------------------------------- the skin window
struct Btn {
    let x: Int, y: Int, w: Int, h: Int
    let up: String?, down: String?
    var onUp: String? = nil, onDown: String? = nil
    var isOn: (() -> Bool)? = nil
    let act: () -> Void
    func hit(_ p: (Int, Int)) -> Bool { p.0 >= x && p.0 < x + w && p.1 >= y && p.1 < y + h }
    func sprite(pressed: Bool) -> String? {
        let on = isOn?() ?? false
        if pressed { return (on ? onDown : down) ?? (on ? onUp : up) ?? up }
        return on ? (onUp ?? up) : up
    }
}
enum Drag { case none, button(Int), seek, volume }

let glyphs: [Character: (Int, Int)] = {
    var g: [Character: (Int, Int)] = [:]
    for (i, c) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ\"@".enumerated() { g[c] = (i, 0) }
    g[" "] = (30, 0)
    for (i, c) in "0123456789….:()-'!_+\\/[]^&%,=$#".enumerated() { g[c] = (i, 1) }
    for (i, c) in "ÅÖÄ?*".enumerated() { g[c] = (i, 2) }
    g["Ø"] = (1, 2); g["Æ"] = (2, 2); g["–"] = (15, 1); g["—"] = (15, 1); g["’"] = (16, 1)
    return g
}()

// a frame of skin pixels that the views draw scaled, with no smoothing
final class Canvas {
    var w: Int, h: Int
    var px: [UInt32]
    init(w: Int, h: Int) { self.w = w; self.h = h; px = [UInt32](repeating: 0xFF000000, count: w * h) }
    func resize(_ nw: Int, _ nh: Int) {
        if nw == w && nh == h { return }
        w = nw; h = nh
        px = [UInt32](repeating: 0xFF000000, count: w * h)
    }
    func fill(_ x: Int, _ y: Int, _ fw: Int, _ fh: Int, _ c: UInt32) {
        for ty in max(0, y)..<max(0, min(h, y + fh)) { for tx in max(0, x)..<max(0, min(w, x + fw)) { px[ty * w + tx] = c } }
    }
    func blit(_ sheet: Sheet, _ sx: Int, _ sy: Int, _ sw: Int, _ sh: Int, _ dx: Int, _ dy: Int, clipL: Int = 0, clipR: Int = Int.max) {
        for y in 0..<sh {
            let ty = dy + y, fy = sy + y
            if ty < 0 || ty >= h || fy < 0 || fy >= sheet.h { continue }
            for x in 0..<sw {
                let tx = dx + x, fx = sx + x
                if tx < clipL || tx >= clipR || tx < 0 || tx >= w || fx < 0 || fx >= sheet.w { continue }
                let p = sheet.px[fy * sheet.w + fx]
                if p >> 24 >= 128 { px[ty * w + tx] = p | 0xFF000000 }
            }
        }
    }
    func draw(_ id: String?, _ x: Int, _ y: Int) {
        guard let id = id, let s = theSkin.sprites[id], let sh = theSkin.sheets[s.sheet] else { return }
        blit(sh, s.x, s.y, s.w, s.h, x, y)
    }
    func drawText(_ chars: [Character], _ x: Int, _ y: Int, clipL: Int, clipR: Int) {
        guard let sh = theSkin.sheets["text"] else { return }
        for (i, c) in chars.enumerated() {
            let g = glyphs[c] ?? (30, 0)
            blit(sh, g.0 * 5, g.1 * 6, 5, 6, x + i * 5, y, clipL: clipL, clipR: clipR)
        }
    }
    func image() -> CGImage {
        let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false,
                       intent: .defaultIntent)!
    }
}

final class SkinView: NSView {
    let skin = theSkin
    let vlc = VLC()
    let canvas = Canvas(w: W, h: H)
    var plWindow: SkinWindow?
    var plView: PlaylistView?
    var plVisible: Bool { plWindow?.isVisible ?? false }
    var eqWindow: SkinWindow?
    var eqView: EQView?
    var eqVisible: Bool { eqWindow?.isVisible ?? false }
    var milkWindow: SkinWindow?
    var milkFrame: VideoFrameView?
    var milkVisible: Bool { milkWindow?.isVisible ?? false }
    lazy var layout = Layout(self)
    var hint = ""
    var hintUntil = 0
    var hideTries = 0
    var lastPath = ""
    var shade = UserDefaults.standard.bool(forKey: "shade")
    var scale = max(1, min(4, UserDefaults.standard.object(forKey: "scale") as? Int ?? 2))
    var fbH: Int { shade ? SH : H }
    var drag = Drag.none
    var dragInside = false
    var seekPos = 0.0
    var lastVolSent = -1
    var tick = 0
    var scroll = 0
    var lastTitle = ""

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // ---- layout (positions from the skin's theme.xml)
    lazy var bigButtons: [Btn] = [
        Btn(x: 6, y: 3, w: 9, h: 9, up: "menu_up", down: "menu_down", act: { [unowned self] in self.popupMenu() }),
        Btn(x: 244, y: 3, w: 9, h: 9, up: "minimize_up", down: "minimize_down", act: { [unowned self] in self.window?.miniaturize(nil) }),
        Btn(x: 254, y: 3, w: 9, h: 9, up: "switch_up", down: "switch_down", act: { [unowned self] in self.toggleShade() }),
        Btn(x: 264, y: 3, w: 9, h: 9, up: "quit_up", down: "quit_down", act: { [unowned self] in self.quitAll() }),
        Btn(x: 10, y: 32, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.toggleOnTop() }),
        Btn(x: 16, y: 88, w: 23, h: 18, up: "previous_up", down: "previous_down", act: { [unowned self] in self.cmd("previous") }),
        Btn(x: 39, y: 88, w: 23, h: 18, up: "play_up", down: "play_down", act: { [unowned self] in self.play() }),
        Btn(x: 62, y: 88, w: 23, h: 18, up: "pause_up", down: "pause_down", act: { [unowned self] in self.pause() }),
        Btn(x: 85, y: 88, w: 23, h: 18, up: "stop_up", down: "stop_down", act: { [unowned self] in self.cmd("stop") }),
        Btn(x: 108, y: 88, w: 22, h: 18, up: "next_up", down: "next_down", act: { [unowned self] in self.cmd("next") }),
        Btn(x: 136, y: 89, w: 22, h: 16, up: "eject_up", down: "eject_down", act: { [unowned self] in self.openFiles() }),
        Btn(x: 164, y: 89, w: 46, h: 15, up: "noshuffle_up", down: "noshuffle_down", onUp: "shuffle_up", onDown: "shuffle_down",
            isOn: { web.random }, act: { [unowned self] in self.webCmd("pl_random") }),
        Btn(x: 210, y: 89, w: 28, h: 15, up: "noloop_up", down: "noloop_down", onUp: "loop_up", onDown: "loop_down",
            isOn: { web.loop }, act: { [unowned self] in self.webCmd("pl_loop") }),
        Btn(x: 24, y: 43, w: 76, h: 16, up: nil, down: nil, act: { [unowned self] in self.toggleMilk() }),      // the visualizer area
        Btn(x: 219, y: 58, w: 23, h: 12, up: "eqoff_up", down: "eqoff_down", onUp: "eqon_up", onDown: "eqon_down",
            isOn: { [unowned self] in self.eqVisible }, act: { [unowned self] in self.toggleEQ() }),
        Btn(x: 242, y: 58, w: 23, h: 12, up: "ploff_up", down: "ploff_down", onUp: "plon_up", onDown: "plon_down",
            isOn: { [unowned self] in self.plVisible }, act: { [unowned self] in self.togglePlaylist() }),
        Btn(x: 248, y: 88, w: 19, h: 19, up: nil, down: nil, act: { [unowned self] in self.vlc.show() }),
    ]
    lazy var smallButtons: [Btn] = [
        Btn(x: 6, y: 3, w: 9, h: 9, up: "menu_up", down: "menu_down", act: { [unowned self] in self.popupMenu() }),
        Btn(x: 244, y: 3, w: 9, h: 9, up: "minimize_up", down: "minimize_down", act: { [unowned self] in self.window?.miniaturize(nil) }),
        Btn(x: 254, y: 3, w: 9, h: 9, up: "switch_up", down: "switch_down", act: { [unowned self] in self.toggleShade() }),
        Btn(x: 264, y: 3, w: 9, h: 9, up: "quit_up", down: "quit_down", act: { [unowned self] in self.quitAll() }),
        Btn(x: 18, y: 3, w: 44, h: 10, up: nil, down: nil, act: { [unowned self] in self.vlc.show() }),
        Btn(x: 167, y: 3, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.cmd("previous") }),
        Btn(x: 176, y: 3, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.play() }),
        Btn(x: 185, y: 3, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.pause() }),
        Btn(x: 194, y: 3, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.cmd("stop") }),
        Btn(x: 203, y: 3, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.cmd("next") }),
        Btn(x: 212, y: 3, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.openFiles() }),
    ]
    var buttons: [Btn] { shade ? smallButtons : bigButtons }

    // ---- actions
    func cmd(_ c: String) { vlc.send(c); refresh(); web.pollStatus() }
    // the skin's X is VLC's quit button, as in the original skin; "Quit Skin" in the menu closes only this window
    func quitAll() { vlc.send("quit"); NSApp.terminate(nil) }
    func webCmd(_ c: String) {
        if !web.available { hint = "VLC WEB INTERFACE IS OFF"; hintUntil = tick + 16; redraw(); return }
        web.command(c)
    }
    // key: "eq", "pl" or "md"; where the window opens and whether it travels with this one is Layout's business
    func toggleChild(_ child: NSWindow?, key: String) {
        guard let c = child else { return }
        if c.isVisible { layout.hide(c) } else { layout.show(key, c) }
        UserDefaults.standard.set(c.isVisible, forKey: key + "Visible")
        if !web.available && c.isVisible { hint = "VLC WEB INTERFACE IS OFF"; hintUntil = tick + 16 }
        redraw()
    }
    func togglePlaylist() {
        toggleChild(plWindow, key: "pl")
        web.wantPlaylist = plVisible
        plView?.redraw()
        if plVisible { web.pollPlaylist() }
    }
    func toggleEQ() { toggleChild(eqWindow, key: "eq"); eqView?.redraw() }
    // MilkDrop: made on first use, draws and listens only while it is open
    func toggleMilk() {
        if projectMShare.isEmpty { hint = "PROJECTM IS NOT INSTALLED - BREW INSTALL PROJECTM"; hintUntil = tick + 24; redraw(); return }
        if milkWindow == nil {
            let f = VideoFrameView(main: self)
            let w = SkinWindow(contentRect: NSRect(x: 0, y: 0, width: f.vw * scale, height: f.vh * scale),
                               styleMask: [.borderless], backing: .buffered, defer: false)
            w.title = "VLC Winamp MilkDrop"
            w.isReleasedWhenClosed = false
            w.backgroundColor = .black
            w.hasShadow = true
            w.contentView = f
            milkFrame = f
            milkWindow = w
        }
        guard let mw = milkWindow, let f = milkFrame else { return }
        if mw.isVisible {
            f.milk.stop()
            layout.hide(mw)
        } else {
            layout.show("md", mw)
            f.layoutMilk()
            f.redraw()
            mw.makeFirstResponder(f.milk)
            f.milk.start()
        }
        UserDefaults.standard.set(mw.isVisible, forKey: "mdVisible")
        redraw()
    }
    @objc func menuMilk() { toggleMilk() }
    func play() {
        if !vlc.isRunning { vlc.launch(); return }
        if !vlc.state.playing { cmd("play") }
    }
    func pause() { if vlc.state.hasItem { cmd("play") } }
    func openFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK { vlc.launch(p.urls) }
    }
    func toggleOnTop() {
        let on = !UserDefaults.standard.bool(forKey: "onTop")
        UserDefaults.standard.set(on, forKey: "onTop")
        for w in [window, eqWindow, plWindow, milkWindow] { w?.level = on ? .floating : .normal }
        redraw()
    }
    func toggleShade() {
        shade.toggle()
        UserDefaults.standard.set(shade, forKey: "shade")
        if let w = window { layout.resize(w, layout.size(of: w)) }
        redraw()
    }
    @objc func setScale(_ item: NSMenuItem) {
        let old = scale
        scale = item.tag
        UserDefaults.standard.set(scale, forKey: "scale")
        layout.rescale(CGFloat(scale) / CGFloat(old))
        redraw()
        plView?.redraw()
        eqView?.redraw()
        milkFrame?.layoutMilk()
        milkFrame?.redraw()
    }
    // right-click: the playing file in Finder (a stream has none)
    var playingFile: URL? {
        let p = vlc.state.path
        let u = p.hasPrefix("file://") ? URL(string: p) : (p.hasPrefix("/") ? URL(fileURLWithPath: p) : nil)
        return u.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
    }
    func finderMenu(_ file: URL, _ e: NSEvent, in v: NSView) {
        let m = NSMenu()
        let it = m.addItem(withTitle: "Show in Finder", action: #selector(showInFinder(_:)), keyEquivalent: "")
        it.target = self
        it.representedObject = file
        NSMenu.popUpContextMenu(m, with: e, for: v)
    }
    @objc func showInFinder(_ item: NSMenuItem) {
        if let f = item.representedObject as? URL { NSWorkspace.shared.activateFileViewerSelecting([f]) }
    }
    override func rightMouseDown(with e: NSEvent) { if let f = playingFile { finderMenu(f, e, in: self) } }
    @objc func menuShowVLC() { vlc.show() }
    @objc func menuOnTop() { toggleOnTop() }
    @objc func menuAbout() {
        let a = NSAlert()
        a.messageText = "Winamp2 Classic skin for VLC"
        a.informativeText = "Skin by Christopher Conley, original by Baegus. CC BY-NC 3.0.\ngithub.com/christopher-conley/vlc-winamp2-classic-skin\n\nVLC for macOS cannot load skins, so this window draws the skin and controls the running VLC.\n\nKeys: Z previous, X play, C pause, V stop, B next, arrows seek and volume."
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
    func popupMenu() {
        let m = NSMenu()
        m.addItem(withTitle: "Show VLC", action: #selector(menuShowVLC), keyEquivalent: "").target = self
        m.addItem(.separator())
        for s in 1...3 {
            let it = m.addItem(withTitle: "Size \(s)x", action: #selector(setScale(_:)), keyEquivalent: "")
            it.target = self; it.tag = s; it.state = s == scale ? .on : .off
        }
        let milk = m.addItem(withTitle: "MilkDrop", action: #selector(menuMilk), keyEquivalent: "")
        milk.target = self; milk.state = milkVisible ? .on : .off
        let top = m.addItem(withTitle: "Always on Top", action: #selector(menuOnTop), keyEquivalent: "")
        top.target = self; top.state = UserDefaults.standard.bool(forKey: "onTop") ? .on : .off
        m.addItem(.separator())
        m.addItem(withTitle: "About This Skin", action: #selector(menuAbout), keyEquivalent: "").target = self
        m.addItem(withTitle: "Quit Skin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "")
        m.popUp(positioning: nil, at: NSPoint(x: CGFloat(6 * scale), y: bounds.height - CGFloat(14 * scale)), in: self)
    }

    // ---- state
    func refresh() { vlc.poll(); redraw() }
    func onTimer() {
        tick += 1
        scroll += 1
        if tick % 2 == 0 {
            vlc.poll()
            if vlc.state.path != lastPath {                         // a video needs VLC's own window
                lastPath = vlc.state.path
                if vlc.showsVideo { hideTries = 0; vlc.reopenWindow() }
            }
            if hideTries > 0 {                                      // just after VLC starts: put its window away once
                hideTries -= 1
                if vlc.showsVideo || vlc.hideWindow() > 0 { hideTries = 0 }
            }
        }
        if !web.configured && tick % 20 == 0 { web.readConfig() }
        if tick % 4 == 0 { web.pollStatus() }
        if web.wantPlaylist && tick % 12 == 0 { web.pollPlaylist() }
        redraw()
        plView?.redraw()
        eqView?.redraw()
    }
    func redraw() { render(); needsDisplay = true }

    var titleText: String {
        let s = vlc.state
        if tick < hintUntil { return hint }
        if !s.running { return "VLC IS NOT RUNNING - PRESS PLAY TO OPEN IT" }
        if s.denied { return "ALLOW THIS APP TO CONTROL VLC: SYSTEM SETTINGS - PRIVACY - AUTOMATION" }
        if !s.hasItem { return "" }
        return s.dur > 0 ? String(format: "%@ (%d:%02d)", s.title, s.dur / 60, s.dur % 60) : s.title
    }
    var position: Double {
        if case .seek = drag { return seekPos }
        let s = vlc.state
        return s.dur > 0 ? min(1, max(0, Double(s.time) / Double(s.dur))) : 0
    }
    var volume: Double { min(1, max(0, Double(vlc.state.vol) / 256)) }

    // ---- drawing into the 275 x 116 frame
    func blit(_ sheet: Sheet, _ sx: Int, _ sy: Int, _ sw: Int, _ sh: Int, _ dx: Int, _ dy: Int) { canvas.blit(sheet, sx, sy, sw, sh, dx, dy) }
    func draw(_ id: String?, _ x: Int, _ y: Int) { canvas.draw(id, x, y) }
    func drawText(_ chars: [Character], _ x: Int, _ y: Int, clipL: Int, clipR: Int) { canvas.drawText(chars, x, y, clipL: clipL, clipR: clipR) }
    func timeString() -> String { String(format: "%02d:%02d", vlc.state.time / 60, vlc.state.time % 60) }

    func render() {
        let s = vlc.state
        let live = s.hasItem
        canvas.resize(W, fbH)
        if shade {
            draw("small_focus", 0, 0)
            if live {
                let t = Array(timeString())
                drawText(t, 157 - t.count * 5, 4, clipL: 100, clipR: 160)
                if s.dur > 0 {
                    draw("small_time_bg", 226, 4)
                    draw("small_time_cursor_up", 226 + Int((position * 14).rounded()), 4)
                }
            }
        } else {
            draw("main", 0, 0)
            draw("title_focus", 0, 0)
            draw("five_dots", 10, 22)
            draw(UserDefaults.standard.bool(forKey: "onTop") ? "dot2_down" : "dot2_up", 10, 32)
            draw(!live ? "stop_icon" : (s.playing ? "play_icon" : "pause_icon"), 26, 29)
            if live, let nums = skin.sheets["nums"] {
                let m = s.time / 60, sec = s.time % 60
                var digits = [(48, m / 10 % 10), (60, m % 10), (78, sec / 10), (90, sec % 10)]
                if m >= 100 { digits.append((36, m / 100 % 10)) }
                for (x, d) in digits { blit(nums, d * 9, 0, 9, 13, x, 26) }
            }
            // title, scrolling when it is wider than its 155 px window
            var title = Array(titleText.uppercased())
            if title != Array(lastTitle) { lastTitle = String(title); scroll = 0 }
            var off = 0
            if title.count * 5 > 155 {
                title += Array("  ***  ")
                let n = title.count
                off = scroll % n
                title = Array(title[off...]) + Array(title[..<off]) + title
            }
            drawText(Array(title.prefix(32)), 111, 27, clipL: 111, clipR: 266)
            // volume: 28 stacked background frames, then the knob
            if let vs = skin.sheets["volume"] {
                blit(vs, 0, Int((volume * 27).rounded()) * 15, 68, 13, 107, 57)
            }
            var volDown = false
            if case .volume = drag { volDown = true }
            draw(volDown ? "volume_down" : "volume_up", 107 + Int((volume * 51).rounded()), 58)
            if live && s.dur > 0 {
                draw("time_bg", 16, 72)
                var down = false
                if case .seek = drag { down = true }
                draw(down ? "time_down" : "time_up", 16 + Int((position * 219).rounded()), 72)
            }
            if live && web.available {
                if web.kbps > 0 { let t = Array(String(min(999, web.kbps))); drawText(t, 126 - t.count * 5, 43, clipL: 111, clipR: 126) }
                if web.khz > 0 { let t = Array(String(web.khz)); drawText(t, 166 - t.count * 5, 43, clipL: 151, clipR: 166) }
            }
        }
        for (i, b) in buttons.enumerated() {
            var pressed = false
            if case .button(let j) = drag, j == i, dragInside { pressed = true }
            draw(b.sprite(pressed: pressed), b.x, b.y)
        }
    }

    func frameImage() -> CGImage { canvas.image() }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.interpolationQuality = .none
        ctx.draw(frameImage(), in: bounds)
    }

    // ---- mouse
    func skinPoint(_ e: NSEvent) -> (Int, Int) {
        let p = convert(e.locationInWindow, from: nil)
        return (Int(floor(p.x / CGFloat(scale))), Int(floor((bounds.height - p.y) / CGFloat(scale))))
    }
    func hit(_ b: Btn, _ p: (Int, Int)) -> Bool { b.hit(p) }
    func setVolume(_ x: Int) {
        let v = min(1, max(0, Double(x - 114) / 51))
        let n = Int((v * 256).rounded())
        vlc.state.vol = n
        if n != lastVolSent { lastVolSent = n; vlc.send("set audio volume to \(n)") }
        redraw()
    }
    func seekFraction(_ x: Int) -> Double {
        shade ? min(1, max(0, Double(x - 227) / 14)) : min(1, max(0, Double(x - 30) / 219))
    }
    override func mouseDown(with e: NSEvent) {
        let p = skinPoint(e)
        if let i = buttons.firstIndex(where: { hit($0, p) }) {
            drag = .button(i); dragInside = true; redraw(); return
        }
        let s = vlc.state
        let canSeek = s.hasItem && s.dur > 0
        if !shade && p.0 >= 107 && p.0 < 175 && p.1 >= 57 && p.1 < 70 && s.running {
            drag = .volume; lastVolSent = -1; setVolume(p.0); return
        }
        if canSeek && ((!shade && p.0 >= 16 && p.0 < 264 && p.1 >= 72 && p.1 < 82) ||
                       (shade && p.0 >= 226 && p.0 < 243 && p.1 >= 4 && p.1 < 11)) {
            drag = .seek; seekPos = seekFraction(p.0); redraw(); return
        }
        if e.clickCount == 2 && p.1 < 14 { toggleShade(); return }
        layout.begin(window, e)
    }
    override func mouseDragged(with e: NSEvent) {
        let p = skinPoint(e)
        switch drag {
        case .button(let i): dragInside = hit(buttons[i], p); redraw()
        case .volume: setVolume(p.0)
        case .seek: seekPos = seekFraction(p.0); redraw()
        case .none: layout.drag(e)
        }
    }
    override func mouseUp(with e: NSEvent) {
        let d = drag
        drag = .none
        switch d {
        case .button(let i):
            let fire = dragInside
            redraw()
            if fire && i < buttons.count { buttons[i].act() }
        case .seek:
            let t = Int((seekPos * Double(vlc.state.dur)).rounded())
            vlc.state.time = t
            cmd("set current time to \(t)")
        case .volume: refresh()
        case .none: layout.end()
        }
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 123: cmd("step backward"); return
        case 124: cmd("step forward"); return
        case 126: cmd("set audio volume to \(min(256, vlc.state.vol + 13))"); return
        case 125: cmd("set audio volume to \(max(0, vlc.state.vol - 13))"); return
        case 49: if vlc.state.hasItem { cmd("play") } else { play() }; return
        default: break
        }
        switch e.charactersIgnoringModifiers?.lowercased() {
        case "z": cmd("previous")
        case "x": play()
        case "c": pause()
        case "v": cmd("stop")
        case "b": cmd("next")
        default: super.keyDown(with: e)
        }
    }
}


// ---------------------------------------------------------------- the playlist window
// Built from the skin's playlist pieces; it grows in the skin's own steps (25 px wide, 29 px tall).
final class PlaylistView: NSView {
    enum PDrag { case none, button(Int), thumb, resize(Int, Int, NSPoint) }
    unowned let main: SkinView
    let canvas = Canvas(w: 275, h: 116)
    var cols = max(0, min(29, UserDefaults.standard.integer(forKey: "plCols")))
    var rows = max(0, min(23, UserDefaults.standard.object(forKey: "plRows") as? Int ?? 4))
    var shade = UserDefaults.standard.bool(forKey: "plShade")
    var top = 0
    var selection = Set<String>()
    var anchor: String?
    var drag = PDrag.none
    var dragInside = false
    var lastCurrent = ""
    var wheel: CGFloat = 0
    let rowH = 12
    var scale: Int { main.scale }
    var pw: Int { 275 + cols * 25 }
    var ph: Int { shade ? 14 : 116 + rows * 29 }
    var listH: Int { ph - 58 }
    var visibleRows: Int { max(1, listH / rowH) }
    var maxTop: Int { max(0, web.items.count - visibleRows) }
    static let font: CTFont? = {
        CTFontManagerRegisterFontsForURL(skinDir.appendingPathComponent("FreeSansBold.ttf") as CFURL, .process, nil)
        return nil
    }()

    init(main: SkinView) {
        self.main = main
        super.init(frame: .zero)
        _ = PlaylistView.font
        registerForDraggedTypes([.fileURL])
    }
    // files and folders dropped on the playlist are added to VLC's queue
    func droppedURLs(_ info: NSDraggingInfo) -> [URL] {
        info.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { droppedURLs(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedURLs(sender)
        if urls.isEmpty { return false }
        if web.available { web.enqueue(urls) } else { main.vlc.launch(urls) }
        return true
    }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var buttons: [Btn] {
        if shade {
            return [
                Btn(x: pw - 21, y: 3, w: 9, h: 9, up: "pl_small_switch_up", down: "pl_switch_down", act: { [unowned self] in self.toggleShade() }),
                Btn(x: pw - 11, y: 3, w: 9, h: 9, up: "pl_small_close_up", down: "pl_close_down", act: { [unowned self] in self.main.togglePlaylist() }),
            ]
        }
        let y = ph - 15
        return [
            Btn(x: pw - 21, y: 3, w: 9, h: 9, up: "pl_switch_up", down: "pl_switch_down", act: { [unowned self] in self.toggleShade() }),
            Btn(x: pw - 11, y: 3, w: 9, h: 9, up: "pl_close_up", down: "pl_close_down", act: { [unowned self] in self.main.togglePlaylist() }),
            Btn(x: 14, y: ph - 30, w: 22, h: 18, up: "pl_add_up", down: "pl_add_down", act: { [unowned self] in self.addFiles() }),
            Btn(x: 43, y: ph - 30, w: 22, h: 18, up: "pl_sub_up", down: "pl_sub_down", act: { [unowned self] in self.removeSelected() }),
            Btn(x: 72, y: ph - 30, w: 22, h: 18, up: nil, down: nil, act: { [unowned self] in self.selectAll() }),
            Btn(x: pw - 144, y: y, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.main.cmd("previous") }),
            Btn(x: pw - 135, y: y, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.main.play() }),
            Btn(x: pw - 126, y: y, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.main.pause() }),
            Btn(x: pw - 117, y: y, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.main.cmd("stop") }),
            Btn(x: pw - 108, y: y, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.main.cmd("next") }),
            Btn(x: pw - 99, y: y, w: 8, h: 8, up: nil, down: nil, act: { [unowned self] in self.main.openFiles() }),
        ]
    }

    // ---- actions
    func toggleShade() { shade.toggle(); UserDefaults.standard.set(shade, forKey: "plShade"); applySize() }
    func applySize() {
        guard let win = window else { return }
        main.layout.resize(win, main.layout.size(of: win))
        top = min(top, maxTop)
        redraw()
    }
    func addFiles() {
        let p = NSOpenPanel()
        p.allowsMultipleSelection = true
        p.canChooseDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        if p.runModal() == .OK { web.enqueue(p.urls) }
    }
    func selectAll() {
        let all = Set(web.items.map { $0.id })
        selection = selection == all ? [] : all          // a second press clears it
        redraw()
    }
    func removeSelected() {
        let items = web.items
        let ids = items.filter { selection.contains($0.id) }.map { $0.id }
        if ids.isEmpty { return }
        if ids.count == items.count { web.command("pl_empty") } else { web.remove(ids) }
        selection = []
        anchor = nil
        redraw()
    }
    func playSelected() {
        if let it = web.items.first(where: { selection.contains($0.id) }) { web.command("pl_play&id=\(it.id)") }
    }
    func moveSelection(_ d: Int) {
        let items = web.items
        if items.isEmpty { return }
        let i = items.firstIndex { $0.id == anchor } ?? (d > 0 ? -1 : items.count)
        let n = max(0, min(items.count - 1, i + d))
        selection = [items[n].id]
        anchor = items[n].id
        if n < top { top = n } else if n >= top + visibleRows { top = n - visibleRows + 1 }
        redraw()
    }

    // ---- drawing
    func redraw() { render(); needsDisplay = true }
    func render() {
        canvas.resize(pw, ph)
        if shade {
            canvas.draw("pl_small_left", 0, 0)
            for x in stride(from: 25, to: pw - 50, by: 25) { canvas.draw("pl_small_middle", x, 0) }
            canvas.draw("pl_small_right_focus", pw - 50, 0)
            canvas.drawText(Array(main.titleText.uppercased()), 4, 4, clipL: 4, clipR: pw - 36)
        } else {
            canvas.draw("pl_upleft_focus", 0, 0)
            for x in stride(from: 25, to: pw - 25, by: 25) { canvas.draw("pl_up_focus", x, 0) }
            canvas.draw("pl_title_focus", (pw - 100) / 2, 0)
            canvas.draw("pl_upright_focus", pw - 25, 0)
            canvas.fill(10, 20, pw - 35, listH, 0xFF000000)
            for y in stride(from: 20, to: ph - 38, by: 29) {
                canvas.draw("pl_left", 0, y)
                canvas.draw("pl_right", pw - 25, y)
            }
            canvas.draw("pl_downleft", 0, ph - 38)
            for x in stride(from: 125, to: pw - 150, by: 25) { canvas.draw("pl_down1", x, ph - 38) }
            canvas.draw("pl_downright", pw - 150, ph - 38)
            if web.currentID != lastCurrent {                      // follow the playing track
                lastCurrent = web.currentID
                if let i = web.items.firstIndex(where: { $0.id == web.currentID }), i < top || i >= top + visibleRows {
                    top = max(0, min(maxTop, i - visibleRows / 2))
                }
            }
            top = max(0, min(top, maxTop))
            let frac = maxTop > 0 ? Double(top) / Double(maxTop) : 0
            var thumbDown = false
            if case .thumb = drag { thumbDown = true }
            canvas.draw(thumbDown ? "pl_slider_down" : "pl_slider_up", pw - 15, 20 + Int((frac * Double(listH - 18)).rounded()))
            if main.vlc.state.hasItem {
                let t = Array(main.timeString())
                canvas.drawText(t, pw - 54 - t.count * 5, ph - 15, clipL: pw - 89, clipR: pw - 54)
            }
        }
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
        if shade { return }
        // the track rows, in the skin's own font and colours
        let s = CGFloat(scale)
        let font = NSFont(name: "FreeSansBold", size: 10 * s) ?? NSFont.boldSystemFont(ofSize: 9 * s)
        let para = NSMutableParagraphStyle()
        para.lineBreakMode = .byTruncatingTail
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        let green = NSColor(srgbRed: 0, green: 1, blue: 0, alpha: 1)
        let items = web.items
        if items.isEmpty {
            let msg = web.available ? "" : "VLC's web interface is off"
            msg.draw(with: NSRect(x: 13 * s, y: bounds.height - CGFloat(20 + rowH) * s, width: CGFloat(pw - 40) * s, height: CGFloat(rowH) * s),
                     options: [.usesLineFragmentOrigin], attributes: [.font: font, .foregroundColor: green, .paragraphStyle: para])
            return
        }
        for r in 0..<visibleRows {
            let i = top + r
            if i >= items.count { break }
            let it = items[i]
            let rowRect = NSRect(x: 11 * s, y: bounds.height - CGFloat(20 + (r + 1) * rowH) * s, width: CGFloat(pw - 37) * s, height: CGFloat(rowH) * s)
            if selection.contains(it.id) {
                NSColor(srgbRed: 0, green: 0, blue: 0xC6 / 255.0, alpha: 1).setFill()
                rowRect.fill()
            }
            let color = it.id == web.currentID ? NSColor.white : green
            let dur = it.dur >= 0 ? String(format: "%d:%02d", it.dur / 60, it.dur % 60) : ""
            let durW = dur.isEmpty ? 0 : CGFloat(dur.count) * 6.5 * s + 4 * s
            let textRect = rowRect.insetBy(dx: 2 * s, dy: 0)
            "\(i + 1). \(it.name)".draw(with: NSRect(x: textRect.minX, y: textRect.minY, width: textRect.width - durW, height: textRect.height),
                                        options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine],
                                        attributes: [.font: font, .foregroundColor: color, .paragraphStyle: para])
            dur.draw(with: textRect, options: [.usesLineFragmentOrigin],
                     attributes: [.font: font, .foregroundColor: color, .paragraphStyle: right])
        }
    }

    // ---- mouse and keys
    func skinPoint(_ e: NSEvent) -> (Int, Int) {
        let p = convert(e.locationInWindow, from: nil)
        return (Int(floor(p.x / CGFloat(scale))), Int(floor((bounds.height - p.y) / CGFloat(scale))))
    }
    func setTop(fromY y: Int) {
        let f = min(1, max(0, Double(y - 29) / Double(max(1, listH - 18))))
        top = Int((f * Double(maxTop)).rounded())
        redraw()
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = skinPoint(e)
        if let i = buttons.firstIndex(where: { $0.hit(p) }) { drag = .button(i); dragInside = true; redraw(); return }
        if !shade {
            if p.0 >= pw - 20 && p.1 >= ph - 20 { drag = .resize(cols, rows, mousePoint(e)); return }
            if p.0 >= pw - 17 && p.0 < pw - 5 && p.1 >= 20 && p.1 < ph - 38 { drag = .thumb; setTop(fromY: p.1); return }
            if p.0 >= 10 && p.0 < pw - 25 && p.1 >= 20 && p.1 < ph - 38 {
                let i = top + (p.1 - 20) / rowH
                let items = web.items
                if i < items.count {
                    let id = items[i].id
                    if e.modifierFlags.contains(.command) {                    // add or drop one row
                        if selection.contains(id) { selection.remove(id) } else { selection.insert(id) }
                        anchor = id
                    } else if e.modifierFlags.contains(.shift), let ai = items.firstIndex(where: { $0.id == anchor }) {
                        selection = Set(items[min(ai, i)...max(ai, i)].map { $0.id })   // a run of rows
                    } else {
                        selection = [id]
                        anchor = id
                    }
                } else {
                    selection = []
                    anchor = nil
                }
                redraw()
                if e.clickCount == 2 { playSelected() }
                return
            }
        }
        if e.clickCount == 2 && p.1 < 20 { toggleShade(); return }
        main.layout.begin(window, e)
    }
    // right-click on a row: its file in Finder (a stream row has no menu)
    override func rightMouseDown(with e: NSEvent) {
        let p = skinPoint(e)
        guard !shade, p.0 >= 10, p.0 < pw - 25, p.1 >= 20, p.1 < ph - 38 else { return }
        let items = web.items, i = top + (p.1 - 20) / rowH
        guard i < items.count else { return }
        if !selection.contains(items[i].id) { selection = [items[i].id]; anchor = items[i].id; redraw() }
        if let f = items[i].file { main.finderMenu(f, e, in: self) }
    }
    override func mouseDragged(with e: NSEvent) {
        switch drag {
        case .button(let i): dragInside = i < buttons.count && buttons[i].hit(skinPoint(e)); redraw()
        case .thumb: setTop(fromY: skinPoint(e).1)
        case .resize(let c0, let r0, let start):
            let now = mousePoint(e)
            let c = max(0, min(29, c0 + Int(((now.x - start.x) / CGFloat(scale) / 25).rounded())))
            let r = max(0, min(23, r0 + Int(((start.y - now.y) / CGFloat(scale) / 29).rounded())))
            if c != cols || r != rows { cols = c; rows = r; applySize() }
        case .none: main.layout.drag(e)
        }
    }
    override func mouseUp(with e: NSEvent) {
        let d = drag
        drag = .none
        main.layout.end()
        if case .button(let i) = d {
            let fire = dragInside
            redraw()
            if fire && i < buttons.count { buttons[i].act() }
            return
        }
        if case .resize = d {
            UserDefaults.standard.set(cols, forKey: "plCols")
            UserDefaults.standard.set(rows, forKey: "plRows")
        }
        redraw()
    }
    override func scrollWheel(with e: NSEvent) {
        wheel -= e.hasPreciseScrollingDeltas ? e.scrollingDeltaY / 12 : e.scrollingDeltaY
        let n = Int(wheel)
        if n != 0 { wheel -= CGFloat(n); top = max(0, min(maxTop, top + n)); redraw() }
    }
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if window?.isKeyWindow == true, e.modifierFlags.contains(.command), e.charactersIgnoringModifiers?.lowercased() == "a" {
            selection = Set(web.items.map { $0.id })
            redraw()
            return true
        }
        return super.performKeyEquivalent(with: e)
    }
    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 36, 76: playSelected()
        case 51, 117: removeSelected()
        case 126: moveSelection(-1)
        case 125: moveSelection(1)
        default: main.keyDown(with: e)
        }
    }
}

// ---------------------------------------------------------------- the equalizer window
// Preamp and ten bands, each -20...+20 dB, sent to VLC's own equalizer.
final class EQView: NSView {
    enum EDrag { case none, button(Int), slider(Int), volume }
    unowned let main: SkinView
    let canvas = Canvas(w: W, h: H)
    var shade = UserDefaults.standard.bool(forKey: "eqShade")
    var drag = EDrag.none
    var dragInside = false
    var scale: Int { main.scale }
    var ph: Int { shade ? SH : H }

    init(main: SkinView) { self.main = main; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    var buttons: [Btn] {
        if shade {
            return [
                Btn(x: 254, y: 3, w: 9, h: 9, up: "eq_small_switch_up", down: "eq_small_switch_down", act: { [unowned self] in self.toggleShade() }),
                Btn(x: 264, y: 3, w: 9, h: 9, up: "eq_small_close_up", down: "eq_small_close_down", act: { [unowned self] in self.main.toggleEQ() }),
            ]
        }
        return [
            Btn(x: 254, y: 3, w: 9, h: 9, up: "eq_switch_up", down: "eq_switch_down", act: { [unowned self] in self.toggleShade() }),
            Btn(x: 264, y: 3, w: 9, h: 9, up: "eq_close_up", down: "eq_close_down", act: { [unowned self] in self.main.toggleEQ() }),
            Btn(x: 15, y: 18, w: 26, h: 12, up: "eq_notok_up", down: "eq_notok_down", onUp: "eq_ok_up", onDown: "eq_ok_down",
                isOn: { web.eqOn }, act: { [unowned self] in
                    if !web.available { self.main.webCmd("") } else { web.setEQ(on: !web.eqOn) }
                    self.redraw()
                }),
        ]
    }
    func toggleShade() {
        shade.toggle()
        UserDefaults.standard.set(shade, forKey: "eqShade")
        if let w = window { main.layout.resize(w, main.layout.size(of: w)) }
        redraw()
    }
    func sliderX(_ i: Int) -> Int { i == 0 ? 21 : 78 + 18 * (i - 1) }
    func db(_ i: Int) -> Double { i == 0 ? web.eqPreamp : web.eqBands[i - 1] }
    func value(_ i: Int) -> Double { min(1, max(0, (db(i) + 20) / 40)) }

    func redraw() { render(); needsDisplay = true }
    func render() {
        canvas.resize(W, ph)
        if shade {
            canvas.draw("eq_small_focus", 0, 0)
            canvas.draw("eq_small_volume_up", 61 + Int((main.volume * 94).rounded()), 4)
        } else {
            canvas.draw("eq_bg", 0, 0)
            canvas.draw("eq_title_focus", 0, 0)
            canvas.draw("eq_grid", 86, 16)
            // the curve through the ten bands
            var prev: Int? = nil
            for x in 0..<113 {
                let f = min(9, max(0, (Double(x) - 2) / 12.2))
                let i = min(8, Int(f)), t = f - Double(i)
                let d = web.eqBands[i] * (1 - t) + web.eqBands[i + 1] * t
                let y = 25 - Int((d / 20 * 9).rounded())
                canvas.fill(86 + x, min(prev ?? y, y), 1, abs((prev ?? y) - y) + 1, 0xFF00FF00)
                prev = y
            }
            if let sheet = theSkin.sheets["eqmain"] {
                for i in 0...10 {
                    let frame = Int((value(i) * 27).rounded())
                    canvas.blit(sheet, 13 + (frame % 14) * 15, 164 + (frame / 14) * 65, 14, 64, sliderX(i), 38)
                }
            }
            for i in 0...10 {
                var down = false
                if case .slider(let j) = drag, j == i { down = true }
                canvas.draw(down ? "eq_slider_down" : "eq_slider_up", sliderX(i) + 1, 38 + 50 - Int((value(i) * 48).rounded()))
            }
        }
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
    func setSlider(_ i: Int, y: Int) {
        let v = min(1, max(0, Double(93 - y) / 48))
        web.setEQValue(i, v * 40 - 20)
        redraw()
    }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = skinPoint(e)
        if let i = buttons.firstIndex(where: { $0.hit(p) }) { drag = .button(i); dragInside = true; redraw(); return }
        if shade {
            if p.0 >= 58 && p.0 < 160 && p.1 >= 3 && p.1 < 12 && main.vlc.state.running {
                drag = .volume; main.lastVolSent = -1; main.setVolume(114 + Int((Double(p.0 - 62) / 94 * 51).rounded())); redraw(); return
            }
        } else if p.1 >= 38 && p.1 < 102, let i = (0...10).first(where: { p.0 >= sliderX($0) && p.0 < sliderX($0) + 14 }) {
            drag = .slider(i); web.eqHold = true; setSlider(i, y: p.1); return
        }
        if e.clickCount == 2 && p.1 < 14 { toggleShade(); return }
        main.layout.begin(window, e)
    }
    override func mouseDragged(with e: NSEvent) {
        let p = skinPoint(e)
        switch drag {
        case .button(let i): dragInside = i < buttons.count && buttons[i].hit(p); redraw()
        case .slider(let i): setSlider(i, y: p.1)
        case .volume: main.setVolume(114 + Int((Double(p.0 - 62) / 94 * 51).rounded())); redraw()
        case .none: main.layout.drag(e)
        }
    }
    override func mouseUp(with e: NSEvent) {
        let d = drag
        drag = .none
        switch d {
        case .button(let i):
            let fire = dragInside
            redraw()
            if fire && i < buttons.count { buttons[i].act() }
        case .slider:
            web.saveEQ()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { web.eqHold = false }
            redraw()
        case .volume: main.refresh(); redraw()
        case .none: main.layout.end()
        }
    }
    override func keyDown(with e: NSEvent) { main.keyDown(with: e) }
}

// where the pointer was for this event, in screen points. Taken from the event, not from the live pointer, so a
// drag stays exact when the window has already moved under it.
func mousePoint(_ e: NSEvent) -> NSPoint {
    guard let c = e.cgEvent?.location, let first = NSScreen.screens.first else { return NSEvent.mouseLocation }
    return NSPoint(x: c.x, y: first.frame.maxY - c.y)
}

// ---------------------------------------------------------------- window layout
// The equalizer, playlist and MilkDrop windows behave like Winamp's. Dragged near an edge of another skin
// window, a window snaps flush to it. Windows that touch the main window, directly or through each other,
// travel with it (they are its child windows). A window pulled away is free and stays where it is put.
// Nothing is moved when another window is shown or hidden; a window that changes size keeps its neighbours.
final class Layout {
    unowned let view: SkinView
    var restoring = false                       // at launch: put every window back before judging who touches whom
    private var moving: NSWindow?
    private var grab = NSPoint.zero
    private var riders: [NSWindow] = []
    private var stowed: [NSWindow] = []
    init(_ v: SkinView) { view = v }

    var mainWin: NSWindow? { view.window }
    var parts: [(key: String, win: NSWindow)] {
        var a: [(key: String, win: NSWindow)] = []
        if let w = view.eqWindow { a.append(("eq", w)) }
        if let w = view.plWindow { a.append(("pl", w)) }
        if let w = view.milkWindow { a.append(("md", w)) }
        return a
    }
    var visible: [NSWindow] { ([mainWin] + parts.map { $0.win }).compactMap { $0 }.filter { $0.isVisible } }
    func size(of w: NSWindow) -> NSSize {
        let s = view.scale
        if w === view.eqWindow, let v = view.eqView { return NSSize(width: W * s, height: v.ph * s) }
        if w === view.plWindow, let v = view.plView { return NSSize(width: v.pw * s, height: v.ph * s) }
        if w === view.milkWindow, let v = view.milkFrame { return NSSize(width: v.vw * s, height: v.vh * s) }
        return NSSize(width: W * s, height: view.fbH * s)
    }

    // ---- who touches whom
    func touch(_ a: NSRect, _ b: NSRect) -> Bool {
        let ox = min(a.maxX, b.maxX) - max(a.minX, b.minX), oy = min(a.maxY, b.maxY) - max(a.minY, b.minY)
        return (ox > 1 && (abs(a.minY - b.maxY) < 1 || abs(a.maxY - b.minY) < 1)) ||
               (oy > 1 && (abs(a.minX - b.maxX) < 1 || abs(a.maxX - b.minX) < 1))
    }
    // the visible windows reached from `start` over touching edges, passing only through windows that are `ok`
    func chain(from start: NSWindow, _ ok: (NSWindow) -> Bool = { _ in true }) -> [NSWindow] {
        let all = visible
        var out: [NSWindow] = [], edge = [start]
        while let w = edge.popLast() {
            for n in all where n !== start && !out.contains(where: { $0 === n }) && ok(n) && touch(w.frame, n.frame) {
                out.append(n); edge.append(n)
            }
        }
        return out
    }
    // child windows of the main window = the ones that travel with it; each open window's place is remembered
    func relink() {
        guard !restoring, let m = mainWin, m.isVisible, !m.isMiniaturized else { return }
        let on = chain(from: m)
        let d = UserDefaults.standard, s = CGFloat(view.scale)
        for (key, w) in parts {
            let a = w.isVisible && on.contains { $0 === w }
            if a && w.parent == nil { m.addChildWindow(w, ordered: .above) }
            if !a && w.parent != nil { w.parent?.removeChildWindow(w) }
            guard w.isVisible else { continue }
            d.set(a, forKey: key + "Docked")
            d.set(Double((w.frame.minX - m.frame.minX) / s), forKey: key + "DX")      // skin pixels from the main window's top-left
            d.set(Double((m.frame.maxY - w.frame.maxY) / s), forKey: key + "DY")
            d.set(Double(w.frame.minX), forKey: key + "Left")                         // screen points, for a free window
            d.set(Double(w.frame.maxY), forKey: key + "Top")
        }
    }

    // ---- dragging a window by hand, so it can snap
    func begin(_ w: NSWindow?, _ e: NSEvent) {
        guard let w = w else { return }
        let m = mousePoint(e)
        moving = w
        grab = NSPoint(x: m.x - w.frame.minX, y: m.y - w.frame.minY)
        riders = w === mainWin ? chain(from: w) : []
    }
    func drag(_ e: NSEvent) {
        guard let w = moving else { return }
        let m = mousePoint(e)
        var r = w.frame
        r.origin = NSPoint(x: (m.x - grab.x).rounded(), y: (m.y - grab.y).rounded())
        let others = visible.filter { o in o !== w && !riders.contains { $0 === o } }.map { $0.frame }
        w.setFrameOrigin(snap(r, others, CGFloat(10 * view.scale)))
    }
    func end() {
        if moving == nil { return }
        moving = nil
        riders = []
        relink()
    }
    // the nearest edge within `d`: against the other window's side, or lined up with it
    func snap(_ r: NSRect, _ others: [NSRect], _ d: CGFloat) -> NSPoint {
        var dx: CGFloat = 0, dy: CGFloat = 0, bx = d + 0.5, by = d + 0.5
        for t in others {
            if r.minY < t.maxY + d && r.maxY > t.minY - d {
                for c in [t.maxX - r.minX, t.minX - r.maxX, t.minX - r.minX, t.maxX - r.maxX] where abs(c) < bx { bx = abs(c); dx = c }
            }
            if r.minX < t.maxX + d && r.maxX > t.minX - d {
                for c in [t.maxY - r.minY, t.minY - r.maxY, t.minY - r.minY, t.maxY - r.maxY] where abs(c) < by { by = abs(c); dy = c }
            }
        }
        return NSPoint(x: r.minX + dx, y: r.minY + dy)
    }

    // ---- a window changes size (small-bar switch, resize corner). Its top-left stays, and the windows under it
    // or to its right keep touching it. A window standing on the main window's stack, or left of it, keeps its
    // bottom or right edge instead, so the main window never moves.
    func resize(_ w: NSWindow, _ size: NSSize) {
        let old = w.frame
        if old.size == size { return }
        guard w.isVisible else {
            w.setFrame(NSRect(x: old.minX, y: old.maxY - size.height, width: size.width, height: size.height), display: true)
            return
        }
        let below = chain(from: w) { $0.frame.maxY < old.minY + 1 }, above = chain(from: w) { $0.frame.minY > old.maxY - 1 }
        let right = chain(from: w) { $0.frame.minX > old.maxX - 1 }, left = chain(from: w) { $0.frame.maxX < old.minX + 1 }
        let keepBottom = below.contains { $0 === mainWin }, keepRight = right.contains { $0 === mainWin }
        let dh = size.height - old.height, dw = size.width - old.width
        var plan: [(NSWindow, NSRect)] = visible.filter { $0 !== w }.map { ($0, $0.frame) }
        for i in plan.indices {
            let f = plan[i].0
            if (keepBottom ? above : below).contains(where: { $0 === f }) { plan[i].1.origin.y += keepBottom ? dh : -dh }
            if (keepRight ? left : right).contains(where: { $0 === f }) { plan[i].1.origin.x += keepRight ? -dw : dw }
        }
        w.setFrame(NSRect(x: keepRight ? old.maxX - size.width : old.minX, y: keepBottom ? old.minY : old.maxY - size.height,
                          width: size.width, height: size.height), display: true)
        for (f, r) in plan { f.setFrame(r, display: true) }
        relink()
    }
    // the size 1x / 2x / 3x switch: each group of touching windows grows from its first window's top-left
    func rescale(_ k: CGFloat) {
        var plan: [(NSWindow, NSRect)] = []
        for a in visible where !plan.contains(where: { $0.0 === a }) {
            for g in [a] + chain(from: a) {
                let z = size(of: g)
                let x = a.frame.minX + ((g.frame.minX - a.frame.minX) * k).rounded()
                let top = a.frame.maxY + ((g.frame.maxY - a.frame.maxY) * k).rounded()
                plan.append((g, NSRect(x: x, y: top - z.height, width: z.width, height: z.height)))
            }
        }
        for (w, r) in plan { w.setFrame(r, display: true) }
        relink()
    }

    // ---- showing and hiding
    func hide(_ w: NSWindow) {
        w.parent?.removeChildWindow(w)
        w.orderOut(nil)
        relink()
    }
    func show(_ key: String, _ w: NSWindow) {
        guard let m = mainWin else { return }
        w.setFrame(place(key, w, m), display: true)
        w.level = m.level
        w.orderFront(nil)
        relink()
    }
    // back where it was: at its place on the main window if it was attached and that place still touches and is
    // empty, or at its own place on screen if it was free. Otherwise under the main window's stack (MilkDrop: beside).
    func place(_ key: String, _ w: NSWindow, _ m: NSWindow) -> NSRect {
        let d = UserDefaults.standard, s = CGFloat(view.scale), z = size(of: w)
        let open = visible.filter { $0 !== w }
        if d.object(forKey: key + "Docked") != nil {
            if d.bool(forKey: key + "Docked") {
                let r = NSRect(x: m.frame.minX + (d.double(forKey: key + "DX") * s).rounded(),
                               y: m.frame.maxY - (d.double(forKey: key + "DY") * s).rounded() - z.height, width: z.width, height: z.height)
                let group = [m] + chain(from: m)
                if restoring || (group.contains { touch($0.frame, r) } && !open.contains { $0.frame.insetBy(dx: 1, dy: 1).intersects(r) }) { return r }
            } else {
                let r = NSRect(x: d.double(forKey: key + "Left"), y: d.double(forKey: key + "Top") - z.height, width: z.width, height: z.height)
                if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(r) }) { return r }
            }
        }
        if key == "md" {
            var x = m.frame.maxX
            if let scr = m.screen, x + z.width > scr.visibleFrame.maxX { x = max(scr.visibleFrame.minX, m.frame.minX - z.width) }
            return NSRect(x: x, y: m.frame.maxY - z.height, width: z.width, height: z.height)
        }
        var y = m.frame.minY
        while let hit = open.first(where: { $0.frame.insetBy(dx: 1, dy: 1).intersects(NSRect(x: m.frame.minX, y: y - z.height, width: z.width, height: z.height)) }),
              hit.frame.minY < y { y = hit.frame.minY }
        return NSRect(x: m.frame.minX, y: y - z.height, width: z.width, height: z.height)
    }

    // ---- the free windows go away and come back with the main window, as the attached ones do
    func stow() {
        stowed = parts.map { $0.win }.filter { $0.isVisible && $0.parent == nil }
        for w in stowed { w.orderOut(nil) }
    }
    func unstow() {
        for w in stowed { w.orderFront(nil) }
        stowed = []
    }
    // the app comes forward: so do all its windows, the clicked one on top
    func raiseAll() {
        let key = NSApp.keyWindow
        for w in visible where w !== key { w.orderFront(nil) }
        key?.orderFront(nil)
    }
}

final class SkinWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

func writePNG(_ img: CGImage, _ path: String, scale: Int) {
    let w = img.width * scale, h = img.height * scale
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .none
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    let dst = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(dst, ctx.makeImage()!, nil)
    CGImageDestinationFinalize(dst)
}

let theSkin = Skin()
let web = VLCWeb()

// ---- command-line modes used when building: a still of the window, and the app icon
if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
    let v = SkinView(frame: .zero)
    v.shade = args.contains("--shade")
    v.scroll = 0
    v.vlc.poll()
    web.readConfig()
    web.pollStatus()
    web.pollPlaylist()
    RunLoop.main.run(until: Date().addingTimeInterval(1.5))
    v.render()
    writePNG(v.frameImage(), args[i + 1], scale: 3)
    if let j = args.firstIndex(of: "--enqueue"), j + 1 < args.count {
        let before = web.items.count
        web.enqueue([URL(fileURLWithPath: args[j + 1])])
        let end = Date().addingTimeInterval(60)
        while web.pending > 0 && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        print("enqueue: \(before) -> \(web.items.count) items; last three: \(web.items.suffix(3).map { $0.name })")
    }
    if args.contains("--pltest") {
        _ = NSApplication.shared
        let pv = PlaylistView(main: v)
        func settle() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let end = Date().addingTimeInterval(30)
            while web.pending > 0 && Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.1)) }
            web.pollPlaylist()
            RunLoop.main.run(until: Date().addingTimeInterval(1))
        }
        let n0 = web.items.count
        pv.selection = Set(web.items.dropFirst().prefix(2).map { $0.id })
        pv.removeSelected(); settle()
        let n1 = web.items.count
        pv.selectAll(); let sel = pv.selection.count
        pv.removeSelected(); settle()
        print("pltest: \(n0) items -> remove 2 -> \(n1) -> select all (\(sel)) + remove -> \(web.items.count)")
    }
    if let j = args.firstIndex(of: "--eq"), j + 1 < args.count {
        let ev = EQView(main: v)
        ev.shade = args.contains("--eqshade")
        ev.render()
        writePNG(ev.canvas.image(), args[j + 1], scale: 3)
        print("eq on=\(web.eqOn) preamp=\(web.eqPreamp) bands=\(web.eqBands)")
    }
    if let j = args.firstIndex(of: "--playlist"), j + 1 < args.count {
        _ = NSApplication.shared
        let pv = PlaylistView(main: v)
        pv.shade = args.contains("--plshade")
        if args.contains("--wide") { pv.cols = 6 }
        if args.contains("--selall") { pv.selectAll() } else if let id = web.items.dropFirst().first?.id { pv.selection = [id] }
        pv.frame = NSRect(x: 0, y: 0, width: pv.pw * v.scale, height: pv.ph * v.scale)
        pv.render()
        let rep = pv.bitmapImageRepForCachingDisplay(in: pv.bounds)!
        pv.cacheDisplay(in: pv.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: args[j + 1]))
        print("web available=\(web.available) random=\(web.random) loop=\(web.loop) kbps=\(web.kbps) khz=\(web.khz) current=\(web.currentID) items=\(web.items.count)")
    }
    let s = v.vlc.state
    print("running=\(s.running) denied=\(s.denied) playing=\(s.playing) item=\(s.hasItem) title=\(s.title) time=\(s.time) dur=\(s.dur) vol=\(s.vol)")
    exit(0)
}
if let i = args.firstIndex(of: "--icon"), i + 1 < args.count {
    let skin = Skin()
    let m = skin.sheets["main"]!
    var px = [UInt32](repeating: 0, count: 16 * 16)
    for y in 0..<16 { for x in 0..<16 { px[y * 16 + x] = m.px[(90 + y) * m.w + 250 + x] | 0xFF000000 } }
    let data = px.withUnsafeBufferPointer { Data(buffer: $0) }
    let img = CGImage(width: 16, height: 16, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 64,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                      provider: CGDataProvider(data: data as CFData)!, decode: nil, shouldInterpolate: false,
                      intent: .defaultIntent)!
    writePNG(img, args[i + 1], scale: 64)
    exit(0)
}

// ---------------------------------------------------------------- app
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: SkinWindow!
    var view: SkinView!
    var timer: Timer?

    func applicationDidFinishLaunching(_ n: Notification) {
        view = SkinView(frame: .zero)
        let size = NSSize(width: W * view.scale, height: view.fbH * view.scale)
        window = SkinWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless, .miniaturizable],
                            backing: .buffered, defer: false)
        window.title = "VLC Winamp Skin"
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.hasShadow = true
        window.contentView = view
        window.delegate = self
        window.level = UserDefaults.standard.bool(forKey: "onTop") ? .floating : .normal
        let d = UserDefaults.standard
        if d.object(forKey: "left") != nil {
            window.setFrameTopLeftPoint(NSPoint(x: d.double(forKey: "left"), y: d.double(forKey: "top")))
        } else if let scr = NSScreen.main {
            let f = scr.visibleFrame
            window.setFrameTopLeftPoint(NSPoint(x: f.minX + 80, y: f.maxY - 80))
        }
        if let scr = window.screen ?? NSScreen.main, !scr.visibleFrame.intersects(window.frame) {
            window.setFrameTopLeftPoint(NSPoint(x: scr.visibleFrame.minX + 80, y: scr.visibleFrame.maxY - 80))
        }
        let main = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu()
        appMenu.addItem(withTitle: "About This Skin", action: #selector(SkinView.menuAbout), keyEquivalent: "").target = view
        appMenu.addItem(withTitle: "Quit Skin", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        main.addItem(appItem)
        NSApp.mainMenu = main

        let pv = PlaylistView(main: view)
        let pwin = SkinWindow(contentRect: NSRect(x: 0, y: 0, width: pv.pw * view.scale, height: pv.ph * view.scale),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        pwin.title = "VLC Winamp Playlist"
        pwin.isReleasedWhenClosed = false
        pwin.backgroundColor = .black
        pwin.hasShadow = true
        pwin.contentView = pv
        view.plView = pv
        view.plWindow = pwin
        let ev = EQView(main: view)
        let ewin = SkinWindow(contentRect: NSRect(x: 0, y: 0, width: W * view.scale, height: ev.ph * view.scale),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        ewin.title = "VLC Winamp Equalizer"
        ewin.isReleasedWhenClosed = false
        ewin.backgroundColor = .black
        ewin.hasShadow = true
        ewin.contentView = ev
        view.eqView = ev
        view.eqWindow = ewin
        web.onChange = { [weak self] in self?.view.redraw(); self?.view.plView?.redraw(); self?.view.eqView?.redraw() }
        web.readConfig()
        web.pollStatus()

        // VLC's own window is put away when VLC starts
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            if app?.bundleIdentifier == vlcID { self?.view.hideTries = 40 }
        }
        if let v = NSRunningApplication.runningApplications(withBundleIdentifier: vlcID).first,
           let started = v.launchDate, Date().timeIntervalSince(started) < 20 { view.hideTries = 40 }
        if args.contains("--hide-vlc-window") { view.hideTries = 40 }
        // the skin goes away with VLC
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] n in
            let gone = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard gone?.bundleIdentifier == vlcID else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { if self?.view.vlc.isRunning == false { NSApp.terminate(nil) } }
        }

        view.refresh()
        window.makeKeyAndOrderFront(nil)
        view.layout.restoring = true
        if UserDefaults.standard.bool(forKey: "eqVisible") { view.toggleEQ() }
        if UserDefaults.standard.bool(forKey: "mdVisible") { view.toggleMilk() }
        if UserDefaults.standard.bool(forKey: "plVisible") { view.togglePlaylist() }
        view.layout.restoring = false
        view.layout.relink()
        window.makeFirstResponder(view)
        NSApp.activate(ignoringOtherApps: true)
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in self?.view.onTimer() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }
    func applicationWillTerminate(_ n: Notification) { view.milkFrame?.milk.stop() }
    func windowDidMove(_ n: Notification) {
        UserDefaults.standard.set(Double(window.frame.minX), forKey: "left")
        UserDefaults.standard.set(Double(window.frame.maxY), forKey: "top")
    }
    func windowWillMiniaturize(_ n: Notification) { view.layout.stow() }
    func windowDidDeminiaturize(_ n: Notification) { view.layout.unstow() }
    func applicationDidBecomeActive(_ n: Notification) { view?.layout.raiseAll() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if window.isMiniaturized { window.deminiaturize(nil) }
        window.makeKeyAndOrderFront(nil)
        return true
    }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
