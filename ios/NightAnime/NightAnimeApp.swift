import SwiftUI
import UIKit
import CryptoKit
import ImageIO
import CoreImage.CIFilterBuiltins

@main struct NightAnimeApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    @StateObject private var store = AnimeStore()
    @StateObject private var downloads = DownloadCenter.shared
    init() {
        let tab = UITabBarAppearance(); tab.configureWithOpaqueBackground(); tab.backgroundColor = UIColor(Night.pair(Night.rgb(0x030406, 0.97), Night.rgb(0xfafbfe, 0.97)))
        UITabBar.appearance().standardAppearance = tab; UITabBar.appearance().scrollEdgeAppearance = tab
    }
    var body: some Scene { WindowGroup {
        if let qa = qaPlayback { NativePlayerView(playback: qa).ignoresSafeArea() }
        else if ProcessInfo.processInfo.arguments.contains("--subtitle-test"), let video = Bundle.main.url(forResource: "probe", withExtension: "mp4"), let subs = Bundle.main.url(forResource: "subtitles", withExtension: "ass") {
            NativePlayerView(playback: Playback(options: [VideoOption(id: "test", url: video, height: 720)], subtitles: subs, title: L("Проверка ASS-субтитров"), key: "subtitle-test")).ignoresSafeArea()
        } else { RootView().environmentObject(store).environmentObject(downloads).tint(Night.accent) }
    } }
    // Отладочный запуск плеера с локальным файлом: --player-file=/path.mp4 [--player-subs=/path.ass].
    var qaPlayback: Playback? {
        #if DEBUG
        guard let file = QA.value("--player-file") else { return nil }
        var p = Playback(options: [VideoOption(id: "qa", url: URL(fileURLWithPath: file), height: 1080)], subtitles: QA.value("--player-subs").map { URL(fileURLWithPath: $0) }, title: L("Проверка плеера · ONA 1 серия"), key: "qa-player", hasNext: true)
        if QA.has("--player-episodes") { p.episodes = (1...12).map { EpisodeChoice(id: $0, title: L("\($0) серия"), done: $0 < 4) } }
        return p
        #else
        return nil
        #endif
    }
}

#if DEBUG
// Параметры запуска для проверки экранов в симуляторе; в Release их нет.
enum QA {
    static func has(_ name: String) -> Bool { ProcessInfo.processInfo.arguments.contains(name) }
    static func value(_ name: String) -> String? { ProcessInfo.processInfo.arguments.first { $0.hasPrefix(name + "=") }.map { String($0.dropFirst(name.count + 1)) } }
}
#endif

// Палитра и элементы оформления Night TV — те же цвета, что в Android-версии.
enum Night {
    static func rgb(_ hex: UInt32, _ alpha: Double = 1) -> Color { Color(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255).opacity(alpha) }
    // Тема берётся из настроек телефона: первый цвет — «Ночь», второй — «День».
    static func pair(_ dark: Color, _ light: Color) -> Color { let d = UIColor(dark), l = UIColor(light); return Color(uiColor: UIColor { $0.userInterfaceStyle == .light ? l : d }) }
    static let bg = pair(rgb(0x040508), rgb(0xf5f7fb))
    static let panel = pair(rgb(0x1a1f29, 0.63), rgb(0xffffff, 0.9))
    static let card = pair(rgb(0x121722, 0.31), rgb(0xffffff, 0.7))
    static let accent = pair(rgb(0xedf4ff), rgb(0x18233a))
    static let muted = pair(rgb(0xa9a9bd), rgb(0x5a6175))
    static let meta = pair(rgb(0xaaaabd), rgb(0x5a6175))
    static let stroke = pair(Color.white.opacity(0.13), rgb(0x18233a, 0.13))
    // Роли из replica/design/tokens.json.
    static let text = pair(rgb(0xf2f5fb), rgb(0x121722))
    static let surface = pair(rgb(0x11151d), rgb(0xe3e8f1))
    static let raised = pair(rgb(0x1a1f29, 0.85), rgb(0xffffff, 0.95))
    static let onAccent = pair(rgb(0x0f1a2a), rgb(0xf5f8ff))
    static let placeholder = pair(rgb(0x9c9eaf), rgb(0x6a7186))
    static let track = pair(Color.white.opacity(0.22), rgb(0x8a93a8, 0.45))
    static let fresh = pair(rgb(0xffcc80), rgb(0x9a5200))
    static let scoreHigh = pair(rgb(0x6fdc8c), rgb(0x1b7a3a))
    static let scoreMid = pair(rgb(0xc9d1e0), rgb(0x4d566b))
    static let scoreLow = pair(rgb(0xff8a80), rgb(0xb93429))
    static let progress = pair(rgb(0x7fb2ff), rgb(0x2b68cf))
    static let danger = pair(rgb(0xff8a80), rgb(0xb93429))
    // Подложка надписей поверх постера и кадра: тёмная в обеих темах.
    static let ink = rgb(0x040508)
}
struct NightBackground: View {
    var body: some View {
        // Почти чёрный фон с едва заметным синим оттенком сверху.
        LinearGradient(colors: [Night.pair(Night.rgb(0x080a10), Night.rgb(0xfafbfe)), Night.bg, Night.pair(Night.rgb(0x020203), Night.rgb(0xeef1f7))], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
    }
}
struct NightButtonStyle: ButtonStyle {
    var selected = false
    var wide = false
    func makeBody(configuration: Configuration) -> some View {
        let lit = selected || configuration.isPressed
        configuration.label.font(.system(size: 15, weight: .medium)).lineLimit(wide ? 2 : 1).multilineTextAlignment(.center)
            .padding(.horizontal, 16).padding(.vertical, wide ? 8 : 0).frame(minHeight: wide ? 56 : 46).frame(maxWidth: wide ? .infinity : nil)
            .foregroundStyle(lit ? Night.onAccent : Night.text)
            .background(lit ? Night.accent : Night.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Night.stroke, lineWidth: 1))
            .scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.13), value: configuration.isPressed)
    }
}
// Постеры уменьшаются до размера карточки и держатся в памяти, чтобы каталог открывался мгновенно. Скачанные файлы
// лежат и на диске: при следующем запуске их не нужно качать заново. Свежим файл считается 30 дней, без сети
// годится и старый. Папка — не больше 40 МБ: раз за запуск удаляем самые старые файлы.
enum PosterCache {
    static let images: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.totalCostLimit = 24 * 1024 * 1024; return c }()
    static let folder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("posters", isDirectory: true)
    // Своя сессия без URLCache: файл и так сохраняется в папку постеров, вторая копия в кэше системы не нужна.
    static let session: URLSession = { let c = URLSessionConfiguration.default; c.urlCache = nil; c.requestCachePolicy = .reloadIgnoringLocalCacheData; return URLSession(configuration: c) }()
    static func cost(_ image: UIImage) -> Int { Int(image.size.width * image.size.height * image.scale * image.scale * 4) }
    static func image(_ url: String) async -> UIImage? {
        if let image = images.object(forKey: url as NSString) { return image }
        return await PosterLoads.shared.image(url)
    }
    static func load(_ url: String) async -> UIImage? {
        guard let u = URL(string: url) else { return nil }
        if u.isFileURL { return (try? Data(contentsOf: u)).flatMap(thumbnail) }
        let file = folder.appendingPathComponent(Insecure.SHA1.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined())
        let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let modified, -modified.timeIntervalSinceNow < 30 * 86400, let image = decode(file) { return image }
        var request = URLRequest(url: u)
        // Обложки MangaLib и Com-X без Referer своего сайта отдают 403.
        if let host = u.host { if host.hasSuffix("cdnlibs.org") || host.hasSuffix("imglib.info") { request.setValue("https://mangalib.me/", forHTTPHeaderField: "Referer") } else if host.contains("com-x") { request.setValue("https://com-x.life/", forHTTPHeaderField: "Referer") } }
        guard let (data, _) = try? await session.data(for: request), let image = thumbnail(data) else { return modified == nil ? nil : decode(file) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        return image
    }
    // Битый файл удаляется, чтобы постер скачался заново.
    static func decode(_ file: URL) -> UIImage? {
        if let image = (try? Data(contentsOf: file)).flatMap(thumbnail) { return image }
        try? FileManager.default.removeItem(at: file); return nil
    }
    // ImageIO сразу декодирует картинку высотой не больше 430 пикселей, не разворачивая в памяти весь постер.
    static func thumbnail(_ data: Data) -> UIImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var w = p[kCGImagePropertyPixelWidth] as? Double, var h = p[kCGImagePropertyPixelHeight] as? Double, w > 0, h > 0 else { return nil }
        if (p[kCGImagePropertyOrientation] as? UInt32 ?? 1) >= 5 { swap(&w, &h) }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
                       kCGImageSourceThumbnailMaxPixelSize: (max(w, h) * min(1, 430 / h)).rounded(.up)] as CFDictionary
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        let image = UIImage(cgImage: cg)
        return image.preparingForDisplay() ?? image
    }
    static func trim() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) else { return }
        var total = 0
        for (file, date, size) in files.map({ f in let v = try? f.resourceValues(forKeys: keys); return (f, v?.contentModificationDate ?? .distantPast, v?.fileSize ?? 0) }).sorted(by: { $0.1 > $1.1 }) {
            total += size
            if -date.timeIntervalSinceNow > 90 * 86400 || total > 40 << 20 { try? FileManager.default.removeItem(at: file) }
        }
    }

    // Размытый фон баннера и шапки аниме: постер заполняет рамку и размывается один раз в четверть размера точек —
    // после размытия мелких деталей всё равно нет. Края прозрачные, как у .blur; fade — маска баннера, прозрачная
    // сверху и снизу, всё лишнее обрезано рамкой. Без fade сияние выходит за рамку на 3σ, как у .blur без обрезки.
    static let blurContext = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    static func backdrop(_ url: String, key: String, size: CGSize, radius: CGFloat, fade: Bool) async -> UIImage? {
        if let image = images.object(forKey: key as NSString) { return image }
        guard let poster = await image(url), let cg = poster.cgImage else { return nil }
        let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let bleed = fade ? 0 : 3 * radius, k = 0.25
            let canvas = CGRect(x: 0, y: 0, width: ((size.width + 2 * bleed) * k).rounded(.up), height: ((size.height + 2 * bleed) * k).rounded(.up))
            let sx = canvas.width / (size.width + 2 * bleed), sy = canvas.height / (size.height + 2 * bleed)
            let frame = CGRect(x: bleed * sx, y: bleed * sy, width: size.width * sx, height: size.height * sy)
            var img = CIImage(cgImage: cg)
            let scale = max(frame.width / img.extent.width, frame.height / img.extent.height)
            img = img.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
            img = img.transformed(by: CGAffineTransform(translationX: frame.midX - img.extent.midX, y: frame.midY - img.extent.midY)).cropped(to: frame)
            img = img.applyingGaussianBlur(sigma: radius * (sx + sy) / 2).cropped(to: canvas)
            if fade {
                let top = CIFilter.linearGradient(), bottom = CIFilter.linearGradient()
                top.point0 = CGPoint(x: 0, y: frame.maxY); top.point1 = CGPoint(x: 0, y: frame.maxY - frame.height / 3); top.color0 = .clear; top.color1 = .white
                bottom.point0 = CGPoint(x: 0, y: frame.minY); bottom.point1 = CGPoint(x: 0, y: frame.minY + frame.height / 3); bottom.color0 = .clear; bottom.color1 = .white
                if let a = top.outputImage, let b = bottom.outputImage {
                    img = img.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: a.applyingFilter("CIMinimumCompositing", parameters: [kCIInputBackgroundImageKey: b])])
                }
            }
            return blurContext.createCGImage(img, from: canvas, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)).map { UIImage(cgImage: $0) }
        }.value
        if let image { images.setObject(image, forKey: key as NSString, cost: cost(image)) }
        return image
    }
}
// Одновременные запросы одного постера — карточка и фон баннера — ждут одну загрузку.
actor PosterLoads {
    static let shared = PosterLoads()
    private var running: [String: Task<UIImage?, Never>] = [:]
    private var trimmed = false
    func image(_ url: String) async -> UIImage? {
        if let task = running[url] { return await task.value }
        if !trimmed { trimmed = true; Task.detached(priority: .background) { PosterCache.trim() } }
        let task = Task.detached(priority: .userInitiated) { await PosterCache.load(url) }
        running[url] = task
        let image = await task.value
        running[url] = nil
        if let image { PosterCache.images.setObject(image, forKey: url as NSString, cost: PosterCache.cost(image)) }
        return image
    }
}
struct CachedPoster: View {
    let url: String
    var fill = false
    // Картинка хранится вместе со своим адресом: если вид останется тем же, а аниме сменится, старый постер не задержится.
    @State private var loaded: (url: String, image: UIImage)?
    init(url: String, fill: Bool = false) { self.url = url; self.fill = fill; _loaded = State(initialValue: PosterCache.images.object(forKey: url as NSString).map { (url, $0) }) }
    var body: some View {
        let image = loaded?.url == url ? loaded?.image : PosterCache.images.object(forKey: url as NSString)
        Group { if let image { if fill { Color.clear.overlay(Image(uiImage: image).resizable().scaledToFill()).clipped() } else { Image(uiImage: image).resizable().scaledToFit() } } else { Color.clear } }
        .task(id: url) { if loaded?.url != url, let image = await PosterCache.image(url) { loaded = (url, image) } }
    }
}
// Живой .blur видеокарта пересчитывала бы в каждом кадре прокрутки, а готовая маленькая картинка просто растягивается.
struct BlurredBackdrop: View {
    let url: String
    let radius: CGFloat
    var fade = false
    // Пока фон пересчитывается под новый размер (поворот iPad), растягивается прежний фон того же аниме.
    @State private var loaded: (url: String, key: String, image: UIImage)?
    var body: some View {
        GeometryReader { geo in
            let size = geo.size, key = "blur|\(url)|\(Int(size.width))x\(Int(size.height))|\(radius)|\(fade)"
            let image = loaded?.key == key ? loaded?.image : PosterCache.images.object(forKey: key as NSString) ?? (loaded?.url == url ? loaded?.image : nil)
            Group { if let image { Image(uiImage: image).resizable() } else { Color.clear } }
                .padding(fade ? 0 : -3 * radius)
                .task(id: key) { if loaded?.key != key, size.width >= 1, size.height >= 1, let image = await PosterCache.backdrop(url, key: key, size: size, radius: radius, fade: fade) { loaded = (url, key, image) } }
        }.allowsHitTesting(false)
    }
}

struct LoginView: View {
    @EnvironmentObject var store: AnimeStore
    @Environment(\.dismiss) var dismiss
    @State var email = ""; @State var password = ""; @State var busy = false; @State var error = ""
    func field<F: View>(_ f: F) -> some View { f.font(.system(size: 17)).foregroundStyle(Night.text).padding(.horizontal, 16).frame(height: 52).background(Night.panel, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Night.stroke)) }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack { Text(store.token.isEmpty ? L("Вход в Anime 365") : L("Аккаунт Anime 365")).font(.system(size: 22, weight: .bold)).foregroundStyle(Night.text); Spacer(); Button(L("Закрыть")) { dismiss() }.buttonStyle(NightButtonStyle()) }
            if !store.token.isEmpty {
                ScrollView { AccountPanel(); UpdatePanel().padding(.top, 12) }
                Button(L("Выйти")) { store.logout(); dismiss() }.buttonStyle(NightButtonStyle())
            } else {
                field(TextField("", text: $email, prompt: Text("E-mail").foregroundStyle(Night.placeholder)).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled())
                field(SecureField("", text: $password, prompt: Text(L("Пароль")).foregroundStyle(Night.placeholder)))
                Text(error.isEmpty ? L("Пароль отправляется только Anime 365. Токен хранится в Связке ключей iPhone, пароль не сохраняется.") : error).font(.system(size: 13)).foregroundStyle(error.isEmpty ? Night.meta : .orange)
                Button(busy ? L("Вход…") : L("Войти")) { Task { busy = true; error = ""; do { try await store.login(email.trimmingCharacters(in: .whitespaces), password, "universal"); password = ""; dismiss() } catch { self.error = error.localizedDescription }; busy = false } }
                    .buttonStyle(NightButtonStyle(selected: true)).disabled(busy || email.isEmpty || password.isEmpty)
            }
            Spacer()
            Text(Updater.label).font(.system(size: 12)).foregroundStyle(Night.meta).frame(maxWidth: .infinity)
        }.padding(20).background(NightBackground()).presentationDetents([.medium, .large])
    }
}
