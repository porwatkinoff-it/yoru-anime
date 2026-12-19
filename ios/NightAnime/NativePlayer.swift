import SwiftUI
import UIKit
import AVFoundation
import MediaPlayer

struct NativePlayerView: UIViewControllerRepresentable {
    let playback: Playback
    var onFinish: ((_ done: Bool, _ next: Bool) -> Void)? = nil
    @Environment(\.dismiss) var dismiss
    func makeUIViewController(context: Context) -> PlayerController { let c = PlayerController(playback); c.onClose = { done, next in onFinish?(done, next); dismiss() }; return c }
    func updateUIViewController(_ c: PlayerController, context: Context) {}
}

// Плеер в духе стриминговых сервисов: видео на весь экран, затемнения сверху и снизу,
// крупные кнопки по центру, полоса прогресса с оставшимся временем и ряд действий.
// «Пропустить опенинг» — в этом ряду: опенинг в каждом аниме в своём месте, пропуск по нажатию.
final class PlayerController: UIViewController {
    // Серия, выбранная кнопкой «Серии»; её забирает страница аниме после закрытия плеера.
    static var picked: Int?
    static let skipStep: Int32 = 88_000          // типичная длина опенинга
    static let creditsWindow: Int32 = 90_000     // «Следующая серия» за полторы минуты до конца
    static let rates: [Float] = [0.75, 1, 1.25, 1.5, 2]

    let playback: Playback
    // Движок: системный AVPlayer, VLC — запасной, если AVPlayer не открыл поток (см. PictureInPicture.swift).
    var engine: PlaybackEngine!, usingVLC = false, subtitles: SubtitleRenderer?
    let surface = UIView(), chrome = UIView(), loading = UIActivityIndicatorView(style: .large)
    let topShade = GradientView(top: true), bottomShade = GradientView(top: false)
    let titleLabel = UILabel(), episodeLabel = UILabel(), elapsedLabel = UILabel(), remainingLabel = UILabel(), stateLabel = UILabel(), seekHint = UILabel()
    let slider = UISlider()
    var playButton: UIButton!, rewindButton: UIButton!, forwardButton: UIButton!
    var speedButton: UIButton!, subButton: UIButton!, qualityButton: UIButton!, nextButton: UIButton?, engineButton: UIButton?
    // Выбор плеера (кнопка в ряду действий): системный AVPlayer или VLC. Запоминается для следующих серий.
    static var preferVLC: Bool { get { UserDefaults.standard.bool(forKey: "player-vlc") } set { UserDefaults.standard.set(newValue, forKey: "player-vlc") } }
    var upNextButton: UIButton!
    var timer: Timer?, hideWork: DispatchWorkItem?, subtitleFile: URL?
    var resumed = false, dragging = false
    var selected = 0, sourceIndex = 0, pendingTime: Int32 = 0, onClose: ((Bool, Bool) -> Void)?, isClosing = false
    var ticks = 0
    var ended = false, countdown = 0, countdownTimer: Timer?, errorShown = false, shownPlaying: Bool?
    var remoteTargets: [(MPRemoteCommand, Any)] = [], nowPlaying: [String: Any] = [:], reportedPlaying: Bool?
    var pip: PlayerPiP?
    var compact: Bool { traitCollection.horizontalSizeClass == .compact || traitCollection.verticalSizeClass == .compact }

    init(_ p: Playback) { playback = p; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
        #if DEBUG
        if QA.has("--player-portrait") { return .portrait }
        #endif
        return traitCollection.userInterfaceIdiom == .phone ? .landscape : .all
    }
    // Ряд действий: в горизонтальном положении — значок и подпись в строку, в вертикальном — значок над короткой
    // подписью, кнопки равной ширины, чтобы все помещались на узком экране.
    var actionRow: UIStackView!, bottomStack: UIStackView!, actionButtons: [UIButton] = [], compactRow: Bool?, bottomSides: [NSLayoutConstraint] = []
    let rowSpacer = UIView()
    // Короткие подписи («1×», «Опенинг») — когда окно узкое; на раскрытом складном iPhone и iPad — полные.
    var phoneRow: Bool { traitCollection.horizontalSizeClass == .compact }
    weak var skipButton: UIButton?
    func updateWideTitles() {
        setTitle(skipButton, phoneRow ? L("Опенинг") : L("Пропустить опенинг"), L("Опенинг"))
        let r = engine?.rate ?? 1
        setTitle(speedButton, phoneRow ? rateText(r) : L("Скорость ") + rateText(r), rateText(r))
    }
    var buttonTitles: [ObjectIdentifier: (wide: String, compact: String)] = [:]
    func setTitle(_ b: UIButton?, _ wide: String, _ compact: String) {
        guard let b else { return }
        buttonTitles[ObjectIdentifier(b)] = (wide, compact)
        b.configuration?.title = compactRow == true ? compact : wide
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard actionRow != nil else { return }
        let compact = view.bounds.width < 600
        guard compact != compactRow else { return }
        compactRow = compact
        for b in actionButtons {
            guard var c = b.configuration else { continue }
            c.imagePlacement = compact ? .top : .leading; c.imagePadding = compact ? 3 : 5
            c.contentInsets = compact ? NSDirectionalEdgeInsets(top: 6, leading: 0, bottom: 6, trailing: 0) : NSDirectionalEdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6)
            c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: compact ? 9.5 : 14, weight: .semibold); return a }
            if let t = buttonTitles[ObjectIdentifier(b)] { c.title = compact ? t.compact : t.wide }
            b.configuration = c
            b.setContentCompressionResistancePriority(compact ? .defaultLow : .defaultHigh, for: .horizontal)
        }
        actionRow.distribution = compact ? .fillEqually : .fill
        bottomSides.first?.constant = compact ? 8 : 20; bottomSides.last?.constant = compact ? -8 : -20
        rowSpacer.isHidden = compact
        // Строка состояния («Загрузка субтитров…») — справа от кнопок или, на узком экране, над полосой прогресса.
        stateLabel.removeFromSuperview()
        if compact { stateLabel.textAlignment = .center; bottomStack.insertArrangedSubview(stateLabel, at: 0) }
        else { stateLabel.textAlignment = .natural; actionRow.addArrangedSubview(stateLabel) }
    }

    // MARK: Building blocks
    func pin(_ v: UIView, to p: UIView) { v.translatesAutoresizingMaskIntoConstraints = false; p.addSubview(v); NSLayoutConstraint.activate([v.leadingAnchor.constraint(equalTo: p.leadingAnchor), v.trailingAnchor.constraint(equalTo: p.trailingAnchor), v.topAnchor.constraint(equalTo: p.topAnchor), v.bottomAnchor.constraint(equalTo: p.bottomAnchor)]) }
    func iconButton(_ symbol: String, size: CGFloat, label: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .semibold))
        c.baseForegroundColor = .white
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.accessibilityLabel = label
        b.layer.shadowColor = UIColor.black.cgColor; b.layer.shadowOpacity = 0.5; b.layer.shadowRadius = 8; b.layer.shadowOffset = .zero
        return b
    }
    func actionButton(_ symbol: String, _ title: String, _ action: (() -> Void)? = nil) -> UIButton {
        var c = UIButton.Configuration.plain()
        c.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 15, weight: .semibold))
        c.imagePadding = 5; c.title = title; c.baseForegroundColor = .white
        c.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6)
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 14, weight: .semibold); return a }
        c.titleLineBreakMode = .byTruncatingTail
        let b = action.map { a in UIButton(configuration: c, primaryAction: UIAction { _ in a() }) } ?? UIButton(configuration: c)
        b.setContentCompressionResistancePriority(.required, for: .horizontal); b.titleLabel?.numberOfLines = 1
        b.configurationUpdateHandler = { b in b.alpha = b.isHighlighted ? 0.6 : 1 }
        return b
    }
    // Белая «пилюля» как у Skip Intro: заметная, но не мешает смотреть.
    func pillButton(_ title: String, _ action: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.title = title; c.baseBackgroundColor = UIColor(white: 1, alpha: 0.95); c.baseForegroundColor = UIColor(red: 0.04, green: 0.07, blue: 0.12, alpha: 1)
        c.cornerStyle = .capsule; c.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 22, bottom: 12, trailing: 22)
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = .systemFont(ofSize: 15, weight: .bold); return a }
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in action() })
        b.layer.shadowColor = UIColor.black.cgColor; b.layer.shadowOpacity = 0.45; b.layer.shadowRadius = 14; b.layer.shadowOffset = CGSize(width: 0, height: 4)
        b.isHidden = true
        return b
    }

    override func viewDidLoad() {
        super.viewDidLoad(); overrideUserInterfaceStyle = .dark; view.backgroundColor = .black; surface.backgroundColor = .black
        registerForTraitChanges([UITraitHorizontalSizeClass.self]) { (self: Self, _: UITraitCollection) in self.updateWideTitles() }
        pin(surface, to: view)
        let tap = UITapGestureRecognizer(target: self, action: #selector(togglePanel)); surface.addGestureRecognizer(tap)
        let doubleTap = UITapGestureRecognizer(target: self, action: #selector(doubleTapSeek(_:))); doubleTap.numberOfTapsRequired = 2; surface.addGestureRecognizer(doubleTap)
        tap.require(toFail: doubleTap)

        // Затемнения и всё управление живут в chrome, который плавно скрывается.
        pin(chrome, to: view); chrome.isUserInteractionEnabled = true
        for v in [topShade, bottomShade] { v.translatesAutoresizingMaskIntoConstraints = false; v.isUserInteractionEnabled = false; chrome.addSubview(v) }
        NSLayoutConstraint.activate([
            topShade.leadingAnchor.constraint(equalTo: chrome.leadingAnchor), topShade.trailingAnchor.constraint(equalTo: chrome.trailingAnchor), topShade.topAnchor.constraint(equalTo: chrome.topAnchor), topShade.heightAnchor.constraint(equalTo: chrome.heightAnchor, multiplier: 0.32),
            bottomShade.leadingAnchor.constraint(equalTo: chrome.leadingAnchor), bottomShade.trailingAnchor.constraint(equalTo: chrome.trailingAnchor), bottomShade.bottomAnchor.constraint(equalTo: chrome.bottomAnchor), bottomShade.heightAnchor.constraint(equalTo: chrome.heightAnchor, multiplier: 0.45)])
        let scrimTap = UIView(); pin(scrimTap, to: chrome); scrimTap.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(togglePanel)))
        chrome.sendSubviewToBack(scrimTap)

        let guide = view.safeAreaLayoutGuide, side: CGFloat = 20

        // Верх: закрыть, название аниме и серия.
        // Если закрытие уже идёт, а экран всё ещё висит, — убираем его принудительно, из плеера всегда можно выйти.
        let close = iconButton("chevron.left", size: 22, label: L("Закрыть")) { [weak self] in guard let self else { return }; if self.isClosing { self.forceDismiss() } else { self.closePlayer() } }
        let parts = playback.title.components(separatedBy: " · ")
        titleLabel.text = parts.count > 1 ? parts.dropLast().joined(separator: " · ") : playback.title
        episodeLabel.text = parts.count > 1 ? parts.last : nil
        titleLabel.font = .systemFont(ofSize: 17, weight: .bold); titleLabel.textColor = .white; titleLabel.textAlignment = .center; titleLabel.lineBreakMode = .byTruncatingTail
        episodeLabel.font = .systemFont(ofSize: 13, weight: .medium); episodeLabel.textColor = UIColor(white: 1, alpha: 0.72); episodeLabel.textAlignment = .center
        let titles = UIStackView(arrangedSubviews: [titleLabel, episodeLabel]); titles.axis = .vertical; titles.spacing = 2
        for v in [close, titles] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; chrome.addSubview(v) }
        NSLayoutConstraint.activate([
            close.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: side - 10), close.topAnchor.constraint(equalTo: guide.topAnchor, constant: 8),
            titles.centerXAnchor.constraint(equalTo: chrome.centerXAnchor), titles.centerYAnchor.constraint(equalTo: close.centerYAnchor),
            titles.leadingAnchor.constraint(greaterThanOrEqualTo: close.trailingAnchor, constant: 12), titles.widthAnchor.constraint(lessThanOrEqualTo: guide.widthAnchor, multiplier: 0.7)])

        // Центр: −10, пауза, +10.
        rewindButton = iconButton("gobackward.10", size: 34, label: L("Назад на 10 секунд")) { [weak self] in self?.seek(by: -10_000) }
        playButton = iconButton("pause.fill", size: 50, label: L("Пауза")) { [weak self] in self?.playPause() }
        forwardButton = iconButton("goforward.10", size: 34, label: L("Вперёд на 10 секунд")) { [weak self] in self?.seek(by: 10_000) }
        let center = UIStackView(arrangedSubviews: [rewindButton, playButton, forwardButton]); center.axis = .horizontal; center.alignment = .center; center.spacing = 56
        center.translatesAutoresizingMaskIntoConstraints = false; chrome.addSubview(center)
        NSLayoutConstraint.activate([center.centerXAnchor.constraint(equalTo: chrome.centerXAnchor), center.centerYAnchor.constraint(equalTo: chrome.centerYAnchor)])

        // Низ: прогресс со временем и ряд действий.
        slider.minimumTrackTintColor = UIColor(red: 0.93, green: 0.96, blue: 1, alpha: 1); slider.maximumTrackTintColor = UIColor(white: 1, alpha: 0.28)
        slider.setThumbImage(thumb(14), for: .normal); slider.setThumbImage(thumb(20), for: .highlighted)
        slider.addTarget(self, action: #selector(seekStart), for: .touchDown); slider.addTarget(self, action: #selector(seekMove), for: .valueChanged); slider.addTarget(self, action: #selector(seekEnd), for: [.touchUpInside, .touchUpOutside, .touchCancel])
        for l in [elapsedLabel, remainingLabel] { l.font = .monospacedDigitSystemFont(ofSize: 13, weight: .semibold); l.textColor = .white; l.setContentHuggingPriority(.required, for: .horizontal); l.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let progress = UIStackView(arrangedSubviews: [elapsedLabel, slider, remainingLabel]); progress.axis = .horizontal; progress.alignment = .center; progress.spacing = 12

        speedButton = actionButton("gauge.with.needle", L("Скорость 1×")); speedButton.showsMenuAsPrimaryAction = true
        subButton = actionButton("captions.bubble", L("Субтитры")); subButton.showsMenuAsPrimaryAction = true
        qualityButton = actionButton("sparkles.tv", label(playback.options[selected].height)); qualityButton.showsMenuAsPrimaryAction = true
        qualityButton.menu = UIMenu(title: L("Качество"), children: playback.options.enumerated().map { i, v in UIAction(title: label(v.height)) { [weak self] _ in self?.switchQuality(i) } })
        speedButton.menu = speedMenu()
        // Меню субтитров собирается в момент открытия, а не перестраивается дважды в секунду.
        subButton.menu = UIMenu(title: L("Субтитры"), children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.subMenuItems() ?? []) }])
        let skip = actionButton("forward.fill", L("Пропустить опенинг")) { [weak self] in self?.skipIntro() }
        var actions: [UIButton] = [skip, speedButton, subButton, qualityButton]
        skipButton = skip
        setTitle(skip, phoneRow ? L("Опенинг") : L("Пропустить опенинг"), L("Опенинг")); setTitle(speedButton, phoneRow ? "1×" : L("Скорость 1×"), "1×")
        setTitle(subButton, L("Субтитры"), L("Субтитры")); setTitle(qualityButton, label(playback.options[selected].height), label(playback.options[selected].height))
        let eb = actionButton("play.rectangle", L("Плеер")); eb.showsMenuAsPrimaryAction = true; eb.accessibilityLabel = L("Плеер")
        eb.menu = UIMenu(title: L("Плеер"), children: [UIDeferredMenuElement.uncached { [weak self] done in done(self?.engineMenuItems() ?? []) }])
        engineButton = eb; actions.append(eb); updateEngineButton()
        // «Серии»: любая серия того же аниме; плеер закрывается, страница аниме включает её тем же переводом.
        if playback.episodes.count > 1 {
            let b = actionButton("list.bullet", L("Серии")); b.showsMenuAsPrimaryAction = true
            b.menu = UIMenu(title: L("Серии"), children: playback.episodes.map { e in
                let a = UIAction(title: e.title, state: e.id == playback.episodeId ? .on : .off) { [weak self] _ in
                    guard let self, e.id != self.playback.episodeId else { return }
                    PlayerController.picked = e.id; self.closePlayer(next: true)
                }
                if e.done && e.id != playback.episodeId { a.subtitle = L("Просмотрено") }
                return a
            })
            setTitle(b, L("Серии"), L("Серии")); actions.append(b)
        }
        if playback.hasNext { let b = actionButton("forward.end.fill", L("Следующая")) { [weak self] in self?.closePlayer(next: true) }; b.accessibilityLabel = L("Следующая серия"); setTitle(b, phoneRow ? L("Далее") : L("Следующая"), L("Далее")); nextButton = b; actions.append(b) }
        actionButtons = actions
        stateLabel.font = .systemFont(ofSize: 12, weight: .medium); stateLabel.textColor = UIColor(white: 1, alpha: 0.65)
        stateLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let row = UIStackView(arrangedSubviews: (actions as [UIView]) + [rowSpacer, stateLabel]); row.axis = .horizontal; row.alignment = .center; row.spacing = 2
        let bottom = UIStackView(arrangedSubviews: [progress, row]); bottom.axis = .vertical; bottom.spacing = 6
        actionRow = row; bottomStack = bottom
        bottom.translatesAutoresizingMaskIntoConstraints = false; chrome.addSubview(bottom)
        bottomSides = [bottom.leadingAnchor.constraint(equalTo: guide.leadingAnchor, constant: side), bottom.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -side)]
        NSLayoutConstraint.activate(bottomSides + [bottom.bottomAnchor.constraint(equalTo: guide.bottomAnchor, constant: -6)])

        // «Следующая серия» на финальных титрах — видна и при скрытом управлении.
        upNextButton = pillButton(L("Следующая серия")) { [weak self] in self?.closePlayer(next: true) }
        upNextButton.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(upNextButton)
        NSLayoutConstraint.activate([upNextButton.trailingAnchor.constraint(equalTo: guide.trailingAnchor, constant: -side), upNextButton.bottomAnchor.constraint(equalTo: bottom.topAnchor, constant: -14)])

        seekHint.font = .systemFont(ofSize: 22, weight: .bold); seekHint.textColor = .white; seekHint.alpha = 0; seekHint.textAlignment = .center
        seekHint.layer.shadowColor = UIColor.black.cgColor; seekHint.layer.shadowOpacity = 0.6; seekHint.layer.shadowRadius = 8; seekHint.layer.shadowOffset = .zero
        loading.color = .white; loading.startAnimating()
        for v in [seekHint, loading] as [UIView] { v.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(v) }
        NSLayoutConstraint.activate([loading.centerXAnchor.constraint(equalTo: view.centerXAnchor), loading.centerYAnchor.constraint(equalTo: view.centerYAnchor), seekHint.centerYAnchor.constraint(equalTo: view.centerYAnchor), seekHint.centerXAnchor.constraint(equalTo: view.centerXAnchor)])

        UIApplication.shared.isIdleTimerDisabled = true
        startNowPlaying()
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.1
        NotificationCenter.default.addObserver(self, selector: #selector(enteredBackground), name: UIApplication.didEnterBackgroundNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(savePlace), name: UIApplication.willResignActiveNotification, object: nil)
        Task { await prepare() }
    }
    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        // На iPhone видео смотрят горизонтально — поворачиваем экран сами, как стриминговые сервисы.
        #if DEBUG
        if QA.has("--player-portrait") { return }
        #endif
        if traitCollection.userInterfaceIdiom == .phone, let scene = view.window?.windowScene { setNeedsUpdateOfSupportedInterfaceOrientations(); scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) }
    }
    func thumb(_ d: CGFloat) -> UIImage { UIGraphicsImageRenderer(size: CGSize(width: d, height: d)).image { _ in UIColor.white.setFill(); UIBezierPath(ovalIn: CGRect(x: 0, y: 0, width: d, height: d)).fill() } }
    func label(_ h: Int) -> String { h >= 2160 ? "4K UHD" : h > 0 ? "\(h)p" : L("Авто") }
    func engineMenuItems() -> [UIMenuElement] {
        [(false, L("Системный (AVPlayer)")), (true, "VLC")].map { vlc, title in
            UIAction(title: title, state: engine != nil && usingVLC == vlc ? .on : .off) { [weak self] _ in self?.switchEngine(vlc: vlc) }
        }
    }
    func switchEngine(vlc: Bool) {
        Self.preferVLC = vlc
        guard let engine, usingVLC != vlc else { return }
        pendingTime = max(pendingTime, engine.timeMs); sourceIndex = 0
        useEngine(vlc: vlc); start(); flash(vlc ? L("Плеер VLC") : L("Системный плеер"))
    }
    func updateEngineButton() { let t = engine == nil ? L("Плеер") : usingVLC ? "VLC" : "AVPlayer"; setTitle(engineButton, t, t) }
    func speedMenu() -> UIMenu { UIMenu(title: L("Скорость"), children: Self.rates.map { r in UIAction(title: rateText(r), state: abs((engine?.rate ?? 1) - r) < 0.01 ? .on : .off) { [weak self] _ in self?.setRate(r) } }) }
    func rateText(_ r: Float) -> String { (r == 1 ? "1" : Lang.decimal(String(format: "%g", r))) + "×" }
    func setRate(_ r: Float) { engine?.rate = r; updateNowPlaying(); setTitle(speedButton, phoneRow ? rateText(r) : L("Скорость ") + rateText(r), rateText(r)); speedButton.menu = speedMenu(); scheduleHide() }

    // MARK: Playback
    func prepare() async {
        if let url = playback.subtitles {
            do {
                let data: Data
                if url.isFileURL { data = try Data(contentsOf: url) } else {
                    var req = URLRequest(url: url); req.setValue("NightAnime/1.0 (iOS)", forHTTPHeaderField: "User-Agent")
                    let (d, response) = try await URLSession(configuration: .ephemeral).data(for: req)
                    guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw APIError(message: L("Субтитры недоступны")) }; data = d
                }
                guard data.count < 8_000_000, let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .windowsCP1251), text.contains("[Events]") || text.contains("-->") else { throw APIError(message: L("Не удалось прочитать субтитры")) }
                let ext = text.contains("[Events]") ? "ass" : text.hasPrefix("WEBVTT") ? "vtt" : "srt"
                let file = FileManager.default.temporaryDirectory.appendingPathComponent("night-sub-\(UUID().uuidString).\(ext)")
                try text.write(to: file, atomically: true, encoding: .utf8); subtitleFile = file
                // Для AVPlayer субтитры разбираются заранее и рисуются самим приложением; файл нужен запасному VLC.
                let script = await Task.detached(priority: .userInitiated) { SubtitleScript.parse(text) }.value
                guard let script else { throw APIError(message: L("Не удалось прочитать субтитры")) }
                subtitles = SubtitleRenderer(script)
            } catch { showError(L("Субтитры не загрузились. Повторите запуск или выберите другой перевод.")); return }
        }
        guard !isClosing else { return }
        useEngine(vlc: Self.preferVLC)
        start()
    }
    // Смена движка: вид движка ложится под управление, жесты остаются на surface.
    func useEngine(vlc: Bool) {
        if engine != nil && usingVLC == vlc { return }
        pip?.stop(); pip = nil
        engine?.stop(); engine?.view.removeFromSuperview()
        let rate = engine?.rate ?? 1
        usingVLC = vlc
        #if DEBUG
        NSLog(L("YoruPlayer: движок %@"), vlc ? "VLC" : "AVPlayer")
        #endif
        if vlc { engine = VLCEngine(subtitleFile: subtitleFile) }
        else {
            let av = AVEngine(subtitles: subtitles); engine = av
            let p = PlayerPiP(layer: av.playerLayer)
            p.started = { [weak self] in self?.cancelCountdown() }
            p.stopped = { [weak self] restored in self?.pipStopped(restored: restored) }
            pip = p
        }
        engine.rate = rate; updateEngineButton()
        engine.view.frame = surface.bounds; engine.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        surface.insertSubview(engine.view, at: 0)
    }
    func start() {
        guard !isClosing, engine != nil else { return }
        resumed = false; ended = false
        let option = playback.options[selected]
        let sources = [option.url] + option.alternatives
        // Сохранённое место движок применяет сам, как только станет известна длина серии.
        let saved = pendingTime > 0 ? pendingTime : Int32(UserDefaults.standard.integer(forKey: playback.key))
        engine.load(sources[min(sourceIndex, sources.count - 1)], startAt: max(0, saved))
        loading.startAnimating(); loading.isHidden = false
        scheduleHide()
    }
    // Источник не открылся. Сетевая ошибка — следующий адрес; формат, который AVPlayer не понимает, — тот же адрес через VLC.
    func sourceFailed() {
        let alternatives = playback.options[selected].alternatives.count
        pendingTime = max(pendingTime, resumed ? engine.timeMs : 0)
        let preferred = Self.preferVLC
        if usingVLC == preferred && !engine.failureIsNetwork { useEngine(vlc: !preferred); start() }
        else if sourceIndex < alternatives { sourceIndex += 1; useEngine(vlc: preferred); start() }
        else if usingVLC == preferred { useEngine(vlc: !preferred); start() }
        else { showError(L("Не удалось воспроизвести этот источник. Выберите другой перевод или качество.")) }
    }
    func switchQuality(_ i: Int) {
        selected = i; sourceIndex = 0; setTitle(qualityButton, label(playback.options[i].height), label(playback.options[i].height))
        guard let engine else { return } // субтитры ещё грузятся — серия стартует сразу с выбранным качеством
        pendingTime = engine.timeMs; useEngine(vlc: Self.preferVLC); start()
    }
    func seek(by delta: Int32) { seek(to: (engine?.timeMs ?? 0) + delta); flash(delta > 0 ? L("+10 с") : L("−10 с")) }
    func seek(to position: Int32) {
        let length = engine?.lengthMs ?? 0
        guard let engine, length > 0, engine.isSeekable else { stateLabel.text = L("Перемотка будет доступна после загрузки"); return }
        let target = max(0, min(length - 1000, position))
        resumed = true; pendingTime = 0; engine.seek(to: target)
        updateNowPlaying(at: target)
        HistoryState.savePosition(playback.key, Int(target)); scheduleHide()
    }
    func skipIntro() { seek(to: (engine?.timeMs ?? 0) + Self.skipStep); flash(L("Опенинг пропущен")) }
    func flash(_ text: String) {
        seekHint.text = text; seekHint.layer.removeAllAnimations(); seekHint.alpha = 1
        UIView.animate(withDuration: 0.4, delay: 0.7, options: [.beginFromCurrentState]) { self.seekHint.alpha = 0 }
    }
    func tick() {
        guard !isClosing, let engine else { return }
        ticks += 1
        engine.poll()
        let length = engine.lengthMs, now = max(0, engine.timeMs)
        if !resumed && engine.isReady { resumed = true; pendingTime = 0 }
        if engine.isPlaying && resumed && ticks % 30 == 0 && !ended { HistoryState.savePosition(playback.key, Int(now)); saveFraction(now, length) }
        let busy = engine.isLoading
        if busy != !loading.isHidden { loading.isHidden = !busy; if busy { loading.startAnimating() } else { loading.stopAnimating() } }
        // Экран не гаснет, пока серия идёт или грузится и пока идёт отсчёт до следующей; на паузе и после конца он засыпает как обычно.
        keepAwake(!errorShown && (countdown > 0 || (busy && !engine.failed) || (engine.isPlaying && !engine.isEnded)))
        if !(stateLabel.text ?? "").hasPrefix(L("Перемотка")) || ticks % 6 == 0 {
            setText(stateLabel, engine.subtitlesReady ? "" : L("Загрузка субтитров…"))
        }
        if !chrome.isHidden { refreshChrome() }
        if reportedPlaying != engine.isPlaying || ticks % 10 == 0 { updateNowPlaying() }
        // «Следующая серия»: на титрах в конце и с отсчётом после окончания.
        setFloating(upNextButton, visible: playback.hasNext && length > 0 && (ended || length - now < Self.creditsWindow))
        if engine.isEnded && !ended { finishedEpisode() }
        if engine.failed { sourceFailed() }
    }
    // Время, полоса и значок паузы обновляются, только пока управление видно: скрытая панель не перерисовывается дважды в секунду.
    func refreshChrome() {
        guard let engine else { return }
        let length = engine.lengthMs, now = max(0, engine.timeMs)
        let position = length > 0 ? min(1, Float(now) / Float(length)) : 0
        if !dragging && length > 0 && slider.value != position { slider.value = position }
        if !dragging { setText(elapsedLabel, clock(now / 1000)); setText(remainingLabel, "−" + clock(max(0, length - now) / 1000)) }
        let playing = engine.isPlaying
        if shownPlaying != playing {
            shownPlaying = playing
            playButton.configuration?.image = UIImage(systemName: playing ? "pause.fill" : "play.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 50, weight: .semibold))
            playButton.accessibilityLabel = playing ? L("Пауза") : L("Продолжить")
        }
    }
    func setText(_ l: UILabel, _ s: String) { if l.text != s { l.text = s } }
    func keepAwake(_ on: Bool) { if UIApplication.shared.isIdleTimerDisabled != on { UIApplication.shared.isIdleTimerDisabled = on } }
    // Доля просмотренного — для полосок прогресса в списке серий и на полке «Продолжить».
    func saveFraction(_ t: Int32, _ length: Int32) { guard playback.episodeId != 0, length > 0 else { return }; let k = "watch-\(playback.episodeId)"; UserDefaults.standard.set(min(1, Double(t) / Double(length)), forKey: k); UserDefaults.standard.set(HistoryState.now(), forKey: "ts-" + k) }
    func setFloating(_ b: UIButton, visible: Bool) {
        guard b.isHidden == visible else { return }
        if visible { b.alpha = 0; b.isHidden = false; UIView.animate(withDuration: 0.25) { b.alpha = 1 } }
        else { UIView.animate(withDuration: 0.25, animations: { b.alpha = 0 }) { _ in b.isHidden = true } }
    }
    // Конец серии: показать управление и, если есть следующая, через 10 секунд перейти к ней.
    func finishedEpisode() {
        ended = true; HistoryState.savePosition(playback.key, 0)
        hideWork?.cancel(); showPanel()
        // В окошке PiP приложение в фоне — следующую серию предложим, когда вернутся в плеер.
        guard playback.hasNext, pip?.active != true else { return }
        startCountdown()
    }
    func startCountdown() {
        guard countdown == 0, !isClosing else { return }
        countdown = 10; upNextButton.configuration?.title = L("Следующая серия · \(countdown)")
        countdownTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] t in
            guard let self, !self.isClosing, self.countdown > 0 else { t.invalidate(); return }
            self.countdown -= 1
            if self.countdown <= 0 { t.invalidate(); self.closePlayer(next: true) } else { self.upNextButton.configuration?.title = L("Следующая серия · \(self.countdown)") }
        }
    }
    func cancelCountdown() { guard countdown > 0 else { return }; countdown = 0; countdownTimer?.invalidate(); upNextButton.configuration?.title = L("Следующая серия") }
    func clock(_ s: Int32) -> String { s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60) }
    func subMenuItems() -> [UIMenuElement] {
        guard let engine else { return [] }
        var tracks = engine.subtitleTracks.map { t in UIAction(title: t.name, state: engine.subtitleTrack == t.id ? .on : .off) { [weak self] _ in self?.engine.subtitleTrack = t.id } }
        if tracks.isEmpty { tracks = [UIAction(title: L("Нет дорожек"), attributes: .disabled) { _ in }] }
        let delay = Lang.decimal(String(format: L("%+.1f с"), engine.subtitleDelay))
        let timing = UIMenu(title: L("Задержка · \(delay)"), options: .displayInline, children: [UIAction(title: L("Раньше на 0,5 с")) { [weak self] _ in self?.engine.subtitleDelay -= 0.5 }, UIAction(title: L("Позже на 0,5 с")) { [weak self] _ in self?.engine.subtitleDelay += 0.5 }, UIAction(title: L("Сбросить задержку")) { [weak self] _ in self?.engine.subtitleDelay = 0 }])
        return [UIMenu(options: .displayInline, children: tracks), timing]
    }
    func showError(_ message: String) { guard presentedViewController == nil, !isClosing else { return }; engine?.pause(); errorShown = true; keepAwake(false); let alert = UIAlertController(title: "Yoru", message: message, preferredStyle: .alert); alert.addAction(UIAlertAction(title: L("Закрыть"), style: .default) { [weak self] _ in self?.closePlayer() }); present(alert, animated: true) }

    // MARK: Chrome
    func showPanel() { hideWork?.cancel(); guard chrome.alpha < 1 else { return }; chrome.isHidden = false; refreshChrome(); UIView.animate(withDuration: 0.2) { self.chrome.alpha = 1 } }
    func hidePanel() { UIView.animate(withDuration: 0.3, animations: { self.chrome.alpha = 0 }) { _ in if self.chrome.alpha == 0 { self.chrome.isHidden = true } } }
    func scheduleHide() { hideWork?.cancel(); let w = DispatchWorkItem { [weak self] in guard let self, !self.isClosing, self.engine?.isPlaying == true, !self.dragging else { return }; self.hidePanel() }; hideWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 4, execute: w) }
    func playPause() {
        cancelCountdown()
        guard let engine else { return }
        if engine.isPlaying { engine.pause(); showPanel() }
        else if engine.isEnded || ended { pendingTime = 0; HistoryState.savePosition(playback.key, 0); start() }
        else { engine.play(); scheduleHide() }
    }
    func remotePlay() { if engine?.isPlaying == false { playPause() } }
    func remotePause() { if engine?.isPlaying == true { playPause() } }

    // MARK: Now Playing — пауза с наушников, из пункта управления и с экрана блокировки.
    func startNowPlaying() {
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .moviePlayback)
        try? session.setActive(true)
        // Вынули наушники или пришёл звонок — пауза, как в любом видеоплеере.
        NotificationCenter.default.addObserver(self, selector: #selector(audioRouteChanged(_:)), name: AVAudioSession.routeChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(audioInterrupted(_:)), name: AVAudioSession.interruptionNotification, object: nil)
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ f: @escaping (MPRemoteCommandEvent) -> Void) {
            cmd.isEnabled = true
            let t = cmd.addTarget { [weak self] e in guard let self, !self.isClosing else { return .commandFailed }; DispatchQueue.main.async { f(e) }; return .success }
            remoteTargets.append((cmd, t))
        }
        on(c.playCommand) { [weak self] _ in self?.remotePlay() }
        on(c.pauseCommand) { [weak self] _ in self?.remotePause() }
        on(c.togglePlayPauseCommand) { [weak self] _ in self?.playPause() }
        c.skipForwardCommand.preferredIntervals = [10]; c.skipBackwardCommand.preferredIntervals = [10]
        on(c.skipForwardCommand) { [weak self] _ in self?.seek(by: 10_000) }
        on(c.skipBackwardCommand) { [weak self] _ in self?.seek(by: -10_000) }
        on(c.changePlaybackPositionCommand) { [weak self] e in if let e = e as? MPChangePlaybackPositionCommandEvent { self?.seek(to: Int32(e.positionTime * 1000)) } }
        if playback.hasNext { on(c.nextTrackCommand) { [weak self] _ in guard let self, self.pip?.active != true else { return }; self.closePlayer(next: true) } }
        nowPlaying = [MPMediaItemPropertyTitle: episodeLabel.text ?? titleLabel.text ?? playback.title, MPMediaItemPropertyAlbumTitle: titleLabel.text ?? "", MPMediaItemPropertyArtist: "Yoru",
                      MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue]
        if episodeLabel.text != nil { nowPlaying[MPMediaItemPropertyArtist] = titleLabel.text }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlaying
        if let poster = playback.poster, !poster.isEmpty {
            Task { [weak self] in
                guard let image = await PosterCache.image(poster), let self, !self.isClosing else { return }
                self.nowPlaying[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
                self.updateNowPlaying()
            }
        }
    }
    func updateNowPlaying(at time: Int32? = nil) {
        guard !isClosing else { return }
        guard let engine else { return }
        let length = engine.lengthMs, now = max(0, time ?? engine.timeMs), playing = engine.isPlaying
        reportedPlaying = playing
        if length > 0 { nowPlaying[MPMediaItemPropertyPlaybackDuration] = Double(length) / 1000 }
        nowPlaying[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(now) / 1000
        nowPlaying[MPNowPlayingInfoPropertyPlaybackRate] = playing ? Double(engine.rate) : 0
        nowPlaying[MPNowPlayingInfoPropertyDefaultPlaybackRate] = 1.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nowPlaying
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }
    @objc func audioRouteChanged(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
        DispatchQueue.main.async { [weak self] in self?.remotePause() }
    }
    @objc func audioInterrupted(_ n: Notification) {
        guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
        DispatchQueue.main.async { [weak self] in self?.remotePause() }
    }
    func stopNowPlaying() {
        for (cmd, t) in remoteTargets { cmd.removeTarget(t) }
        remoteTargets = []
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
    @objc func seekStart() { dragging = true; cancelCountdown(); hideWork?.cancel() }
    @objc func seekMove() { let length = engine?.lengthMs ?? 0; let t = Int32(Float(length) * slider.value); elapsedLabel.text = clock(t / 1000); remainingLabel.text = "−" + clock(max(0, length - t) / 1000) }
    @objc func seekEnd() { let length = engine?.lengthMs ?? 0; dragging = false; seek(to: Int32(Float(length) * slider.value)) }
    @objc func togglePanel() { cancelCountdown(); if chrome.isHidden || chrome.alpha < 1 { showPanel(); scheduleHide() } else { hidePanel() } }
    @objc func doubleTapSeek(_ g: UITapGestureRecognizer) { cancelCountdown(); seek(by: g.location(in: view).x < view.bounds.midX ? -10_000 : 10_000) }
    // Ушли из приложения: место сохраняется. Если идущая серия ушла в окошко PiP — она продолжается,
    // иначе (PiP выключен в настройках, экран заблокировали) встаёт на паузу и после возвращения идёт с того же кадра.
    @objc func enteredBackground() {
        guard !isClosing else { return }
        savePlace()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, !self.isClosing, self.pip?.active != true, UIApplication.shared.applicationState == .background else { return }
            if self.engine?.isPlaying == true { self.engine.pause(); self.showPanel() }
        }
    }
    // Окошко PiP закрыли крестиком — пауза, как в YouTube; вернулись в приложение — досмотренная серия предлагает следующую.
    func pipStopped(restored: Bool) {
        guard !isClosing else { return }
        if !restored { remotePause(); savePlace() }
        else if ended && playback.hasNext { showPanel(); startCountdown() }
    }
    // Место сохраняется уже при потере фокуса: из переключателя приложений плеер могут закрыть, не уводя его в фон.
    @objc func savePlace() {
        guard let engine else { return }
        let t = engine.timeMs
        if !isClosing && resumed && !ended && t > 0 { HistoryState.savePosition(playback.key, Int(t)); saveFraction(t, engine.lengthMs) }
    }
    func closePlayer(next: Bool = false) {
        guard !isClosing else { return }
        let t = engine?.timeMs ?? 0, l = engine?.lengthMs ?? 0
        // Засчитываем, если досмотрено 90% или (после середины) осталось ≤ 3 минут — эндинг и превью.
        let done = next || ended || (l > 0 && t > 0 && (Double(t) >= Double(l) * 0.9 || (Double(t) >= Double(l) * 0.5 && l - t <= 180_000)))
        if resumed && !ended && t > 0 { HistoryState.savePosition(playback.key, Int(t)); saveFraction(t, l) }
        isClosing = true; timer?.invalidate(); countdownTimer?.invalidate(); hideWork?.cancel(); pip?.stop(); engine?.stop()
        stopNowPlaying()
        UIApplication.shared.isIdleTimerDisabled = false; if let file = subtitleFile { try? FileManager.default.removeItem(at: file) }
        if traitCollection.userInterfaceIdiom == .phone, let scene = view.window?.windowScene { scene.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) }
        onClose?(done, next)
        // Страховка: если экран плеера почему-то остался, через пару секунд закрываем его сами.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in self?.forceDismiss() }
    }
    func forceDismiss() {
        guard view.window != nil, let host = presentingViewController, host.presentedViewController?.isBeingDismissed != true else { return }
        host.dismiss(animated: true)
    }
    override func viewDidDisappear(_ animated: Bool) { super.viewDidDisappear(animated); if !isClosing { closePlayer() } }
    deinit { timer?.invalidate(); countdownTimer?.invalidate() }
}

// Мягкое затемнение для читаемости кнопок поверх светлого видео.
final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    init(top: Bool) {
        super.init(frame: .zero)
        let g = layer as! CAGradientLayer
        g.colors = [UIColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 0.85).cgColor, UIColor(red: 0.02, green: 0.04, blue: 0.08, alpha: 0).cgColor]
        g.startPoint = CGPoint(x: 0.5, y: top ? 0 : 1); g.endPoint = CGPoint(x: 0.5, y: top ? 1 : 0)
    }
    required init?(coder: NSCoder) { fatalError() }
}
