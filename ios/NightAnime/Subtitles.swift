import AVFoundation
import CoreGraphics
import CoreImage
import CoreText
import UIKit

// Субтитры для AVPlayer. AVFoundation не умеет ASS, поэтому файл разбирается здесь, а строки рисуются
// поверх кадра: CoreText раскладывает текст, контуры глифов обводятся, получают тень и заливку.
// Поддержано: стили, \N, \an/\a и выравнивание стиля, \pos (\move — начальная точка), MarginL/R/V,
// жирный, курсив, подчёркивание, цвет и прозрачность, обводка, тень, плашка (BorderStyle 3), \fad,
// раздвигание одновременных реплик. Караоке, \t, повороты, \clip и рисунки \p упрощаются или пропускаются.

struct SubColor: Equatable {
    var r: CGFloat, g: CGFloat, b: CGFloat, a: CGFloat
    static let white = SubColor(r: 1, g: 1, b: 1, a: 1), black = SubColor(r: 0, g: 0, b: 0, a: 1)
    var cg: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: a) }
    var opaque: CGColor { CGColor(srgbRed: r, green: g, blue: b, alpha: 1) }
    func with(alpha: CGFloat) -> SubColor { var c = self; c.a = alpha; return c }
    // ASS хранит цвет как &HAABBGGRR (в тегах — &HBBGGRR&), альфа 00 — непрозрачно. В SSA бывает десятичное число.
    static func ass(_ s: String, keepAlpha: CGFloat? = nil) -> SubColor? {
        guard let v = number(s) else { return nil }
        let c = SubColor(r: CGFloat(v & 0xFF) / 255, g: CGFloat(v >> 8 & 0xFF) / 255, b: CGFloat(v >> 16 & 0xFF) / 255, a: 1 - CGFloat(v >> 24 & 0xFF) / 255)
        return keepAlpha.map { c.with(alpha: $0) } ?? c
    }
    static func alpha(_ s: String) -> CGFloat? { number(s).map { 1 - CGFloat($0 & 0xFF) / 255 } }
    private static func number(_ s: String) -> UInt32? {
        let t = s.trimmingCharacters(in: .whitespaces).uppercased()
        if t.contains("H") || t.contains("&") {
            let hex = t.filter { $0.isHexDigit }
            return hex.isEmpty ? nil : UInt32(hex.suffix(8), radix: 16)
        }
        return Int64(t).map { UInt32(truncatingIfNeeded: $0) }
    }
}

struct SubStyle {
    var name = "Default", font = "Arial", size: CGFloat = 40
    var primary = SubColor.white, outline = SubColor.black, back = SubColor(r: 0, g: 0, b: 0, a: 0.5)
    var bold = false, italic = false, underline = false, strike = false
    var spacing: CGFloat = 0, borderStyle = 1, bord: CGFloat = 2, shad: CGFloat = 1
    var align = 2, marginL: CGFloat = 20, marginR: CGFloat = 20, marginV: CGFloat = 20
}

struct SubRun { var text: String; var style: SubStyle }

struct SubCue {
    var start: Double, end: Double, layer = 0, order = 0
    var align = 2, pos: CGPoint? = nil
    var marginL: CGFloat = 0, marginR: CGFloat = 0, marginV: CGFloat = 0
    var fadeIn = 0.0, fadeOut = 0.0, boxed = false
    var runs: [SubRun] = []
    // Прозрачность для \fad: 1 — полностью видно.
    func opacity(at t: Double) -> CGFloat {
        var o = 1.0
        if fadeIn > 0, t - start < fadeIn { o = min(o, max(0, (t - start) / fadeIn)) }
        if fadeOut > 0, end - t < fadeOut { o = min(o, max(0, (end - t) / fadeOut)) }
        return CGFloat(o)
    }
}

final class SubtitleScript {
    let width: CGFloat, height: CGFloat
    let cues: [SubCue]
    init(width: CGFloat, height: CGFloat, cues: [SubCue]) {
        self.width = width; self.height = height
        self.cues = cues.sorted { $0.start != $1.start ? $0.start < $1.start : $0.order < $1.order }
    }

    static func parse(_ text: String) -> SubtitleScript? {
        let body = text.hasPrefix("\u{FEFF}") ? String(text.dropFirst()) : text
        let script = body.contains("[Events]") || body.range(of: "[events]", options: .caseInsensitive) != nil ? parseASS(body) : parseSRT(body)
        return script.cues.isEmpty ? nil : script
    }

    // MARK: ASS / SSA
    private static func parseASS(_ text: String) -> SubtitleScript {
        var section = "", resX: CGFloat = 0, resY: CGFloat = 0, wrapHard = false, legacy = false
        var styleFormat = ["name", "fontname", "fontsize", "primarycolour", "secondarycolour", "outlinecolour", "backcolour", "bold", "italic", "underline", "strikeout", "scalex", "scaley", "spacing", "angle", "borderstyle", "outline", "shadow", "alignment", "marginl", "marginr", "marginv", "encoding"]
        var eventFormat = ["layer", "start", "end", "style", "name", "marginl", "marginr", "marginv", "effect", "text"]
        var styles: [String: SubStyle] = [:], firstStyle: SubStyle?
        var dialogue: [String] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("[") { section = line.lowercased(); legacy = section == "[v4 styles]"; continue }
            guard !line.hasPrefix(";"), let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
            switch section {
            case "[script info]":
                if key == "playresx" { resX = CGFloat(Double(value) ?? 0) }
                if key == "playresy" { resY = CGFloat(Double(value) ?? 0) }
                if key == "wrapstyle" { wrapHard = value == "2" }
            case "[v4+ styles]", "[v4 styles]", "[v4++ styles]":
                if key == "format" { styleFormat = fields(value) }
                if key == "style" {
                    let s = style(split(value, count: styleFormat.count), format: styleFormat, legacy: legacy)
                    styles[s.name] = s; if firstStyle == nil { firstStyle = s }
                }
            case "[events]":
                if key == "format" { eventFormat = fields(value) }
                if key == "dialogue" { dialogue.append(value) }
            default: break
            }
        }
        // Как в libass: без PlayRes — 384×288, при одном известном размере второй выводится из 4:3.
        if resX <= 0 && resY <= 0 { resX = 384; resY = 288 }
        else if resY <= 0 { resY = resX == 1280 ? 1024 : resX * 3 / 4 }
        else if resX <= 0 { resX = resY == 1024 ? 1280 : resY * 4 / 3 }
        let fallback = styles["Default"] ?? firstStyle ?? SubStyle()
        var cues: [SubCue] = []
        for (order, line) in dialogue.enumerated() {
            let parts = split(line, count: eventFormat.count)
            var f: [String: String] = [:]
            for (i, name) in eventFormat.enumerated() where i < parts.count { f[name] = parts[i] }
            guard let start = time(f["start"]), let end = time(f["end"]), end > start else { continue }
            var name = (f["style"] ?? "").trimmingCharacters(in: .whitespaces)
            if name.hasPrefix("*") { name.removeFirst() }
            let base = styles[name] ?? fallback
            var cue = SubCue(start: start, end: end, layer: Int(f["layer"] ?? "") ?? 0, order: order, align: base.align)
            cue.marginL = margin(f["marginl"], base.marginL); cue.marginR = margin(f["marginr"], base.marginR); cue.marginV = margin(f["marginv"], base.marginV)
            cue.boxed = base.borderStyle == 3
            cue.runs = runs(f["text"] ?? "", base: base, styles: styles, wrapHard: wrapHard, cue: &cue)
            if cue.runs.contains(where: { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { cues.append(cue) }
        }
        return SubtitleScript(width: resX, height: resY, cues: cues)
    }
    private static func fields(_ s: String) -> [String] { s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() } }
    // Последнее поле (текст) может содержать запятые.
    private static func split(_ s: String, count: Int) -> [String] { s.split(separator: ",", maxSplits: max(0, count - 1), omittingEmptySubsequences: false).map(String.init) }
    private static func margin(_ v: String?, _ base: CGFloat) -> CGFloat { let m = CGFloat(Double((v ?? "").trimmingCharacters(in: .whitespaces)) ?? 0); return m > 0 ? m : base }
    private static func time(_ s: String?) -> Double? {
        guard let s else { return nil }
        let p = s.trimmingCharacters(in: .whitespaces).split(separator: ":")
        guard p.count == 3, let h = Double(p[0]), let m = Double(p[1]), let sec = Double(p[2]) else { return nil }
        return h * 3600 + m * 60 + sec
    }
    static func legacyAlign(_ a: Int) -> Int { let h = a & 3 == 0 ? 2 : a & 3; return h + (a & 4 != 0 ? 6 : a & 8 != 0 ? 3 : 0) }
    private static func flag(_ v: String) -> Bool { (Int(v.trimmingCharacters(in: .whitespaces)) ?? 0) != 0 }
    private static func style(_ v: [String], format: [String], legacy: Bool) -> SubStyle {
        var s = SubStyle()
        for (i, key) in format.enumerated() where i < v.count {
            let x = v[i].trimmingCharacters(in: .whitespaces), n = CGFloat(Double(x) ?? 0)
            switch key {
            case "name": s.name = x
            case "fontname": if !x.isEmpty { s.font = x.hasPrefix("@") ? String(x.dropFirst()) : x }
            case "fontsize": if n > 0 { s.size = n }
            case "primarycolour": s.primary = SubColor.ass(x) ?? s.primary
            case "outlinecolour", "tertiarycolour": s.outline = SubColor.ass(x) ?? s.outline
            case "backcolour": s.back = SubColor.ass(x) ?? s.back
            case "bold": s.bold = flag(x)
            case "italic": s.italic = flag(x)
            case "underline": s.underline = flag(x)
            case "strikeout": s.strike = flag(x)
            case "spacing": s.spacing = n
            case "borderstyle": s.borderStyle = Int(n)
            case "outline": s.bord = max(0, n)
            case "shadow": s.shad = max(0, n)
            case "alignment": let a = Int(n); s.align = legacy ? legacyAlign(a) : (1...9).contains(a) ? a : 2
            case "marginl": s.marginL = n
            case "marginr": s.marginR = n
            case "marginv": s.marginV = n
            default: break
            }
        }
        return s
    }

    // Теги переопределения {\...}: меняют стиль следующих кусков текста или всю реплику (\an, \pos, \fad).
    private static let tagNames = ["xbord", "ybord", "xshad", "yshad", "alpha", "iclip", "fscx", "fscy", "fade", "bord", "shad", "blur", "clip", "move", "pos", "org", "fad", "fax", "fay", "frx", "fry", "frz", "fsp", "an", "be", "fn", "fs", "fr", "fe", "kf", "ko", "1c", "2c", "3c", "4c", "1a", "2a", "3a", "4a", "b", "i", "u", "s", "c", "a", "k", "K", "q", "r", "p", "t"]
    static func runs(_ text: String, base: SubStyle, styles: [String: SubStyle], wrapHard: Bool, cue: inout SubCue) -> [SubRun] {
        var st = base, reset = base, drawing = false, buf = "", out: [SubRun] = []
        var alignSet = false
        func flush() { if !buf.isEmpty { out.append(SubRun(text: buf, style: st)); buf = "" } }
        func args(_ v: String) -> [Double] {
            v.trimmingCharacters(in: CharacterSet(charactersIn: "() ")).split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }
        func apply(_ block: String) {
            var tags: [String] = [], cur = "", depth = 0, started = false
            for ch in block {
                if ch == "\\" && depth == 0 { if started { tags.append(cur) }; cur = ""; started = true; continue }
                guard started else { continue }
                if ch == "(" { depth += 1 } else if ch == ")" { depth = max(0, depth - 1) }
                cur.append(ch)
            }
            if started { tags.append(cur) }
            for tag in tags {
                let t = tag.trimmingCharacters(in: .whitespaces)
                guard let name = tagNames.first(where: { t.hasPrefix($0) }) else { continue }
                let v = String(t.dropFirst(name.count)).trimmingCharacters(in: .whitespaces)
                let num = Double(v).map { CGFloat($0) }
                switch name {
                case "b": if let n = Int(v) { st.bold = n == 1 || n >= 600 } else { st.bold = reset.bold }
                case "i": st.italic = v.isEmpty ? reset.italic : flag(v)
                case "u": st.underline = v.isEmpty ? reset.underline : flag(v)
                case "s": st.strike = v.isEmpty ? reset.strike : flag(v)
                case "fn": st.font = v.isEmpty ? reset.font : v
                case "fs": if let n = num, n > 0 { st.size = n } else if v.isEmpty { st.size = reset.size }
                case "fsp": st.spacing = num ?? reset.spacing
                case "c", "1c": st.primary = v.isEmpty ? reset.primary : SubColor.ass(v, keepAlpha: st.primary.a) ?? st.primary
                case "3c": st.outline = v.isEmpty ? reset.outline : SubColor.ass(v, keepAlpha: st.outline.a) ?? st.outline
                case "4c": st.back = v.isEmpty ? reset.back : SubColor.ass(v, keepAlpha: st.back.a) ?? st.back
                case "alpha":
                    if let a = SubColor.alpha(v) { st.primary.a = a; st.outline.a = a; st.back.a = a }
                    else { st.primary.a = reset.primary.a; st.outline.a = reset.outline.a; st.back.a = reset.back.a }
                case "1a": st.primary.a = SubColor.alpha(v) ?? reset.primary.a
                case "3a": st.outline.a = SubColor.alpha(v) ?? reset.outline.a
                case "4a": st.back.a = SubColor.alpha(v) ?? reset.back.a
                case "an": if !alignSet, let n = Int(v), (1...9).contains(n) { cue.align = n; alignSet = true }
                case "a": if !alignSet, let n = Int(v), n > 0 { cue.align = legacyAlign(n); alignSet = true }
                case "pos", "move": let a = args(v); if cue.pos == nil, a.count >= 2 { cue.pos = CGPoint(x: a[0], y: a[1]) }
                case "fad": let a = args(v); if a.count == 2 { cue.fadeIn = a[0] / 1000; cue.fadeOut = a[1] / 1000 }
                case "fade": let a = args(v); if a.count == 7 { cue.fadeIn = a[4] / 1000; cue.fadeOut = max(0, (cue.end - cue.start) - a[5] / 1000) }
                case "bord", "xbord", "ybord": st.bord = max(0, num ?? reset.bord)
                case "shad", "xshad", "yshad": st.shad = max(0, num ?? reset.shad)
                case "p": drawing = (Int(v) ?? 0) > 0
                case "r": st = v.isEmpty ? base : styles[v] ?? base; reset = st
                default: break // караоке, \t, повороты, масштаб, размытие, \clip — без анимации
                }
            }
        }
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if c == "{", let close = chars[(i + 1)...].firstIndex(of: "}") {
                flush(); apply(String(chars[(i + 1)..<close])); i = close + 1; continue
            }
            if c == "\\", i + 1 < chars.count, "Nnh".contains(chars[i + 1]) {
                if !drawing { buf += chars[i + 1] == "N" ? "\n" : chars[i + 1] == "h" ? "\u{00A0}" : (wrapHard ? "\n" : " ") }
                i += 2; continue
            }
            if !drawing { buf.append(c) }
            i += 1
        }
        flush()
        return out
    }

    // MARK: SRT / WebVTT — теги <i>, <b>, <u>, <font color> превращаются в теги ASS.
    private static func parseSRT(_ text: String) -> SubtitleScript {
        var base = SubStyle(); base.size = 46; base.bord = 2.5; base.shad = 1; base.marginV = 34; base.marginL = 40; base.marginR = 40
        var cues: [SubCue] = []
        let blocks = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n").components(separatedBy: "\n\n")
        for block in blocks {
            let lines = block.components(separatedBy: "\n")
            guard let idx = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let times = lines[idx].components(separatedBy: "-->")
            guard times.count == 2, let start = srtTime(times[0]), let end = srtTime(times[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? ""), end > start else { continue }
            let body = lines[(idx + 1)...].filter { !$0.isEmpty }.joined(separator: "\\N")
            var cue = SubCue(start: start, end: end, order: cues.count, align: 2, marginL: base.marginL, marginR: base.marginR, marginV: base.marginV)
            cue.runs = runs(markup(body), base: base, styles: [:], wrapHard: false, cue: &cue)
            if !cue.runs.isEmpty { cues.append(cue) }
        }
        return SubtitleScript(width: 1280, height: 720, cues: cues)
    }
    private static func srtTime(_ s: String) -> Double? {
        let p = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard p.count >= 2, let sec = Double(p[p.count - 1]), let m = Double(p[p.count - 2]) else { return nil }
        return (p.count == 3 ? (Double(p[0]) ?? 0) * 3600 : 0) + m * 60 + sec
    }
    private static func markup(_ s: String) -> String {
        var out = "", i = s.startIndex
        while i < s.endIndex {
            if s[i] == "<", let close = s[i...].firstIndex(of: ">") {
                let tag = s[s.index(after: i)..<close].lowercased()
                switch tag {
                case "i", "b", "u", "s": out += "{\\\(tag)1}"
                case "/i", "/b", "/u", "/s": out += "{\\\(tag.dropFirst())0}"
                case "/font": out += "{\\c}"
                default:
                    if tag.hasPrefix("font"), let r = tag.range(of: "#") {
                        let hex = tag[r.upperBound...].prefix(6)
                        if hex.count == 6 { out += "{\\c&H\(hex.suffix(2))\(hex.dropFirst(2).prefix(2))\(hex.prefix(2))&}" }
                    }
                }
                i = s.index(after: close); continue
            }
            out.append(s[i]); i = s.index(after: i)
        }
        return out.replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">").replacingOccurrences(of: "&nbsp;", with: "\u{00A0}").replacingOccurrences(of: "&amp;", with: "&")
    }
}

// MARK: - Рисование

struct SubtitleImage { let image: CGImage; let rect: CGRect } // rect — в пикселях кадра, начало координат внизу слева

private final class RunPaint: NSObject {
    let style: SubStyle, scale: CGFloat, fakeBold: Bool, fakeItalic: Bool
    init(_ s: SubStyle, scale: CGFloat, fakeBold: Bool, fakeItalic: Bool) { style = s; self.scale = scale; self.fakeBold = fakeBold; self.fakeItalic = fakeItalic }
}
private let paintKey = NSAttributedString.Key("YoruSubPaint")

final class SubtitleRenderer: @unchecked Sendable {
    let script: SubtitleScript
    private let lock = NSLock()
    private var _delay = 0.0, _enabled = true
    private var cacheKey = "", cached: SubtitleImage?
    private var fonts: [String: (UIFont, Bool, Bool)] = [:]
    init(_ script: SubtitleScript) { self.script = script }

    // Сдвиг субтитров в секундах: плюс — позже.
    var delay: Double { get { lock.withLock { _delay } } set { lock.withLock { _delay = newValue } } }
    var enabled: Bool { get { lock.withLock { _enabled } } set { lock.withLock { _enabled = newValue } } }

    // Вызывается и из компоновщика видео (фоновый поток), и из главного потока; картинка кэшируется, пока набор реплик тот же.
    func image(at time: Double, size: CGSize) -> SubtitleImage? {
        lock.lock(); defer { lock.unlock() }
        guard _enabled, size.width >= 16, size.height >= 16, time.isFinite else { return nil }
        let t = time - _delay
        var active: [(Int, CGFloat)] = []
        for (i, c) in script.cues.enumerated() {
            if c.start > t { break }
            if t < c.end { active.append((i, (c.opacity(at: t) * 20).rounded() / 20)) }
        }
        guard !active.isEmpty else { return nil }
        let key = "\(Int(size.width))x\(Int(size.height))|" + active.map { "\($0.0):\($0.1)" }.joined(separator: ",")
        if key == cacheKey { return cached }
        cacheKey = key; cached = render(active, size: size)
        return cached
    }

    private struct Paint { let path: CGPath; let color: CGColor; let width: CGFloat? }
    private struct Drawn { let layer: Int, order: Int, alpha: CGFloat; var shadows: [Paint] = [], shadowAlpha: CGFloat = 1, outlines: [Paint] = [], fills: [Paint] = [], bounds = CGRect.null }

    private func render(_ active: [(Int, CGFloat)], size: CGSize) -> SubtitleImage? {
        let sx = size.width / script.width, sy = size.height / script.height
        var occupied: [String: [CGRect]] = [:], drawn: [Drawn] = []
        for (i, alpha) in active where alpha > 0 {
            if let d = layout(script.cues[i], size: size, sx: sx, sy: sy, alpha: alpha, occupied: &occupied) { drawn.append(d) }
        }
        let bounds = drawn.reduce(CGRect.null) { $0.union($1.bounds) }.integral.intersection(CGRect(origin: .zero, size: size))
        guard !bounds.isNull, bounds.width >= 1, bounds.height >= 1, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(bounds.width), height: Int(bounds.height), bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: -bounds.minX, y: -bounds.minY)
        ctx.setLineJoin(.round); ctx.setLineCap(.round); ctx.setShouldAntialias(true)
        func draw(_ paints: [Paint]) {
            for p in paints {
                ctx.addPath(p.path)
                if let w = p.width { ctx.setStrokeColor(p.color); ctx.setLineWidth(w); ctx.strokePath() } else { ctx.setFillColor(p.color); ctx.fillPath() }
            }
        }
        for d in drawn.sorted(by: { $0.layer != $1.layer ? $0.layer < $1.layer : $0.order < $1.order }) {
            if d.alpha < 1 { ctx.setAlpha(d.alpha); ctx.beginTransparencyLayer(auxiliaryInfo: nil) }
            if !d.shadows.isEmpty {
                // Тень рисуется непрозрачной в отдельном слое, чтобы заливка и обводка тени не складывали прозрачность.
                ctx.setAlpha(d.shadowAlpha); ctx.beginTransparencyLayer(auxiliaryInfo: nil); draw(d.shadows); ctx.endTransparencyLayer(); ctx.setAlpha(1)
            }
            draw(d.outlines); draw(d.fills)
            if d.alpha < 1 { ctx.endTransparencyLayer(); ctx.setAlpha(1) }
        }
        return ctx.makeImage().map { SubtitleImage(image: $0, rect: bounds) }
    }

    private func font(_ s: SubStyle, size: CGFloat) -> (UIFont, Bool, Bool) {
        let key = "\(s.font)|\(Int(size * 4))|\(s.bold)|\(s.italic)"
        if let f = fonts[key] { return f }
        var f = UIFont(name: s.font, size: size) ?? UIFont.systemFont(ofSize: size)
        // В ASS размер шрифта — высота строки (ascender + descender), а не кегль.
        let line = f.ascender - f.descender
        if line > 0 { f = f.withSize(size * size / line) }
        var fakeBold = false, fakeItalic = false
        var traits: UIFontDescriptor.SymbolicTraits = []
        if s.bold { traits.insert(.traitBold) }
        if s.italic { traits.insert(.traitItalic) }
        if !traits.isEmpty {
            if let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(traits)) { f = UIFont(descriptor: d, size: f.pointSize) }
            else { fakeBold = s.bold; fakeItalic = s.italic }
        }
        let result = (f, fakeBold, fakeItalic)
        if fonts.count > 64 { fonts.removeAll() }
        fonts[key] = result
        return result
    }

    private struct Line { let line: CTLine?; let width: CGFloat, ascent: CGFloat, descent: CGFloat }

    private func layout(_ cue: SubCue, size: CGSize, sx: CGFloat, sy: CGFloat, alpha: CGFloat, occupied: inout [String: [CGRect]]) -> Drawn? {
        let text = NSMutableAttributedString()
        for run in cue.runs where !run.text.isEmpty {
            let (f, fb, fi) = font(run.style, size: run.style.size * sy)
            var attrs: [NSAttributedString.Key: Any] = [.font: f, paintKey: RunPaint(run.style, scale: sy, fakeBold: fb, fakeItalic: fi)]
            if run.style.spacing != 0 { attrs[.kern] = run.style.spacing * sx }
            text.append(NSAttributedString(string: run.text, attributes: attrs))
        }
        guard text.length > 0 else { return nil }
        let wrapWidth = max(40, cue.pos == nil ? size.width - (cue.marginL + cue.marginR) * sx : size.width * 0.96)

        // Строки: \N — жёсткий перенос, длинные абзацы переносятся по словам и выравниваются по длине.
        var lines: [Line] = []
        let ns = text.string as NSString
        var loc = 0
        while loc <= ns.length {
            let nl = ns.range(of: "\n", range: NSRange(location: loc, length: ns.length - loc))
            let end = nl.location == NSNotFound ? ns.length : nl.location
            if end == loc {
                let f = text.attribute(.font, at: min(loc, ns.length - 1), effectiveRange: nil) as? UIFont
                lines.append(Line(line: nil, width: 0, ascent: f?.ascender ?? 0, descent: -(f?.descender ?? 0)))
            } else {
                lines += wrap(text.attributedSubstring(from: NSRange(location: loc, length: end - loc)), width: wrapWidth)
            }
            if nl.location == NSNotFound { break }
            loc = end + 1
        }
        let blockW = lines.map(\.width).max() ?? 0, blockH = lines.reduce(0) { $0 + $1.ascent + $1.descent }
        guard blockW > 0 else { return nil }

        // Размещение блока (y сверху вниз), как в ASS: \an задаёт угол/край, \pos — точку привязки.
        let h = (cue.align - 1) % 3, v = (cue.align - 1) / 3 // h: 0 влево, 1 центр, 2 вправо; v: 0 низ, 1 середина, 2 верх
        var left: CGFloat, top: CGFloat
        if let p = cue.pos {
            let ax = p.x * sx, ay = p.y * sy
            left = h == 0 ? ax : h == 1 ? ax - blockW / 2 : ax - blockW
            top = v == 0 ? ay - blockH : v == 1 ? ay - blockH / 2 : ay
        } else {
            let ml = cue.marginL * sx, mr = cue.marginR * sx, mv = cue.marginV * sy
            left = h == 0 ? ml : h == 1 ? ml + (size.width - ml - mr - blockW) / 2 : size.width - mr - blockW
            top = v == 0 ? size.height - mv - blockH : v == 1 ? (size.height - blockH) / 2 : mv
            // Одновременные реплики не налезают друг на друга: нижние поднимаются, верхние опускаются.
            if v != 1 {
                let group = "\(cue.layer)-\(v)"
                var rect = CGRect(x: left, y: top, width: blockW, height: blockH)
                for _ in 0..<16 {
                    guard let hit = occupied[group, default: []].first(where: { $0.intersects(rect) }) else { break }
                    rect.origin.y = v == 0 ? hit.minY - blockH : hit.maxY
                }
                top = rect.minY; occupied[group, default: []].append(rect)
            }
        }

        var d = Drawn(layer: cue.layer, order: cue.order, alpha: alpha)
        var lineTop = top, maxPad: CGFloat = 0
        for l in lines {
            defer { lineTop += l.ascent + l.descent }
            guard let line = l.line else { continue }
            let x = h == 0 ? left : h == 1 ? left + (blockW - l.width) / 2 : left + blockW - l.width
            let baseline = size.height - (lineTop + l.ascent) // в координатах CoreGraphics (y снизу вверх)
            for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
                let n = CTRunGetGlyphCount(run)
                let attrs = CTRunGetAttributes(run) as NSDictionary
                guard n > 0, let paint = attrs[paintKey] as? RunPaint, let fontRef = attrs[NSAttributedString.Key.font] else { continue }
                let font = fontRef as! CTFont
                var glyphs = [CGGlyph](repeating: 0, count: n), positions = [CGPoint](repeating: .zero, count: n)
                CTRunGetGlyphs(run, CFRange(location: 0, length: 0), &glyphs)
                CTRunGetPositions(run, CFRange(location: 0, length: 0), &positions)
                let path = CGMutablePath()
                for g in 0..<n {
                    var m = CGAffineTransform(translationX: x + positions[g].x, y: baseline + positions[g].y)
                    if paint.fakeItalic { m = CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0).concatenating(m) }
                    if let gp = CTFontCreatePathForGlyph(font, glyphs[g], &m) { path.addPath(gp) }
                }
                let s = paint.style, scale = paint.scale
                if s.underline || s.strike {
                    let w = CGFloat(CTRunGetTypographicBounds(run, CFRange(location: 0, length: 0), nil, nil, nil))
                    let x0 = x + (positions.first?.x ?? 0), thick = max(1, CTFontGetUnderlineThickness(font))
                    if s.underline { path.addRect(CGRect(x: x0, y: baseline + CTFontGetUnderlinePosition(font) - thick / 2, width: w, height: thick)) }
                    if s.strike { path.addRect(CGRect(x: x0, y: baseline + CTFontGetXHeight(font) / 2 - thick / 2, width: w, height: thick)) }
                }
                guard !path.isEmpty else { continue }
                let bord = s.bord * scale, shad = s.shad * scale
                maxPad = max(maxPad, bord + shad + 2)
                if cue.boxed {
                    // BorderStyle 3: плашка цвета обводки под строкой, тень — сдвинутая плашка.
                    let box = path.boundingBoxOfPath.insetBy(dx: -max(bord, 2), dy: -max(bord, 2))
                    d.outlines.append(Paint(path: CGPath(rect: box, transform: nil), color: s.outline.cg, width: nil))
                    if shad > 0, s.back.a > 0 { d.shadows.append(Paint(path: CGPath(rect: box.offsetBy(dx: shad, dy: -shad), transform: nil), color: s.back.opaque, width: nil)); d.shadowAlpha = s.back.a }
                } else {
                    if bord > 0, s.outline.a > 0 { d.outlines.append(Paint(path: path, color: s.outline.cg, width: bord * 2)) }
                    if shad > 0, s.back.a > 0 {
                        var off = CGAffineTransform(translationX: shad, y: -shad)
                        if let moved = path.copy(using: &off) {
                            d.shadows.append(Paint(path: moved, color: s.back.opaque, width: nil))
                            if bord > 0 { d.shadows.append(Paint(path: moved, color: s.back.opaque, width: bord * 2)) }
                            d.shadowAlpha = s.back.a
                        }
                    }
                }
                if s.primary.a > 0 {
                    d.fills.append(Paint(path: path, color: s.primary.cg, width: nil))
                    if paint.fakeBold { d.fills.append(Paint(path: path, color: s.primary.cg, width: max(1, s.size * scale * 0.035))) }
                }
                d.bounds = d.bounds.union(path.boundingBoxOfPath)
            }
        }
        guard !d.bounds.isNull else { return nil }
        d.bounds = d.bounds.insetBy(dx: -maxPad, dy: -maxPad)
        return d
    }

    // Перенос по словам; если абзац не влез в одну строку, ширина подбирается так, чтобы строки были примерно равными.
    private func wrap(_ s: NSAttributedString, width: CGFloat) -> [Line] {
        let ts = CTTypesetterCreateWithAttributedString(s as CFAttributedString)
        func lines(_ w: CGFloat) -> [Line] {
            var out: [Line] = [], start = 0
            while start < s.length {
                var count = CTTypesetterSuggestLineBreak(ts, start, Double(w))
                if count <= 0 { count = 1 }
                let line = CTTypesetterCreateLine(ts, CFRange(location: start, length: count))
                var a: CGFloat = 0, d: CGFloat = 0, l: CGFloat = 0
                let full = CGFloat(CTLineGetTypographicBounds(line, &a, &d, &l))
                out.append(Line(line: line, width: max(0, full - CGFloat(CTLineGetTrailingWhitespaceWidth(line))), ascent: a, descent: d))
                start += count
            }
            return out
        }
        let greedy = lines(width)
        guard greedy.count > 1 else { return greedy }
        let total = greedy.reduce(0) { $0 + $1.width }
        let balanced = lines(min(width, total / CGFloat(greedy.count) * 1.1 + 4))
        return balanced.count == greedy.count ? balanced : greedy
    }

    // Субтитры, впечатанные в кадр через AVVideoComposition: так они видны и в плеере, и в окне «картинка в картинке».
    // Для HLS (у ассета нет видеодорожек) компоновка невозможна — тогда nil, и плеер рисует субтитры слоем поверх видео.
    static func composition(for asset: AVAsset, renderer: SubtitleRenderer) async -> AVVideoComposition? {
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else { return nil }
        return try? await AVMutableVideoComposition.videoComposition(with: asset, applyingCIFiltersWithHandler: { request in
            let source = request.sourceImage
            if let sub = renderer.image(at: request.compositionTime.seconds, size: request.renderSize) {
                let overlay = CIImage(cgImage: sub.image).transformed(by: CGAffineTransform(translationX: sub.rect.minX, y: sub.rect.minY))
                request.finish(with: overlay.composited(over: source).cropped(to: source.extent), context: nil)
            } else {
                request.finish(with: source, context: nil)
            }
        })
    }
}

// Запасной вывод: субтитры отдельным слоем поверх видео (если компоновку кадра сделать нельзя). В PiP их не будет.
final class SubtitleOverlayView: UIView {
    let renderer: SubtitleRenderer
    private let sprite = CALayer()
    private var last: (time: Double, rect: CGRect)?
    init(_ renderer: SubtitleRenderer) {
        self.renderer = renderer; super.init(frame: .zero)
        isUserInteractionEnabled = false; backgroundColor = .clear
        sprite.contentsGravity = .resize; layer.addSublayer(sprite)
    }
    required init?(coder: NSCoder) { fatalError() }
    func update(time: Double, videoRect: CGRect) {
        last = (time, videoRect)
        let scale = traitCollection.displayScale > 0 ? traitCollection.displayScale : 2
        let px = CGSize(width: (videoRect.width * scale).rounded(), height: (videoRect.height * scale).rounded())
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if videoRect.width > 0, let sub = renderer.image(at: time, size: px) {
            if sprite.contents as AnyObject? !== sub.image { sprite.contents = sub.image }
            sprite.frame = CGRect(x: videoRect.minX + sub.rect.minX / scale, y: videoRect.minY + (px.height - sub.rect.maxY) / scale, width: sub.rect.width / scale, height: sub.rect.height / scale)
            sprite.isHidden = false
        } else { sprite.isHidden = true; sprite.contents = nil }
        CATransaction.commit()
    }
    func refresh(videoRect: CGRect) { if let last { update(time: last.time, videoRect: videoRect) } }
}
