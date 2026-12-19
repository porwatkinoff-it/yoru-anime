import AVFoundation
import AVKit
import MobileVLCKit
import UIKit

// Движки плеера. Основной — системный AVPlayer: звук и картинка стартуют синхронно, работает обычная
// «картинка в картинке» через AVPlayerLayer. ASS-субтитры рисует SubtitleRenderer (Subtitles.swift).
// Запасной — VLC: если AVPlayer не открыл поток (неподдерживаемый контейнер или кодек), серия идёт через него,
// с субтитрами самого VLC, но без PiP.
protocol PlaybackEngine: AnyObject {
    var view: UIView { get }
    var timeMs: Int32 { get }
    var lengthMs: Int32 { get }
    var isPlaying: Bool { get }
    var isLoading: Bool { get }       // идёт загрузка или кадр ещё не показан — крутится индикатор
    var isReady: Bool { get }         // длина известна, сохранённая позиция применена
    var isEnded: Bool { get }
    var failed: Bool { get }
    var failureIsNetwork: Bool { get }
    var isSeekable: Bool { get }
    var subtitlesReady: Bool { get }
    var rate: Float { get set }
    var subtitleTracks: [(id: Int32, name: String)] { get }
    var subtitleTrack: Int32 { get set }
    var subtitleDelay: Double { get set } // секунды, плюс — позже
    func load(_ url: URL, startAt: Int32)
    func play()
    func pause()
    func stop()
    func seek(to ms: Int32)
    func poll()
}

private func ms(_ t: CMTime) -> Int32 { t.isNumeric ? Int32(clamping: Int64((t.seconds * 1000).rounded())) : 0 }
private func cm(_ ms: Int32) -> CMTime { CMTime(value: CMTimeValue(ms), timescale: 1000) }

// MARK: - AVPlayer

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    var overlay: SubtitleOverlayView? {
        didSet { oldValue?.removeFromSuperview(); if let overlay { overlay.frame = bounds; addSubview(overlay) } }
    }
    override func layoutSubviews() { super.layoutSubviews(); overlay?.frame = bounds; overlay?.refresh(videoRect: playerLayer.videoRect) }
}

final class AVEngine: PlaybackEngine {
    let player = AVPlayer()
    private let host = PlayerLayerView()
    var view: UIView { host }
    var playerLayer: AVPlayerLayer { host.playerLayer }
    private let subtitles: SubtitleRenderer?
    private var item: AVPlayerItem?
    private var statusObservation: NSKeyValueObservation?
    private var endObserver: NSObjectProtocol?, timeObserver: Any?
    private var loadTask: Task<Void, Never>?
    private var startAt: Int32 = 0, seekTarget: Int32?, wantsPlay = true, desiredRate: Float = 1
    private(set) var isReady = false, isEnded = false, subtitlesReady = false

    init(subtitles: SubtitleRenderer?) {
        self.subtitles = subtitles
        host.backgroundColor = .black; host.isUserInteractionEnabled = false
        playerLayer.videoGravity = .resizeAspect; playerLayer.player = player
    }

    var timeMs: Int32 { seekTarget ?? (isReady ? max(0, ms(player.currentTime())) : startAt) }
    var lengthMs: Int32 { isReady ? duration : 0 }
    private var duration: Int32 { item.map { ms($0.duration) } ?? 0 }
    var isPlaying: Bool { isReady ? player.rate != 0 : wantsPlay && !failed }
    var isLoading: Bool { !failed && (!isReady || seekTarget != nil || !playerLayer.isReadyForDisplay || player.timeControlStatus == .waitingToPlayAtSpecifiedRate) }
    var failed: Bool { item?.status == .failed || player.status == .failed }
    // Сеть (сервер недоступен, 404) — пробуем другой адрес; иначе формат не по силам AVPlayer — пробуем VLC.
    var failureIsNetwork: Bool {
        var e: NSError? = (item?.error ?? player.error) as NSError?
        while let n = e { if n.domain == NSURLErrorDomain { return true }; e = n.userInfo[NSUnderlyingErrorKey] as? NSError }
        return false
    }
    var isSeekable: Bool { isReady && !(item?.seekableTimeRanges.isEmpty ?? true) }
    var rate: Float {
        get { desiredRate }
        set { desiredRate = newValue; player.defaultRate = newValue; if player.rate != 0 { player.rate = newValue } }
    }

    func load(_ url: URL, startAt: Int32) {
        stop()
        self.startAt = startAt; wantsPlay = true
        let asset = AVURLAsset(url: url, options: [AVURLAssetHTTPUserAgentKey: "NightAnime/1.0"])
        let subs = subtitles
        loadTask = Task { @MainActor [weak self] in
            let composition = subs == nil ? nil : await SubtitleRenderer.composition(for: asset, renderer: subs!)
            guard let self, !Task.isCancelled else { return }
            let item = AVPlayerItem(asset: asset)
            item.videoComposition = composition
            item.audioTimePitchAlgorithm = .spectral
            self.item = item
            if let subs, composition == nil { self.attachOverlay(subs) }
            self.subtitlesReady = true
            self.statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in DispatchQueue.main.async { self?.statusChanged(item) } }
            self.endObserver = NotificationCenter.default.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in self?.isEnded = true }
            self.player.defaultRate = self.desiredRate
            self.player.replaceCurrentItem(with: item)
        }
    }
    // Сохранённое место применяется до старта: серия сразу начинается с нужного кадра.
    private func statusChanged(_ item: AVPlayerItem) {
        guard item === self.item, item.status == .readyToPlay, !isReady else { return }
        let begin = { [weak self] in
            guard let self, item === self.item else { return }
            self.seekTarget = nil; self.isReady = true
            if self.wantsPlay { self.player.play() }
        }
        let length = duration
        if startAt > 0, length > 0, startAt < length - 60_000 {
            seekTarget = startAt
            player.seek(to: cm(startAt), toleranceBefore: .zero, toleranceAfter: .zero) { _ in DispatchQueue.main.async(execute: begin) }
        } else { begin() }
    }
    func play() { wantsPlay = true; if isReady { player.play() } }
    func pause() { wantsPlay = false; player.pause() }
    func seek(to target: Int32) {
        guard isReady else { startAt = target; return }
        isEnded = false; seekTarget = target
        player.seek(to: cm(target), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            DispatchQueue.main.async { guard let self, self.seekTarget == target else { return }; self.seekTarget = nil; self.updateOverlay(self.player.currentTime()) }
        }
    }
    func stop() {
        loadTask?.cancel(); loadTask = nil
        statusObservation = nil
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }; endObserver = nil
        if let timeObserver { player.removeTimeObserver(timeObserver) }; timeObserver = nil
        player.pause(); player.replaceCurrentItem(with: nil); item = nil
        host.overlay = nil
        isReady = false; isEnded = false; seekTarget = nil; subtitlesReady = false
    }
    func poll() {}

    // MARK: Субтитры
    var subtitleTracks: [(id: Int32, name: String)] { subtitles == nil ? [] : [(Int32(-1), L("Выключить")), (Int32(0), L("Субтитры"))] }
    var subtitleTrack: Int32 {
        get { subtitles?.enabled == true ? 0 : -1 }
        set { subtitles?.enabled = newValue >= 0; redrawSubtitles() }
    }
    var subtitleDelay: Double {
        get { subtitles?.delay ?? 0 }
        set { subtitles?.delay = newValue; redrawSubtitles() }
    }
    // На паузе кадр с впечатанными субтитрами сам не перерисуется — просим AVPlayer показать его заново.
    private func redrawSubtitles() {
        updateOverlay(player.currentTime())
        if isReady, seekTarget == nil, player.rate == 0, item?.videoComposition != nil { player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero) }
    }
    private func attachOverlay(_ subs: SubtitleRenderer) {
        host.overlay = SubtitleOverlayView(subs)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in self?.updateOverlay(t) }
    }
    private func updateOverlay(_ t: CMTime) { if t.isNumeric { host.overlay?.update(time: t.seconds, videoRect: playerLayer.videoRect) } }
}

// «Картинка в картинке», как в YouTube: свернули приложение — серия продолжается в маленьком окне.
// Субтитры впечатаны в кадр, поэтому видны и там.
final class PlayerPiP: NSObject, AVPictureInPictureControllerDelegate {
    private(set) var controller: AVPictureInPictureController?
    private(set) var active = false
    private var restored = false
    var started: () -> Void = {}
    var stopped: (_ restored: Bool) -> Void = { _ in }

    init(layer: AVPlayerLayer) {
        super.init()
        guard AVPictureInPictureController.isPictureInPictureSupported(), let c = AVPictureInPictureController(playerLayer: layer) else { return }
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.delegate = self
        controller = c
    }
    func stop() { if active { controller?.stopPictureInPicture() } }

    func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) { active = true; restored = false; started() }
    func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) { active = false }
    func pictureInPictureController(_ c: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) { restored = true; completionHandler(true) }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) { active = false; stopped(restored || UIApplication.shared.applicationState == .active) }
}

// MARK: - VLC (запасной)

final class VLCEngine: PlaybackEngine {
    let vlc = VLCMediaPlayer(options: ["--no-video-title-show", "--network-caching=1800", "--freetype-font=Arial", "--subsdec-encoding=UTF-8"])
    let view = UIView()
    private let subtitleFile: URL?
    private var subAttached = false, applied = false, startAt: Int32 = 0
    private var waiting = true, baseline: Int32 = -1, waitStarted = Date()

    init(subtitleFile: URL?) {
        self.subtitleFile = subtitleFile
        view.backgroundColor = .black; view.isUserInteractionEnabled = false
        vlc.drawable = view
    }

    var timeMs: Int32 { vlc.time.intValue }
    var lengthMs: Int32 { vlc.media?.length.intValue ?? 0 }
    var isPlaying: Bool { vlc.isPlaying }
    var isLoading: Bool { waiting }
    var isReady: Bool { applied }
    var isEnded: Bool { vlc.state == .ended }
    var failed: Bool { vlc.state == .error }
    var failureIsNetwork: Bool { false }
    var isSeekable: Bool { vlc.isSeekable }
    var subtitlesReady: Bool { subtitleFile == nil || subAttached }
    var rate: Float { get { vlc.rate } set { vlc.rate = newValue } }

    func load(_ url: URL, startAt: Int32) {
        vlc.stop(); subAttached = false; applied = false; self.startAt = startAt
        let media = VLCMedia(url: url)
        media.addOption(":http-user-agent=NightAnime/1.0")
        media.addOption(":network-caching=1800")
        // Продолжение с сохранённого места — сразу при открытии, а не перемоткой после старта: после перемотки VLC
        // показывает картинку раньше, чем догоняет звук.
        if startAt > 0 { media.addOption(":start-time=\(Double(startAt) / 1000)") }
        #if DEBUG
        // В симуляторе VideoToolbox по умолчанию не работает (нужен аппаратный декодер); так он отдаёт CVPX-кадры, как на iPhone.
        if QA.has("--vt-soft") { media.addOption(":no-videotoolbox-hw-decoder-only") }
        #endif
        vlc.media = media; waitForFrame(mute: false); vlc.play()
    }
    // Звук не выключаем ни при старте, ни при перемотке: VLCKit возвращает громкость с задержкой, и звук
    // отставал от картинки на секунду. Синхронизацию звука и видео VLC держит сам.
    private func waitForFrame(mute: Bool = true) {
        let wasMuted = waiting && (vlc.audio?.volume ?? 100) == 0
        waiting = true; baseline = vlc.time.intValue; waitStarted = Date()
        if mute || wasMuted { vlc.audio?.volume = 0 }
    }
    func play() { vlc.play() }
    func pause() { vlc.pause() }
    func stop() { vlc.stop() }
    func seek(to target: Int32) { waitForFrame(mute: false); vlc.time = VLCTime(int: target) }
    func poll() {
        let length = lengthMs
        if vlc.isPlaying {
            if !applied && length > 0 {
                applied = true
                // Место сохранили у самого конца серии — начинаем сначала (start-time уже применён при открытии).
                if startAt > 0 && startAt >= length - 60_000 { seek(to: 0) }
            }
            if let file = subtitleFile, !subAttached { subAttached = vlc.addPlaybackSlave(file, type: .subtitle, enforce: true) == 0 }
        }
        if waiting && ((vlc.isPlaying && vlc.hasVideoOut && vlc.time.intValue != baseline) || Date().timeIntervalSince(waitStarted) > 12) {
            waiting = false; vlc.audio?.volume = 100
        }
    }

    var subtitleTracks: [(id: Int32, name: String)] {
        let ids = vlc.videoSubTitlesIndexes as? [NSNumber] ?? [], names = vlc.videoSubTitlesNames as? [String] ?? []
        return ids.enumerated().map { i, id in (id.int32Value, id.intValue < 0 ? L("Выключить") : (i < names.count ? names[i] : L("Субтитры"))) }
    }
    var subtitleTrack: Int32 { get { vlc.currentVideoSubTitleIndex } set { vlc.currentVideoSubTitleIndex = newValue } }
    var subtitleDelay: Double { get { Double(vlc.currentVideoSubTitleDelay) / 1e6 } set { vlc.currentVideoSubTitleDelay = Int((newValue * 1e6).rounded()) } }
}
