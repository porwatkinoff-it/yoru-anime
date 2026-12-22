import SwiftUI
import UIKit

// MARK: Навигация

struct Shelf: Hashable { let title: String; let params: [String: String] }
enum Route: Hashable { case title(AnimeItem, resume: Bool = false), shelf(Shelf), schedule, search, manga(MangaItem) }

// Подборки главной: как у Netflix и Кинопоиска — ряды по теме, внутри по рейтингу.
enum Shelves {
    static var year: Int { Calendar.current.component(.year, from: Date()) }
    static let airing = Shelf(title: L("Сейчас выходят"), params: ["isAiring": "1", "fields": AnimeStore.cardFields + ",descriptions"])
    static var home: [Shelf] {
        [Shelf(title: L("Лучшее \(year) года"), params: ["year": "\(year)"]), Shelf(title: L("Фильмы"), params: ["type": "movie"]),
         genre(1, L("Экшен")), genre(22, L("Романтика")), Shelf(title: L("Лучшее \(year - 1) года"), params: ["year": "\(year - 1)"]),
         genre(4, L("Комедия")), genre(62, L("Исекай")), genre(36, L("Повседневность")), genre(10, L("Фэнтези")), genre(7, L("Детективы"))]
    }
    static func genre(_ id: Int, _ title: String) -> Shelf { Shelf(title: title, params: ["genres": "\(id)"]) }
    static let genres: [Genre] = [(1, L("Экшен")), (2, L("Приключения")), (4, L("Комедия")), (8, L("Драма")), (10, L("Фэнтези")), (22, L("Романтика")), (24, L("Фантастика")), (36, L("Повседневность")), (62, L("Исекай")), (7, L("Детектив")),
                                  (37, L("Сверхъестественное")), (23, L("Школа")), (30, L("Спорт")), (18, L("Меха")), (40, L("Психологическое")), (41, L("Триллер")), (14, L("Ужасы")), (13, L("Исторический")), (19, L("Музыка")), (63, L("Ияшикей")),
                                  (76, L("Выживание")), (27, L("Сёнен")), (42, L("Сейнен")), (25, L("Сёдзё")), (43, L("Дзёсей")), (38, L("Военное")), (17, L("Боевые искусства")), (31, L("Супер сила")), (29, L("Космос")), (82, L("Городское фэнтези")),
                                  (6, L("Демоны")), (32, L("Вампиры")), (21, L("Самураи")), (66, L("Махо-сёдзё")), (72, L("Реинкарнация")), (78, L("Путешествие во времени")), (20, L("Пародия")), (35, L("Гарем"))].map { Genre(id: $0.0, title: $0.1) }
}

struct RootView: View {
    @EnvironmentObject var store: AnimeStore
    @Environment(\.scenePhase) var phase
    @Environment(\.openURL) var openURL
    @State var update: AppRelease?
    @State var wasBackground = false
    var body: some View {
        TabView(selection: $store.tab) {
            // Два раздела — аниме и манга; «Моё» и «Загрузки» общие, внутри переключатель Аниме/Манга.
            NavigationStack(path: $store.homePath) { HomeView().routes() }.tabItem { Label(L("Аниме"), systemImage: "play.tv.fill") }.tag(0)
            MangaTab().tabItem { Label(L("Манга"), systemImage: "book.fill") }.tag(4)
            // Один поиск на всё: аниме, манга MangaLib, комиксы Com-X и ссылки Шикимори.
            NavigationStack(path: $store.searchPath) { SearchView().routes() }.tabItem { Label(L("Поиск"), systemImage: "magnifyingglass") }.tag(5)
            NavigationStack { SplitSection(title: L("Моё")) { LibraryView() } manga: { MangaLibraryView() }.routes() }.tabItem { Label(L("Моё"), systemImage: "heart.fill") }.tag(2)
            NavigationStack { SplitSection(title: L("Загрузки")) { DownloadsView() } manga: { MangaDownloadsView() }.routes() }.tabItem { Label(L("Загрузки"), systemImage: "arrow.down.circle.fill") }.tag(3)
        }
        // Запуск: аккаунт и телевизор — по очереди (синхронизация зависит от входа), остальное параллельно и не ждёт поиска приставки.
        .task {
            DownloadCenter.shared.store = store
            await store.refreshAccount(); await store.sync()
            async let finished: Void = store.refreshFinished()
            async let fresh: Void = store.checkNewEpisodes()
            _ = await (finished, fresh)
            await Servers.autoCheck(store)
        }
        .task { await ShikiAccount.shared.syncBoth(store) }
        // Перенос с Шикимори виден на любом экране, а не только в меню аккаунта.
        .overlay(alignment: .bottom) { ShikiSyncBanner().padding(.bottom, 62) }
        .task { if Updater.due { update = try? await Updater.check() } }
        // Новая версия на GitHub: iPhone не ставит IPA сам — открываем страницу релиза.
        .alert(update.map { L("Доступна Yoru \($0.version)") } ?? "", isPresented: Binding(get: { update != nil }, set: { if !$0 { update = nil } }), presenting: update) { r in
            Button(L("Скачать на GitHub")) { openURL(r.page) }
            Button(L("Позже"), role: .cancel) {}
        } message: { r in Text(L("Сейчас установлена \(Updater.current).\(r.notes.isEmpty ? "" : "\n\n" + String(r.notes.prefix(600)))")) }
        // Синхронизация с телевизором — только после настоящего возврата в приложение: Пункт управления, уведомления
        // и первый показ при запуске тоже дают .active, но ради них поиск приставки в сети (до 6 с) не запускается.
        .onChange(of: phase) {
            if phase == .background {
                wasBackground = true
                // Перед уходом в фон отдаём изменения в аккаунт Yoru — вдруг приложение потом удалят.
                if YoruAccount.shared.logged {
                    let id = UIApplication.shared.beginBackgroundTask(expirationHandler: nil)
                    Task { await YoruAccount.shared.sync(); UIApplication.shared.endBackgroundTask(id) }
                }
            }
            else if phase == .active && wasBackground { wasBackground = false; Task { await store.sync(); await store.refreshFinished() } }
        }
        .onAppear {
            #if DEBUG
            if let t = QA.value("--tab").flatMap(Int.init) { store.tab = t }
            if QA.has("--open-schedule") { store.homePath = [.schedule] }
            if QA.value("--search") != nil { store.tab = 5 }
            // Проверка загрузок и Live Activity: две тестовые серии по ссылке из --qa-download-url.
            if QA.has("--qa-enqueue"), QA.value("--qa-download-url") != nil, DownloadCenter.shared.items.isEmpty {
                // Чёрный клевер (MAL 34572): у 3-й серии метка «Филлер», у 29-й — «Рекап», у обеих оценка.
                let series = AnimeItem(["id": 1, "myAnimeListId": 34572, "titles": ["ru": "Тестовое аниме"]])
                Task { for n in [3, 29] { try? await DownloadCenter.shared.enqueue(Translation(["id": 1, "type": "voiceRu", "authorsSummary": "Тест"]), Episode(["id": 900000 + n, "episodeFull": "\(n) серия", "episodeInt": n, "episodeType": "tv"]), series, store: store) } }
            }
            if let m = QA.value("--manga-open") {
                let parts = m.split(separator: ":", maxSplits: 1).map(String.init)
                if parts.count == 2, let source = MangaSource(rawValue: parts[0]) { store.tab = 4; MangaStore.shared.source = source; MangaStore.shared.path = [MangaItem(source: source, key: parts[1], title: L("Манга"))] }
            }
            if let id = QA.value("--open-id").flatMap(Int.init) { store.homePath = [.title(AnimeItem(["id": id]))] }
            if QA.has("--open-first") { Task { await store.loadShelf(Shelves.airing); if let f = store.shelves[Shelves.airing]?.first { store.homePath = [.title(f, resume: QA.has("--resume"))] } } }
            #endif
        }
    }
}
extension View {
    func routes() -> some View {
        // Общий фон нужен и вложенным экранам: без него они чисто чёрные, и под шапкой страницы видна граница.
        navigationDestination(for: Route.self) { r in
            Group {
                switch r {
                case .title(let item, let resume): TitleView(item: item, autoResume: resume)
                case .shelf(let s): ShelfGridView(shelf: s)
                case .schedule: ScheduleView()
                case .search: SearchView()
                case .manga(let m): MangaTitleView(item: m)
                }
            }.background(NightBackground())
        }
        .navigationDestination(for: MangaItem.self) { MangaTitleView(item: $0).background(NightBackground()) }
        .background(NightBackground())
        .toolbarBackground(Night.bg.opacity(0.92), for: .navigationBar)
    }
}

// MARK: Общие элементы

// Размеры зависят не от устройства, а от места, которое есть у окна: на складном iPhone, в Split View
// и в Stage Manager окно меняет размер на ходу. Широкое окно (regular) — крупные постеры, как на iPad.
enum Metrics {
    static func regular(_ size: UserInterfaceSizeClass?) -> Bool { size == .regular }
    static func poster(_ size: UserInterfaceSizeClass?) -> CGSize { regular(size) ? CGSize(width: 150, height: 225) : CGSize(width: 112, height: 168) }
    // Ширина карточки в сетке шириной width: столько колонок, сколько помещается (не меньше трёх), без пустых зазоров.
    static func grid(width w: CGFloat, size: UserInterfaceSizeClass?) -> (count: Int, width: CGFloat) {
        let count = max(3, Int((w + 12) / (poster(size).width + 12)))
        return (count, floor((w - 12 * CGFloat(count - 1)) / CGFloat(count)))
    }
}
// Сетка карточек по ширине своего места: при сгибании, развороте и изменении окна колонки пересчитываются.
struct CardGrid<Content: View>: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var width: CGFloat = 0
    @ViewBuilder let content: (CGFloat) -> Content
    var body: some View {
        // Колонки гибкие: сетка всегда занимает ровно предложенную ширину. С колонками фиксированной ширины она
        // раздвигала экран, если тот на миг становился шире (переход на раскрытом iPhone Duo), и потом не давала
        // ему сузиться — левая колонка уезжала за край. Ширину карточки считаем по пустой полоске над сеткой.
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.frame(height: 0).frame(maxWidth: .infinity)
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            if width > 0 {
                let g = Metrics.grid(width: width, size: sizeClass)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: g.count), alignment: .leading, spacing: 18) { content(g.width) }
            }
        }
    }
}
// Оценка Шикимори (Shiki). Оценку Anime 365 не показываем: это та же оценка MyAnimeList, только старее.
struct ScoreChip: View {
    @ObservedObject var shiki = Shikimori.shared
    let item: AnimeItem
    var body: some View {
        let s = shiki.score(item) ?? 0
        // Пока оценки нет, вид пустой, но на месте: иначе onAppear не сработает и оценку никто не запросит.
        ZStack(alignment: .leading) {
            Color.clear.frame(width: 0, height: 0)
            if s > 0 { Self.score(s, "Shiki") }
        }.onAppear { shiki.want(item) }
    }
    static func color(_ v: Double) -> Color { v >= 8 ? Night.scoreHigh : v >= 6.5 ? Night.scoreMid : Night.scoreLow }
    static func text(_ v: Double) -> String { Lang.decimal(String(format: "%.1f", v)) }
    static func score(_ v: Double, _ label: String) -> some View {
        HStack(spacing: 2) {
            Text(label).font(.system(size: 9, weight: .heavy)).foregroundStyle(Night.muted)
            Text(text(v)).font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(color(v))
        }.accessibilityElement(children: .combine)
    }
}
// Подпись карточки: оценка и год.
struct CardMeta: View {
    @ObservedObject var shiki = Shikimori.shared
    let item: AnimeItem
    var body: some View {
        // Отступ — только когда оценка есть: иначе год сдвигался относительно названия.
        HStack(spacing: 0) {
            ScoreChip(item: item).padding(.trailing, (shiki.score(item) ?? 0) > 0 ? 6 : 0).layoutPriority(1)
            Text(item.year > 0 ? "\(item.year)" : item.kind).foregroundStyle(Night.muted)
        }
    }
}
// Крупная оценка на странице аниме и манги.
struct ScoreBox: View {
    let label: String
    let value: Double
    var link = false
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(ScoreChip.text(value)).font(.system(size: 17, weight: .heavy)).monospacedDigit().foregroundStyle(ScoreChip.color(value))
            HStack(spacing: 3) { Text(label); if link { Image(systemName: "arrow.up.right") } }.font(.system(size: 10, weight: .semibold)).foregroundStyle(Night.muted)
        }.padding(.horizontal, 9).padding(.vertical, 5).background(Night.raised, in: RoundedRectangle(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).stroke(Night.stroke))
        .accessibilityElement(children: .combine)
    }
}
struct UHDBadge: View {
    var body: some View {
        Text("4K").font(.system(size: 10, weight: .heavy)).foregroundStyle(Night.onAccent).padding(.horizontal, 5).padding(.vertical, 2)
            .background(Night.accent, in: RoundedRectangle(cornerRadius: 5)).accessibilityLabel(L("Есть 4K"))
    }
}
struct ProgressLine: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) { Capsule().fill(Night.track); Capsule().fill(Night.progress).frame(width: max(3, g.size.width * min(1, value))) }
        }.frame(height: 3)
    }
}
// MARK: Плитки со статусом
// Как на Шикимори: карточка подкрашена цветом статуса, в углу постера — значок.
// Аниме — статус в списке Шикимори, манга — папка закладок MangaLib (MangaMarks).
struct StatusMark: Equatable { let color: Color; let icon: String; let title: String }
extension Color {
    init?(hexString s: String) {
        var h = s.trimmingCharacters(in: .whitespaces); if h.hasPrefix("#") { h.removeFirst() }
        if h.count == 3 { h = h.map { "\($0)\($0)" }.joined() }
        guard h.count == 6 || h.count == 8, let v = UInt64(h.prefix(6), radix: 16) else { return nil }
        self.init(red: Double((v >> 16) & 0xff) / 255, green: Double((v >> 8) & 0xff) / 255, blue: Double(v & 0xff) / 255)
    }
}
extension ShikiRate {
    private static let marks: [String: (String, String)] = ["completed": ("#3fa043", "checkmark"), "watching": ("#6b5ce7", "play.fill"), "rewatching": ("#6b5ce7", "arrow.triangle.2.circlepath"),
                                                            "planned": ("#2f86d6", "clock"), "on_hold": ("#f0932b", "pause.fill"), "dropped": ("#e0453a", "xmark")]
    var mark: StatusMark? { Self.marks[status].map { StatusMark(color: Color(hexString: $0.0) ?? .gray, icon: $0.1, title: L("Шикимори: ") + Self.statusTitle(status)) } }
}
struct StatusCorner: View {
    let mark: StatusMark
    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            Path { p in p.move(to: CGPoint(x: 38, y: 0)); p.addLine(to: CGPoint(x: 38, y: 38)); p.addLine(to: CGPoint(x: 0, y: 38)); p.closeSubpath() }.fill(mark.color)
            Image(systemName: mark.icon).font(.system(size: 11, weight: .heavy)).foregroundStyle(.white).padding(5)
        }
        .frame(width: 38, height: 38).clipShape(UnevenRoundedRectangle(bottomTrailingRadius: 12)).accessibilityLabel(mark.title)
    }
}
extension View {
    // Подложка цвета статуса чуть шире карточки: раскладка сетки не меняется.
    @ViewBuilder func statusTile(_ m: StatusMark?) -> some View {
        if let m { padding(6).background(m.color.opacity(0.3), in: RoundedRectangle(cornerRadius: 17)).padding(-6) } else { self }
    }
}

struct PosterCard: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @EnvironmentObject var store: AnimeStore
    @ObservedObject private var downloaded = DownloadedSeries.shared
    @ObservedObject var uhd = UHD.shared
    @ObservedObject var shiki = ShikiAccount.shared
    @ObservedObject var scores = Shikimori.shared
    let item: AnimeItem
    var progress: Double? = nil
    var caption: String? = nil
    var width: CGFloat? = nil
    var body: some View {
        let width = self.width ?? Metrics.poster(sizeClass).width
        let h = width * 1.5, mark = shiki.rate(item)?.mark
        VStack(alignment: .leading, spacing: 5) {
            ZStack(alignment: .bottom) {
                CachedPoster(url: item.posterSmall, fill: true).frame(width: width, height: h).background(Night.surface).clipShape(RoundedRectangle(cornerRadius: 12))
                if let progress { ProgressLine(value: progress).padding(.horizontal, 8).padding(.bottom, 8) }
            }
            .overlay(alignment: .bottomTrailing) { if let mark { StatusCorner(mark: mark) } }
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 4) {
                    if store.hasNew(item) { Text(L("Новая серия")).font(.system(size: 10, weight: .bold)).foregroundStyle(Night.onAccent).padding(.horizontal, 6).padding(.vertical, 3).background(Night.fresh, in: Capsule()) }
                    if let aired = scores.aired(item) { AiredBadge(text: aired) }
                }.padding(6)
            }
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 4) {
                    if uhd.has(item) { UHDBadge() }
                    if downloaded.ids.contains(item.id) { Image(systemName: "arrow.down.circle.fill").font(.system(size: 17)).foregroundStyle(.white, Night.ink.opacity(0.7)) }
                }.padding(6)
            }
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Night.stroke))
            Text(item.title).font(.system(size: 13, weight: .bold)).foregroundStyle(Night.text).lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
            HStack(spacing: 6) {
                if let caption { Text(caption).foregroundStyle(Night.muted) } else { CardMeta(item: item) }
            }.font(.system(size: 12)).lineLimit(1)
        }
        .frame(width: width).statusTile(mark).contentShape(Rectangle())
        .onAppear { uhd.want(item, store: store); scores.want(item) }
        .accessibilityElement(children: .combine)
    }
}
// Вышло серий / всего у онгоинга (данные Шикимори).
struct AiredBadge: View {
    let text: String
    var body: some View {
        Text(text).font(.system(size: 10, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            .padding(.horizontal, 6).padding(.vertical, 3).background(Night.ink.opacity(0.85), in: RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.white.opacity(0.18)))
            .accessibilityLabel(L("Вышло серий: ") + text.replacingOccurrences(of: " / ", with: L(" из ")).replacingOccurrences(of: "?", with: L("неизвестно")))
    }
}
struct ShelfRow<Content: View>: View {
    let title: String
    var more: Route? = nil
    @ViewBuilder let content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(size: 19, weight: .bold)).foregroundStyle(Night.text)
                Spacer()
                if let more { NavigationLink(value: more) { Text(L("Все")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.muted) } }
            }.padding(.horizontal, 18)
            // Отступ сверху и снизу — чтобы подложка цветной плитки (statusTile) не обрезалась.
            ScrollView(.horizontal, showsIndicators: false) { LazyHStack(alignment: .top, spacing: 12) { content }.padding(.horizontal, 18).padding(.vertical, 6) }.padding(.vertical, -6)
        }
    }
}
// Полка, которая сама загружает свою подборку с сайта и держит её в памяти до перезапуска.
struct RemoteShelf: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @EnvironmentObject var store: AnimeStore
    let shelf: Shelf
    var exclude: Int = 0
    var body: some View {
        let items = (store.shelves[shelf] ?? []).filter { $0.id != exclude }
        Group {
            if store.shelves[shelf] == nil {
                ShelfRow(title: shelf.title) { ForEach(0..<6, id: \.self) { _ in RoundedRectangle(cornerRadius: 12).fill(Night.surface).frame(width: Metrics.poster(sizeClass).width, height: Metrics.poster(sizeClass).height + 44) } }
            } else if !items.isEmpty {
                ShelfRow(title: shelf.title, more: .shelf(shelf)) { ForEach(items) { item in NavigationLink(value: Route.title(item)) { PosterCard(item: item) }.buttonStyle(.plain) } }
            }
        }
        .task { await store.loadShelf(shelf) }
    }
}
struct PillStyle: ButtonStyle {
    var primary = false
    // Действие выполняется: спиннер слева от надписи, повторные нажатия не проходят.
    var busy = false
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) { if busy { ProgressView().tint(primary ? Night.onAccent : Night.text).controlSize(.small) }; configuration.label }
            .allowsHitTesting(!busy)
            .font(.system(size: 15, weight: .semibold)).lineLimit(1).padding(.horizontal, 16).frame(minHeight: 46)
            .foregroundStyle(primary ? Night.onAccent : Night.text)
            .background(primary ? Night.accent : Night.raised, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(primary ? .clear : Night.stroke))
            .opacity(configuration.isPressed ? 0.8 : 1).scaleEffect(configuration.isPressed ? 0.97 : 1).animation(.easeOut(duration: 0.13), value: configuration.isPressed)
    }
}
struct Chip: View {
    let title: String; var selected = false
    var body: some View {
        Text(title).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 14).frame(height: 36)
            .foregroundStyle(selected ? Night.onAccent : Night.text).background(selected ? Night.accent : Night.raised, in: Capsule()).overlay(Capsule().stroke(Night.stroke))
    }
}
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? 360, subviews).size }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (i, p) in arrange(b.width, subviews).points.enumerated() { subviews[i].place(at: CGPoint(x: b.minX + p.x, y: b.minY + p.y), proposal: .unspecified) }
    }
    func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, points: [CGPoint]) {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, points: [CGPoint] = []
        for s in subviews { let size = s.sizeThatFits(.unspecified); if x + size.width > width, x > 0 { x = 0; y += line + spacing; line = 0 }; points.append(CGPoint(x: x, y: y)); x += size.width + spacing; line = max(line, size.height) }
        return (CGSize(width: width, height: y + line), points)
    }
}
struct PosterGrid: View {
    let items: [AnimeItem]
    var onLast: (() -> Void)? = nil
    var body: some View {
        CardGrid { cardWidth in
            ForEach(items) { item in
                NavigationLink(value: Route.title(item)) { PosterCard(item: item, width: cardWidth) }.buttonStyle(.plain)
                    .contextMenu { if let u = Shikimori.url(item) { Link(destination: u) { Label(L("Открыть на Шикимори"), systemImage: "arrow.up.right") } } }
                    .onAppear { if item.id == items.last?.id { onLast?() } }
            }
        }.padding(.horizontal, 18)
    }
}
struct EmptyState: View {
    let icon: String; let title: String; let text: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 40, weight: .light)).foregroundStyle(Night.muted)
            Text(title).font(.system(size: 18, weight: .bold)).foregroundStyle(Night.text)
            Text(text).font(.system(size: 14)).foregroundStyle(Night.muted).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity).padding(.vertical, 40).padding(.horizontal, 30)
    }
}

// MARK: Главная

struct HomeView: View {
    @EnvironmentObject var store: AnimeStore
    @State var login = false
    @State var accounts = false
    var continueItems: [AnimeItem] { store.history.filter { store.lastEpisode($0) != 0 && !store.finished($0) }.prefix(15).map { $0 } }
    var fresh: [AnimeItem] { store.favorites.filter { store.hasNew($0) } }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                HStack {
                    Text(L("Аниме")).font(.system(size: 24, weight: .heavy)).foregroundStyle(Night.text)
                    Spacer()
                    Button { accounts = true } label: { Image(systemName: store.token.isEmpty ? "person.crop.circle.badge.plus" : "person.crop.circle.fill").font(.system(size: 26)).foregroundStyle(Night.text) }
                        .accessibilityLabel(L("Аккаунты"))
                }.padding(.horizontal, 18)
                Hero()
                HStack(spacing: 10) {
                    NavigationLink(value: Route.schedule) { Label(L("Расписание"), systemImage: "calendar") }.buttonStyle(PillStyle())
                    NavigationLink(value: Route.shelf(Shelves.airing)) { Label(L("Онгоинги"), systemImage: "dot.radiowaves.left.and.right") }.buttonStyle(PillStyle())
                }.padding(.horizontal, 18)
                if !continueItems.isEmpty {
                    ShelfRow(title: L("Продолжить просмотр")) {
                        ForEach(continueItems) { item in
                            NavigationLink(value: Route.title(item)) { PosterCard(item: item, progress: max(0.02, store.fraction(store.lastEpisode(item))), caption: store.lastEpisodeTitle(item)) }.buttonStyle(.plain)
                        }
                    }
                }
                if !fresh.isEmpty { ShelfRow(title: L("Новые серии в избранном")) { ForEach(fresh) { item in NavigationLink(value: Route.title(item)) { PosterCard(item: item) }.buttonStyle(.plain) } } }
                RemoteShelf(shelf: Shelves.airing)
                if !store.favorites.isEmpty { ShelfRow(title: L("Мой список")) { ForEach(store.favorites.prefix(20)) { item in NavigationLink(value: Route.title(item)) { PosterCard(item: item) }.buttonStyle(.plain) } } }
                ForEach(Shelves.home, id: \.self) { RemoteShelf(shelf: $0) }
            }.padding(.vertical, 12)
        }
        .refreshable { store.shelves = [:]; await store.loadShelf(Shelves.airing) }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $login) { LoginView() }
        .sheet(isPresented: $accounts) { MangaAccountsView() }
        .onAppear {
            #if DEBUG
            if QA.has("--accounts") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { accounts = true } }
            if QA.has("--login") { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { login = true } }
            #endif
        }
    }
}
// Баннер на главной убран: здесь остаётся только сообщение «нет связи».
struct Hero: View {
    @EnvironmentObject var store: AnimeStore
    var body: some View {
        if store.shelfErrors[Shelves.airing] != nil {
            VStack(spacing: 12) {
                EmptyState(icon: "exclamationmark.circle", title: L("Каталог Anime 365 недоступен"), text: store.shelfErrors[Shelves.airing] ?? "")
                HStack(spacing: 10) {
                    Button(L("Повторить")) { Task { store.shelfErrors[Shelves.airing] = nil; await store.loadShelf(Shelves.airing) } }.buttonStyle(PillStyle(primary: true))
                    Button(L("Мои загрузки")) { store.tab = 3 }.buttonStyle(PillStyle())
                }
            }.frame(maxWidth: .infinity)
        }
    }
}

// MARK: Поиск

// Фильтры поиска. Без текста их применяет сервер; вместе с текстом он chips не учитывает, поэтому найденное отбираем здесь.
struct SearchFilters: Hashable {
    struct Period: Hashable { let title: String; let from: Int; let to: Int }
    static let statuses = [("1", L("Онгоинг")), ("0", L("Завершён"))]
    static let kinds = [("tv", L("ТВ-сериал")), ("movie", L("Фильм")), ("ona", "ONA"), ("ova", "OVA"), ("special", L("Спецвыпуск"))]
    static let seasons = ["Зима", "Весна", "Лето", "Осень"]
    static var thisYear: Int { Calendar(identifier: .gregorian).component(.year, from: Date()) }
    // С октября известен и зимний сезон следующего года.
    static var periods: [Period] {
        let last = thisYear + (Calendar(identifier: .gregorian).component(.month, from: Date()) >= 10 ? 1 : 0)
        return stride(from: last, through: 2010, by: -1).map { Period(title: "\($0)", from: $0, to: $0) }
            + [Period(title: L("2000-е"), from: 2000, to: 2009), Period(title: L("1990-е"), from: 1990, to: 1999), Period(title: L("До 1990"), from: 1900, to: 1989)]
    }
    var status: String?
    var kinds: Set<String> = []
    var season: String?
    var period: Period?
    var genres: Set<Int> = []
    var isActive: Bool { self != SearchFilters() }
    // Сезон бывает только у конкретного года: без него берём текущий, а с десятилетием сезон снимаем.
    mutating func pick(season s: String) { season = season == s ? nil : s; if season != nil, period == nil || period!.from != period!.to { period = Period(title: "\(Self.thisYear)", from: Self.thisYear, to: Self.thisYear) } }
    mutating func pick(period p: Period) { period = period == p ? nil : p; if period == nil || p.from != p.to { season = nil } }
    private var kindCodes: Set<String> { kinds.contains("special") ? kinds.union(["tv_special"]) : kinds }
    private var seasonYear: String? { season.flatMap { s in period.map { "\(s) \($0.from)" } } }
    var params: [String: String] {
        var p: [String: String] = [:], chips: [String] = []
        if !genres.isEmpty { chips.append("genre@=" + genres.sorted().map(String.init).joined(separator: ",")) }
        if !kinds.isEmpty { chips.append("type=" + kindCodes.sorted().joined(separator: ",")) }
        if let seasonYear { p["season"] = seasonYear } else if let period { chips.append("yearseason=\(period.from)-\(period.to)") }
        if let status { p["isAiring"] = status }
        if !chips.isEmpty { p["chips"] = chips.joined(separator: ";") }
        return p
    }
    func matches(_ item: AnimeItem) -> Bool {
        let o = item.object
        if let status, (o["isAiring"] as? NSNumber)?.stringValue != status { return false }
        if !kinds.isEmpty, !kindCodes.contains(o["type"] as? String ?? "") { return false }
        if let seasonYear { if o["season"] as? String != seasonYear { return false } } else if let period, !(period.from...period.to).contains(item.year) { return false }
        return genres.isSubset(of: Set(item.genres.map(\.id)))
    }
    struct Tag: Identifiable { let id: String; let title: String; let remove: (inout SearchFilters) -> Void }
    var tags: [Tag] {
        var t: [Tag] = []
        if let status { t.append(Tag(id: "status", title: Self.statuses.first { $0.0 == status }?.1 ?? "") { $0.status = nil }) }
        for (code, title) in Self.kinds where kinds.contains(code) { t.append(Tag(id: code, title: title) { $0.kinds.remove(code) }) }
        if let season { t.append(Tag(id: "season", title: Lang.server(season)) { $0.season = nil }) }
        if let period { t.append(Tag(id: "period", title: period.title) { $0.period = nil; $0.season = nil }) }
        for g in Shelves.genres where genres.contains(g.id) { t.append(Tag(id: "g\(g.id)", title: g.title) { $0.genres.remove(g.id) }) }
        return t
    }
    var title: String { let t = tags; return t.count == 1 ? t[0].title : L("По фильтрам") }
}

struct FiltersSheet: View {
    @Binding var applied: SearchFilters
    @Environment(\.dismiss) var dismiss
    @State private var draft: SearchFilters
    init(applied: Binding<SearchFilters>) { _applied = applied; _draft = State(initialValue: applied.wrappedValue) }
    var body: some View {
        VStack(spacing: 0) {
            HStack { Text(L("Фильтры")).font(.system(size: 22, weight: .bold)).foregroundStyle(Night.text); Spacer(); Button(L("Закрыть")) { dismiss() }.buttonStyle(PillStyle()) }.padding(20)
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    section(L("Статус")) { ForEach(SearchFilters.statuses, id: \.0) { s in chip(s.1, draft.status == s.0) { draft.status = draft.status == s.0 ? nil : s.0 } } }
                    section(L("Тип")) { ForEach(SearchFilters.kinds, id: \.0) { k in chip(k.1, draft.kinds.contains(k.0)) { draft.kinds.formSymmetricDifference([k.0]) } } }
                    section(L("Сезон")) { ForEach(SearchFilters.seasons, id: \.self) { s in chip(Lang.server(s), draft.season == s) { draft.pick(season: s) } } }
                    VStack(alignment: .leading, spacing: 10) {
                        heading(L("Год")).padding(.horizontal, 20)
                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 8) { ForEach(SearchFilters.periods, id: \.self) { p in chip(p.title, draft.period == p) { draft.pick(period: p) }.id(p) } }.padding(.horizontal, 20).padding(.vertical, 1)
                            }.onAppear { if let p = draft.period { proxy.scrollTo(p, anchor: .center) } }
                        }
                    }
                    section(L("Жанры"), note: L("Если выбрать несколько, покажем аниме, где есть все сразу")) { ForEach(Shelves.genres) { g in chip(g.title, draft.genres.contains(g.id)) { draft.genres.formSymmetricDifference([g.id]) } } }
                }.padding(.bottom, 20)
            }
            HStack(spacing: 10) {
                Button(L("Сбросить")) { draft = SearchFilters() }.buttonStyle(PillStyle()).disabled(!draft.isActive).opacity(draft.isActive ? 1 : 0.5)
                Button { applied = draft; dismiss() } label: { Text(L("Показать")).frame(maxWidth: .infinity) }.buttonStyle(PillStyle(primary: true))
            }.padding(.horizontal, 20).padding(.vertical, 12)
        }
        .background(NightBackground()).presentationDetents([.large])
    }
    private func heading(_ t: String) -> some View { Text(t).font(.system(size: 17, weight: .semibold)).foregroundStyle(Night.text) }
    private func chip(_ title: String, _ on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) { Chip(title: title, selected: on) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    private func section<C: View>(_ title: String, note: String? = nil, @ViewBuilder _ chips: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            heading(title)
            if let note { Text(note).font(.system(size: 13)).foregroundStyle(Night.muted) }
            FlowLayout { chips() }
        }.padding(.horizontal, 20)
    }
}

struct SearchView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    @EnvironmentObject var store: AnimeStore
    @State var query = ""
    @State var filters = SearchFilters()
    @State var filtersOpen = false
    @State var items: [AnimeItem] = []
    @State var busy = false
    @State var message = ""
    @State var exhausted = false
    @State var manga: [MangaItem] = []
    @State var mangaBusy = false
    @State var opening = false
    @FocusState var focused: Bool
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Night.muted)
                    TextField("", text: $query, prompt: Text(L("Аниме, манга, комиксы")).foregroundStyle(Night.muted)).font(.system(size: 17)).foregroundStyle(Night.text)
                        .submitLabel(.search).autocorrectionDisabled().focused($focused)
                    if !query.isEmpty { Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Night.muted) }.accessibilityLabel(L("Очистить")) }
                }
                .padding(.horizontal, 14).frame(height: 50).background(Night.raised, in: RoundedRectangle(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).stroke(Night.stroke)).padding(.horizontal, 18)
                filterBar
                if query.isEmpty {
                    Text(header).font(.system(size: 19, weight: .bold)).foregroundStyle(Night.text).padding(.horizontal, 18)
                    if !message.isEmpty { Text(message).foregroundStyle(Night.muted).padding(.horizontal, 18); Button(L("Повторить")) { Task { await load(reset: true) } }.buttonStyle(PillStyle()).padding(.horizontal, 18) }
                    PosterGrid(items: items) { Task { await load(reset: false) } }
                    if items.isEmpty && !busy && message.isEmpty && filters.isActive { EmptyState(icon: "line.3.horizontal.decrease.circle", title: L("Ничего не нашлось"), text: L("Попробуйте убрать часть фильтров")) }
                    if busy { ProgressView().frame(maxWidth: .infinity).padding() }
                } else {
                    // Общий поиск: аниме, манга MangaLib и комиксы Com-X — каждый своим рядом.
                    if busy || !items.isEmpty {
                        ShelfRow(title: L("Аниме")) {
                            if busy && items.isEmpty { placeholders }
                            ForEach(items) { item in NavigationLink(value: Route.title(item)) { PosterCard(item: item) }.buttonStyle(.plain).onAppear { if item.id == items.last?.id { Task { await load(reset: false) } } } }
                        }
                    }
                    if !message.isEmpty { Text(message).foregroundStyle(Night.muted).padding(.horizontal, 18); Button(L("Повторить")) { Task { await load(reset: true) } }.buttonStyle(PillStyle()).padding(.horizontal, 18) }
                    ForEach(MangaSource.allCases) { src in
                        let list = manga.filter { $0.source == src }
                        if mangaBusy || !list.isEmpty {
                            ShelfRow(title: src == .mangalib ? L("Манга · MangaLib") : L("Комиксы · Com-X")) {
                                if mangaBusy && list.isEmpty { placeholders }
                                ForEach(list) { m in NavigationLink(value: m) { MangaCard(item: m) }.buttonStyle(.plain) }
                            }
                        }
                    }
                    if items.isEmpty && manga.isEmpty && !busy && !mangaBusy && message.isEmpty { EmptyState(icon: "sparkle.magnifyingglass", title: L("Ничего не нашлось"), text: filters.isActive ? L("Попробуйте другое название или уберите фильтры") : L("Попробуйте другое название")) }
                }
                if !query.isEmpty, !busy, let url = Shikimori.search(query) {
                    Link(destination: url) { Label(L("Найти «\(query)» на Шикимори"), systemImage: "arrow.up.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.progress) }.padding(.horizontal, 18)
                }
            }.padding(.vertical, 12)
        }
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle(L("Поиск")).toolbarTitleDisplayMode(.inline)
        .onChange(of: store.tab) { if store.tab == 5 && query.isEmpty && !filters.isActive { focused = true } }
        .onAppear {
            #if DEBUG
            if let q = QA.value("--search"), query.isEmpty, items.isEmpty { query = q; return }
            #endif
            if items.isEmpty && query.isEmpty { focused = true }
        }
        .sheet(isPresented: $filtersOpen) { FiltersSheet(applied: $filters) }
        .task(id: Request(query: query, filters: filters)) { do { try await Task.sleep(for: .milliseconds(query.isEmpty ? 0 : 350)); await load(reset: true) } catch {} }
        .task(id: query) {
            if let link = Shikimori.link(query) { await open(link); return }
            do { try await Task.sleep(for: .milliseconds(450)); await searchManga() } catch {}
        }
        .overlay { if opening { VStack(spacing: 10) { ProgressView().tint(Night.text); Text(L("Открываю ссылку Шикимори…")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text) }.padding(20).background(Night.raised.opacity(0.96), in: RoundedRectangle(cornerRadius: 16)) } }
    }
    // Оба источника параллельно; ошибки молча пропускаем — это дополнение к аниме, не основной результат.
    // Вставили ссылку Шикимори — сразу открываем это аниме или мангу; не нашлось у нас — ищем по названию.
    func open(_ link: Shikimori.Link) async {
        opening = true; defer { opening = false }
        focused = false
        do {
            switch try await Shikimori.resolve(link, store: store) {
            case .anime(let item)?: query = ""; store.searchPath.append(.title(item))
            case .manga(let m)?: query = ""; store.searchPath.append(.manga(m))
            case .title(let t)?: query = t
            case nil: message = L("Шикимори не знает такую страницу")
            }
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
    }
    var placeholders: some View { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 12).fill(Night.surface).frame(width: Metrics.poster(sizeClass).width, height: Metrics.poster(sizeClass).width * 1.5).overlay(ProgressView()) } }
    func searchManga() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { manga = []; mangaBusy = false; return }
        mangaBusy = true; manga = []
        async let a = try? MangaAPI.search(.mangalib, q, page: 1)
        async let b = try? MangaAPI.search(.comx, q, page: 1)
        let (x, y) = await (a, b)
        guard q == query.trimmingCharacters(in: .whitespaces), !Task.isCancelled else { return }
        manga = Array((x?.0 ?? []).prefix(12)) + Array((y?.0 ?? []).prefix(8))
        mangaBusy = false
    }
    struct Request: Hashable { let query: String; let filters: SearchFilters }
    // Кнопка «Фильтры» и выбранное рядом с ней; нажатие на выбранное снимает его.
    var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button { focused = false; filtersOpen = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "slider.horizontal.3"); Text(L("Фильтры"))
                        if filters.isActive { Text("\(filters.tags.count)").monospacedDigit().foregroundStyle(Night.muted) }
                    }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text).padding(.horizontal, 14).frame(height: 36).background(Night.raised, in: Capsule()).overlay(Capsule().stroke(Night.stroke))
                }.buttonStyle(.plain)
                ForEach(filters.tags) { tag in
                    Button { tag.remove(&filters) } label: {
                        HStack(spacing: 6) { Text(tag.title); Image(systemName: "xmark").font(.system(size: 11, weight: .bold)) }
                            .font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.onAccent).padding(.horizontal, 14).frame(height: 36).background(Night.accent, in: Capsule())
                    }.buttonStyle(.plain).accessibilityLabel(L("Убрать фильтр «\(tag.title)»"))
                }
            }.padding(.horizontal, 18).padding(.vertical, 1)
        }
    }
    var header: String { filters.isActive ? filters.title : L("Популярное сейчас") }
    // С текстом ищем по названию и отбираем найденное сами: вместе с chips сервер текст не учитывает.
    var params: [String: String] {
        if !query.isEmpty, Shikimori.link(query) == nil { return filters.isActive ? ["query": query, "fields": AnimeStore.cardFields + ",type,isAiring"] : ["query": query] }
        return filters.isActive ? filters.params : ["isAiring": "1"]
    }
    func load(reset: Bool) async {
        if busy && !reset { return }
        if !reset && exhausted { return }
        let p = params, f = filters, local = p["query"] != nil && f.isActive
        busy = true; message = ""
        do {
            let found = try await store.shelf(p, offset: reset ? 0 : items.count, limit: local ? 100 : 24)
            guard p == params, f == filters else { return }
            let a = local ? found.filter(f.matches) : found
            if reset { items = a } else { let ids = Set(items.map(\.id)); items += a.filter { !ids.contains($0.id) } }
            exhausted = local || a.count < 24
        } catch { if !Task.isCancelled { message = error.localizedDescription } }
        busy = false
    }
}
struct ShelfGridView: View {
    @EnvironmentObject var store: AnimeStore
    let shelf: Shelf
    @State var items: [AnimeItem] = []
    @State var busy = false
    @State var exhausted = false
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 0) { PosterGrid(items: items) { Task { await more() } }.padding(.vertical, 12); if busy { ProgressView().frame(maxWidth: .infinity).padding() } } }
            .navigationTitle(shelf.title).toolbarTitleDisplayMode(.inline)
            .task { if items.isEmpty { items = store.shelves[shelf] ?? []; if items.isEmpty { await more() } } }
    }
    func more() async {
        guard !busy, !exhausted else { return }
        busy = true
        if let a = try? await store.shelf(shelf.params, offset: items.count) { let ids = Set(items.map(\.id)); items += a.filter { !ids.contains($0.id) }; exhausted = a.count < 24 }
        busy = false
    }
}

// MARK: Моё

struct LibraryView: View {
    @EnvironmentObject var store: AnimeStore
    @ObservedObject var shiki = ShikiAccount.shared
    @State var section = 0
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Picker(L("Раздел"), selection: $section) { Text(L("Мой список")).tag(0); Text(L("История")).tag(1); if shiki.signedIn { Text(L("Шикимори")).tag(2) } }.pickerStyle(.segmented).padding(.horizontal, 18)
                if section == 2 { ShikiListView() } else {
                let items = section == 0 ? store.favorites : store.history
                if items.isEmpty {
                    EmptyState(icon: section == 0 ? "heart" : "clock", title: section == 0 ? L("Список пуст") : L("Вы ещё ничего не смотрели"),
                               text: section == 0 ? L("Нажмите «Мой список» на странице аниме — оно появится здесь и на телевизоре") : L("Начатые серии появятся здесь и на полке «Продолжить просмотр»"))
                } else { PosterGrid(items: items) }
                }
            }.padding(.vertical, 12)
        }
        .refreshable { if section == 2 { await shiki.refresh() } }
        .onChange(of: shiki.signedIn) { if !shiki.signedIn && section == 2 { section = 0 } }
        .onAppear {
            #if DEBUG
            if QA.has("--shiki-demo") && QA.value("--tab") == "2" { section = 2 }
            #endif
        }
        .navigationTitle(L("Моё")).toolbarTitleDisplayMode(.inline)
    }
}

// MARK: Шикимори: оценка на странице аниме и список пользователя

struct ShikiSyncBanner: View {
    @ObservedObject var shiki = ShikiAccount.shared
    var body: some View {
        Group {
            if shiki.reporting || !shiki.syncResult.isEmpty {
                HStack(spacing: 10) {
                    if shiki.reporting { ProgressView().tint(Night.text) } else { Image(systemName: "checkmark.circle.fill").foregroundStyle(Night.scoreHigh) }
                    Text(shiki.reporting ? shiki.syncStep : shiki.syncResult).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text).lineLimit(2)
                }
                .padding(.horizontal, 16).padding(.vertical, 12).background(Night.raised.opacity(0.98), in: Capsule()).overlay(Capsule().stroke(Night.stroke))
                .padding(.horizontal, 18).onTapGesture { if !shiki.reporting { shiki.syncResult = "" } }
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: shiki.reporting)
        .animation(.easeOut(duration: 0.2), value: shiki.syncResult)
        .task(id: shiki.syncResult) { guard !shiki.syncResult.isEmpty else { return }; try? await Task.sleep(for: .seconds(5)); if !Task.isCancelled { shiki.syncResult = "" } }
    }
}

struct ShikiRateRow: View {
    let item: AnimeItem
    let watched: Int
    @ObservedObject var shiki = ShikiAccount.shared
    @State var busy = false
    var body: some View {
        if shiki.signedIn && item.malId > 0 {
            let r = shiki.rate(item), score = r?.score ?? 0
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(score > 0 ? L("Моя оценка · \(score)") : L("Моя оценка")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text)
                    if busy { ProgressView().controlSize(.small) }
                    Spacer()
                    Menu {
                        ForEach(ShikiRate.statuses, id: \.0) { s in Button { change { await shiki.setStatus(s.0, for: item) } } label: { if r?.status == s.0 { Label(s.1, systemImage: "checkmark") } else { Text(s.1) } } }
                        if r != nil { Divider(); Button(role: .destructive) { change { await shiki.removeRate(item) } } label: { Label(L("Убрать из списка"), systemImage: "xmark.circle") } }
                    } label: {
                        HStack(spacing: 4) { Text(r.map { ShikiRate.statusTitle($0.status) + ($0.episodes > 0 && $0.status != "completed" ? L(" · \($0.episodes) сер.") : "") } ?? L("Не в списке")); Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
                            .font(.system(size: 13, weight: .semibold)).foregroundStyle(Night.progress)
                    }
                }
                HStack(spacing: 0) {
                    ForEach(1...10, id: \.self) { n in
                        Button { change { await shiki.setScore(score == n ? 0 : n, for: item, watched: watched) } } label: {
                            Image(systemName: n <= score ? "star.fill" : "star").font(.system(size: 19)).foregroundStyle(n <= score ? Color.yellow : Night.muted)
                                .frame(maxWidth: .infinity, minHeight: 34).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel(L("Оценка \(n)"))
                    }
                }
                if !shiki.message.isEmpty { Text(shiki.message).font(.system(size: 12)).foregroundStyle(Night.fresh) }
            }
            .padding(.horizontal, 14).padding(.vertical, 10).background(Night.raised, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Night.stroke))
            .disabled(busy)
        } else if item.malId > 0 {
            // Без входа — приглашение: оценки и статусы будут уходить на Шикимори.
            Button { connect = true } label: {
                HStack(spacing: 8) {
                    Image(systemName: "star.bubble").font(.system(size: 15))
                    Text(L("Оценить и отмечать просмотренное на Шикимори")).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                }.foregroundStyle(Night.text).padding(.horizontal, 14).padding(.vertical, 12)
                .background(Night.raised, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Night.stroke))
            }.buttonStyle(.plain)
            .sheet(isPresented: $connect) { ShikiConnectView() }
        }
    }
    @State var connect = false
    func change(_ work: @escaping () async -> Void) { busy = true; Task { await work(); busy = false } }
}

struct ShikiListView: View {
    @ObservedObject var shiki = ShikiAccount.shared
    @State var filter = "all"
    var body: some View {
        let all = shiki.list
        let shown = filter == "all" ? all : all.filter { $0.status == filter }
        VStack(alignment: .leading, spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button { filter = "all" } label: { Chip(title: L("Все · \(all.count)"), selected: filter == "all") }.buttonStyle(.plain)
                    ForEach(ShikiRate.statuses, id: \.0) { s in
                        let n = all.filter { $0.status == s.0 }.count
                        if n > 0 { Button { filter = s.0 } label: { Chip(title: "\(s.1) · \(n)", selected: filter == s.0) }.buttonStyle(.plain) }
                    }
                }.padding(.horizontal, 18)
            }
            if shiki.loading && all.isEmpty { ProgressView().frame(maxWidth: .infinity).padding() }
            if !shiki.message.isEmpty { Text(shiki.message).font(.system(size: 13)).foregroundStyle(Night.fresh).padding(.horizontal, 18) }
            if !shiki.loading && all.isEmpty { EmptyState(icon: "star", title: L("Список на Шикимори пуст"), text: L("Поставьте оценку на странице аниме или досмотрите серию — оно появится здесь")) }
            LazyVStack(spacing: 10) {
                ForEach(shown) { r in
                    NavigationLink { ShikiOpenView(rate: r) } label: {
                        HStack(spacing: 12) {
                            CachedPoster(url: r.poster, fill: true).frame(width: 52, height: 78).clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                Text(r.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Night.text).lineLimit(2).multilineTextAlignment(.leading)
                                Text(ShikiRate.statusTitle(r.status) + (r.episodes > 0 ? " · \(r.episodes)" + (r.total > 0 ? L(" из \(r.total)") : "") + L(" сер.") : "")).font(.system(size: 13)).foregroundStyle(Night.muted)
                                if r.siteScore > 0 { ScoreChip.score(r.siteScore, "Shiki") }
                            }
                            Spacer(minLength: 0)
                            if r.score > 0 {
                                VStack(spacing: 0) { Text("\(r.score)").font(.system(size: 20, weight: .bold)).foregroundStyle(Color.yellow); Text(L("моя")).font(.system(size: 10)).foregroundStyle(Night.muted) }
                            }
                        }.padding(10).background(Night.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 18)
        }
        .task { if shiki.list.isEmpty || !shiki.loading { await shiki.refresh() } }
    }
}

// Запись со Шикимори → тот же тайтл на Anime 365 (по id MyAnimeList).
struct ShikiOpenView: View {
    let rate: ShikiRate
    @EnvironmentObject var store: AnimeStore
    @State var item: AnimeItem?
    @State var failed = false
    var body: some View {
        Group {
            if let item { TitleView(item: item) }
            else if failed {
                VStack(spacing: 14) {
                    EmptyState(icon: "questionmark.folder", title: L("Нет на Anime 365"), text: L("«\(rate.title)» не нашлось в каталоге"))
                    if let u = URL(string: Shikimori.site + "/animes/\(rate.malId)") { Link(L("Открыть на Шикимори"), destination: u).buttonStyle(PillStyle()) }
                }
            } else { ProgressView() }
        }
        .task {
            guard item == nil else { return }
            if let found = try? await store.shelf(["myAnimeListId": "\(rate.malId)"], limit: 1).first { item = found } else { failed = true }
        }
    }
}

// MARK: Расписание

struct ScheduleView: View {
    @EnvironmentObject var store: AnimeStore
    @State var days: [(weekday: Int, items: [(AnimeItem, Episode)])] = []
    @State var message = ""
    var body: some View {
        List {
            if days.isEmpty && message.isEmpty { ProgressView().frame(maxWidth: .infinity).listRowBackground(Color.clear) }
            if !message.isEmpty { Text(message).foregroundStyle(Night.muted).listRowBackground(Color.clear) }
            ForEach(Array(days.enumerated()), id: \.offset) { i, day in
                Section {
                    ForEach(day.items, id: \.0.id) { item, ep in
                        NavigationLink(value: Route.title(item)) {
                            HStack(spacing: 12) {
                                CachedPoster(url: item.posterSmall, fill: true).frame(width: 46, height: 69).clipShape(RoundedRectangle(cornerRadius: 8))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Night.text).lineLimit(2)
                                    Text("\(ep.title) · \(ep.uploaded.map { Self.day.string(from: $0) } ?? "")").font(.system(size: 13)).foregroundStyle(store.hasNew(item) ? Night.fresh : Night.muted)
                                }
                                Spacer(minLength: 0)
                                ScoreChip(item: item)
                            }
                        }.listRowBackground(Night.surface.opacity(0.6))
                    }
                } header: { Text(title(day.weekday, i)).font(.system(size: 15, weight: .bold)).foregroundStyle(Night.text).textCase(nil) }
            }
            Text(L("Дни посчитаны по выходу последних серий на Anime 365 — перевод может появиться чуть позже.")).font(.system(size: 12)).foregroundStyle(Night.muted).listRowBackground(Color.clear)
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(L("Расписание")).toolbarTitleDisplayMode(.inline)
        .task { do { days = try await store.schedule() } catch { message = error.localizedDescription } }
    }
    static let day: DateFormatter = { let f = DateFormatter(); f.locale = Lang.locale; f.dateFormat = "d MMMM, HH:mm"; return f }()
    func title(_ weekday: Int, _ index: Int) -> String {
        let name = Calendar(identifier: .gregorian).standaloneWeekdaySymbols(ru: true)[weekday - 1]
        return index == 0 && weekday == Calendar.current.component(.weekday, from: Date()) ? L("Сегодня · \(name)") : name.capitalized
    }
}
extension Calendar { func standaloneWeekdaySymbols(ru: Bool) -> [String] { var c = self; c.locale = Lang.locale; return c.standaloneWeekdaySymbols } }

// MARK: Загрузки

struct DownloadsView: View {
    @EnvironmentObject var store: AnimeStore
    @EnvironmentObject var downloads: DownloadCenter
    @State var playback: Playback?
    // Следующая серия открывается только после того, как экран прошлой полностью закрылся:
    // раньше скачанная серия стартовала поверх ещё закрывающегося плеера, и он зависал.
    @State var upNext: (() -> Void)?
    var groups: [(AnimeItem, [DownloadItem])] {
        Dictionary(grouping: downloads.items, by: \.seriesId).values.map { ($0[0].item, $0.sorted { $0.episodeNumber < $1.episodeNumber }) }.sorted { $0.1.map(\.created).max()! > $1.1.map(\.created).max()! }
    }
    var body: some View {
        List {
            if !downloads.missing.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("В аккаунте Yoru есть загрузки, которых нет на этом устройстве: \(downloads.missing.count) \(plural(downloads.missing.count)).")).font(.system(size: 14)).foregroundStyle(Night.text)
                    HStack {
                        Button(L("Восстановить загрузки (\(downloads.missing.count))")) { downloads.restore(store: store) }.buttonStyle(PillStyle(primary: true))
                        Button(L("Скрыть")) { downloads.hideMissing() }.buttonStyle(PillStyle())
                    }
                }.padding(.vertical, 6).listRowBackground(Night.surface.opacity(0.6))
            }
            let running = downloads.items.filter { $0.state == .running }.count
            if running > 0 {
                HStack(spacing: 10) {
                    ProgressView().tint(Night.progress)
                    Text(L("Качается: \(running) \(plural(running))")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text)
                    Spacer()
                    if downloads.totalRate > 1024 { Text(DownloadCenter.speed(downloads.totalRate)).font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(Night.progress) }
                }.listRowBackground(Night.surface.opacity(0.6))
            }
            if downloads.items.isEmpty && downloads.missing.isEmpty {
                VStack(spacing: 14) {
                    EmptyState(icon: "arrow.down.circle", title: L("Здесь будут ваши загрузки"), text: L("Нажмите ↓ рядом с серией, чтобы смотреть её без интернета — в дороге, в самолёте, где угодно"))
                    Button(L("Найти, что скачать")) { store.tab = 0 }.buttonStyle(PillStyle(primary: true))
                }.frame(maxWidth: .infinity).listRowBackground(Color.clear)
            }
            ForEach(groups, id: \.0.id) { item, list in
                Section {
                    ForEach(list) { d in
                        Button { play(d, in: list) } label: { DownloadRow(d: d) }
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) { Button(role: .destructive) { downloads.remove(d.id) } label: { Label(L("Удалить"), systemImage: "trash") }.tint(.red) }
                            .contextMenu { if downloads.canRetry(d) { Button(L("Повторить"), systemImage: "arrow.clockwise") { downloads.retry(d.id, store: store) } }; Button(L("Удалить"), systemImage: "trash", role: .destructive) { downloads.remove(d.id) } }
                            .listRowBackground(Night.surface.opacity(0.6))
                    }
                } header: {
                    NavigationLink(value: Route.title(item)) {
                        HStack(spacing: 10) {
                            CachedPoster(url: item.posterSmall, fill: true).frame(width: 34, height: 51).clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.system(size: 15, weight: .bold)).foregroundStyle(Night.text).lineLimit(1)
                                Text("\(list.count) \(plural(list.count)) · \(DownloadCenter.size(list.reduce(0) { $0 + max($1.total, $1.bytes) }))").font(.system(size: 12)).foregroundStyle(Night.muted)
                            }
                            Spacer(); Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(Night.muted)
                        }
                    }.textCase(nil)
                }
            }
            Section {
                Picker(L("Качество"), selection: $downloads.quality) { Text(L("Наилучшее")).tag(DownloadCenter.best); Text("1080p").tag(1080); Text("720p").tag(720); Text("480p").tag(480) }
                Toggle(L("Только по Wi‑Fi"), isOn: $downloads.wifiOnly)
                Toggle(L("Удалять просмотренные"), isOn: $downloads.autoDelete)
            } header: { Text(L("Настройки загрузок")).textCase(nil) } footer: {
                Text(L("Занято \(DownloadCenter.size(downloads.usedBytes)) · свободно \(DownloadCenter.size(downloads.freeBytes)). Серии хранятся внутри приложения и удаляются вместе с ним."))
            }.listRowBackground(Night.surface.opacity(0.6))
        }
        .scrollContentBackground(.hidden)
        .navigationTitle(L("Загрузки")).toolbarTitleDisplayMode(.inline)
        // Пометки серий, которых ещё нет или которые устарели (без сети остаются прежние).
        .task { for (item, _) in groups { await Fillers.shared.load(item) } }
        .fullScreenCover(item: $playback, onDismiss: runUpNext) { value in NativePlayerView(playback: value) { done, next in finished(value, done: done, next: next) }.ignoresSafeArea() }
        .onAppear {
            #if DEBUG
            if QA.has("--play-download"), let d = downloads.items.first(where: { $0.state == .done }) { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { play(d, in: [d]) } }
            #endif
        }
    }
    func plural(_ n: Int) -> String { Lang.english ? L(n == 1 ? "серия" : "серии") : n % 10 == 1 && n % 100 != 11 ? L("серия") : (2...4).contains(n % 10) && !(12...14).contains(n % 100) ? L("серии") : L("серий") }
    func play(_ d: DownloadItem, in list: [DownloadItem]) {
        guard d.state == .done else { if downloads.canRetry(d) { downloads.retry(d.id, store: store) }; return }
        let next = list.first { $0.episodeNumber > d.episodeNumber && $0.state == .done }
        playback = downloads.playback(d, hasNext: next != nil, store: store)
    }
    func runUpNext() { guard let f = upNext else { return }; upNext = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: f) }
    func finished(_ value: Playback, done: Bool, next: Bool) {
        // Серию запоминаем до «Удалять просмотренные»: после удаления её уже не найти в списке.
        let current = downloads.items.first(where: { $0.id == value.episodeId })
        if done { store.markDone(value.episodeId); downloads.watched(value.episodeId)
            if let d = current { let item = d.item, n = Int(d.episodeNumber); Task { await ShikiAccount.shared.episodeDone(item, number: n) } } }
        Task { await store.sync() }
        guard next, let current else { return }
        let list = downloads.items.filter { $0.seriesId == current.seriesId && $0.state == .done }.sorted { $0.episodeNumber < $1.episodeNumber }
        if let n = list.first(where: { $0.episodeNumber > current.episodeNumber }) { upNext = { playback = downloads.playback(n, hasNext: list.contains { $0.episodeNumber > n.episodeNumber }, store: store) } }
    }
}
struct DownloadRow: View {
    @EnvironmentObject var store: AnimeStore
    @EnvironmentObject var downloads: DownloadCenter
    @ObservedObject var fillers = Fillers.shared
    let d: DownloadItem
    // Трейлеры и спецвыпуски — без пометок: у них свой номер. У загрузок до 2.3.11 вида нет, их считаем сериями.
    var marks: (tag: String?, rating: Double?) {
        guard d.episodeKind != "preview", d.episodeKind != "special" else { return (nil, nil) }
        let mal = d.item.malId
        return (fillers.tag(mal, d.episodeNumber), fillers.rating(mal, d.episodeNumber))
    }
    // Досмотренная серия выглядит как в списке серий: галочка и приглушённый текст вместо пропавшей полосы.
    var seen: Bool { d.state == .done && store.isDone(d.id) }
    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle().fill(Night.raised).frame(width: 40, height: 40)
                switch d.state {
                case .done: Image(systemName: seen ? "checkmark" : "play.fill").font(.system(size: seen ? 15 : 14, weight: seen ? .bold : .regular)).foregroundStyle(seen ? Night.muted : Night.text)
                case .failed: Image(systemName: "arrow.clockwise").foregroundStyle(Night.danger)
                default: ProgressRing(value: d.progress).frame(width: 26, height: 26)
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(Lang.server(d.episodeTitle)).font(.system(size: 15, weight: .semibold)).foregroundStyle(seen ? Night.muted : Night.text)
                let m = marks
                if m.tag != nil || m.rating != nil { HStack(spacing: 6) { EpisodeMarks(tag: m.tag, rating: m.rating) } }
                Text(status).font(.system(size: 12)).foregroundStyle(d.state == .failed ? Night.danger : Night.muted).lineLimit(1)
                if d.state == .done, store.fraction(d.id) > 0, store.fraction(d.id) < 1 { ProgressLine(value: store.fraction(d.id)).frame(maxWidth: 160) }
            }
            Spacer(minLength: 0)
        }.padding(.vertical, 2)
    }
    var status: String {
        switch d.state {
        case .done: return (seen ? L("Просмотрено · ") : "") + "\(DownloadCenter.label(d.height)) · \(DownloadCenter.size(d.total)) · \(d.translationTitle)"
        case .failed: return (d.error ?? L("Ошибка")) + L(" · нажмите, чтобы повторить")
        default:
            guard d.total > 0 else { return d.state == .queued ? downloads.queueText(d.id) : L("Подготовка…") }
            let rate = downloads.rate(d.id)
            return L("\(Int(d.progress * 100))% · \(DownloadCenter.size(d.bytes)) из \(DownloadCenter.size(d.total))") + (rate > 1024 ? " · \(DownloadCenter.speed(rate))" : "")
        }
    }
}
struct ProgressRing: View {
    let value: Double
    var body: some View { ZStack { Circle().stroke(Night.track, lineWidth: 3); Circle().trim(from: 0, to: max(0.03, value)).stroke(Night.progress, style: StrokeStyle(lineWidth: 3, lineCap: .round)).rotationEffect(.degrees(-90)) } }
}

// MARK: Страница аниме

// Переход между сезонами меняет тайтл на месте, а «Назад» ведёт туда, откуда пришли — как на сайте Anime 365.
struct TitleView: View {
    @State var item: AnimeItem
    var autoResume = false
    var body: some View { DetailView(item: item, autoResume: autoResume) { item = $0 }.id(item.id) }
}
struct DetailView: View {
    @Environment(\.horizontalSizeClass) private var sizeClass
    let item: AnimeItem
    var autoResume = false
    var switchSeason: (AnimeItem) -> Void = { _ in }
    @State var seasons: [Season] = []
    @EnvironmentObject var store: AnimeStore
    @EnvironmentObject var downloads: DownloadCenter
    @State var full: AnimeItem?
    @State var episodes: [Episode] = []
    @State var chooser: Chooser?
    @State var translations: [Translation] = []
    @State var playback: Playback?
    // Следующая серия открывается только после того, как экран прошлой полностью закрылся:
    // раньше скачанная серия стартовала поверх ещё закрывающегося плеера, и он зависал.
    @State var upNext: (() -> Void)?
    @State var busy = true
    @State var status = ""
    @State var login = false
    @State var expanded = false
    @State var started = false
    @State var working = false
    @State var uhd = false
    // Серия, для которой сейчас грузятся переводы или видео: на ней и на главной кнопке — спиннер вместо ▶︎.
    @State var pending: Int?
    @ObservedObject var shiki = Shikimori.shared
    @ObservedObject var fillers = Fillers.shared
    @ObservedObject var imdb = Imdb.shared
    struct Chooser: Identifiable { let episode: Episode; var download = false; var all = false; var id: String { "\(episode.id)-\(download)-\(all)" } }
    var shown: AnimeItem { full ?? item }
    // Описание с Шикимори (короче и без спойлеров на пол-экрана), пока его нет — с Anime 365.
    var summary: String { shiki.text(shown) ?? shown.summary }
    var favorite: Bool { store.favorites.contains(item) }
    var resume: Episode? { store.resumeEpisode(item, in: episodes) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                actions.padding(.horizontal, 18)
                shikiLink.padding(.horizontal, 18)
                ShikiRateRow(item: shown, watched: episodes.filter { store.isDone($0.id) }.count).padding(.horizontal, 18)
                if !status.isEmpty { Text(status).font(.system(size: 13)).foregroundStyle(Night.muted).padding(.horizontal, 18) }
                if !summary.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(summary).font(.system(size: 14)).foregroundStyle(Night.text.opacity(0.9)).lineLimit(expanded ? nil : 3)
                        Button(expanded ? L("Свернуть") : L("Ещё")) { withAnimation { expanded.toggle() } }.font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.muted)
                    }.padding(.horizontal, 18)
                }
                if !shown.genres.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 8) { ForEach(shown.genres) { g in NavigationLink(value: Route.shelf(Shelves.genre(g.id, g.title))) { Chip(title: g.title) }.buttonStyle(.plain) } }.padding(.horizontal, 18) }
                }
                if !seasons.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(L("Сезоны")).font(.system(size: 19, weight: .bold)).foregroundStyle(Night.text).padding(.horizontal, 18)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) { ForEach(seasons) { s in Button { if !s.current { switchSeason(s.item) } } label: { Chip(title: s.label, selected: s.current) }.buttonStyle(.plain).accessibilityLabel(s.item.title) } }.padding(.horizontal, 18)
                        }
                    }
                }
                episodeList
                if let g = shown.genres.first { RemoteShelf(shelf: Shelf(title: L("Похожие"), params: ["genres": shown.genres.prefix(2).map { "\($0.id)" }.joined(separator: ",")]), exclude: item.id).id(g.id) }
            }.padding(.bottom, 24)
        }
        .ignoresSafeArea(edges: .top)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { if episodes.isEmpty { await load() } }
        .task { seasons = await store.seasons(item) }
        .task(id: shown.malId) { shiki.want(shown); await shiki.loadText(shown) }
        .task(id: shown.malId) { do { try await Task.sleep(for: .milliseconds(700)) } catch { return }; await imdb.load(shown.malId); await fillers.load(shown) }
        .sheet(item: $chooser) { c in
            TranslationSheet(episode: c.episode, translations: $translations, remembered: store.rememberedTranslation(item), needsLogin: store.token.isEmpty, status: $status, download: c.download, all: c.all, quality: downloads.quality) { t in
                Task { if c.download { await download(t, c.episode, all: c.all) } else { await play(t, c.episode) } }
            } login: { login = true } close: { chooser = nil }
            .sheet(isPresented: $login) { LoginView() }
        }
        .sheet(isPresented: $login) { LoginView() }
        .fullScreenCover(item: $playback, onDismiss: runUpNext) { value in NativePlayerView(playback: value) { done, wantsNext in finished(value, done: done, next: wantsNext) }.ignoresSafeArea() }
        .overlay(alignment: .bottom) {
            if working && !status.isEmpty && chooser == nil {
                HStack(spacing: 10) { ProgressView().tint(Night.text); Text(status).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text).lineLimit(2) }
                    .padding(.horizontal, 16).padding(.vertical, 12).background(Night.raised.opacity(0.96), in: Capsule()).overlay(Capsule().stroke(Night.stroke))
                    .padding(.bottom, 14).transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: working)
    }
    var header: some View {
        ZStack(alignment: .bottomLeading) {
            // Размытие рисуется шире картинки — обрезаем по шапке, а саму шапку тянем до краёв экрана (вырез сбоку у iPhone Duo).
            BlurredBackdrop(url: shown.posterSmall, radius: 24).frame(height: 330).frame(maxWidth: .infinity).clipped().opacity(0.6).ignoresSafeArea(edges: .horizontal)
            LinearGradient(colors: [Night.bg.opacity(0.2), Night.bg.opacity(0.7), Night.bg], startPoint: .top, endPoint: .bottom).ignoresSafeArea(edges: .horizontal)
            HStack(alignment: .bottom, spacing: 16) {
                CachedPoster(url: shown.poster, fill: true).frame(width: Metrics.regular(sizeClass) ? 170 : 124, height: Metrics.regular(sizeClass) ? 255 : 186).clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Night.stroke)).shadow(color: .black.opacity(0.45), radius: 14, y: 8)
                VStack(alignment: .leading, spacing: 7) {
                    Text(shown.title).font(.system(size: Metrics.regular(sizeClass) ? 30 : 22, weight: .heavy)).foregroundStyle(Night.text).lineLimit(4).minimumScaleFactor(0.8)
                    if !shown.original.isEmpty, shown.original != shown.title { Text(shown.original).font(.system(size: 14)).foregroundStyle(Night.muted).lineLimit(2).textSelection(.enabled) }
                    HStack(spacing: 8) {
                        if let s = shiki.score(shown), s > 0 { ScoreBox(label: "Shikimori", value: s) }
                        if let v = imdb.value(shown.malId) { ScoreBox(label: "IMDb", value: v) }
                        if uhd { UHDBadge() }
                    }
                    Text([shown.kind, shown.year > 0 ? "\(shown.year)" : ""].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(Night.muted)
                    if !shown.season.isEmpty || !episodes.isEmpty { Text([shown.season, episodes.isEmpty ? "" : L("\(Episode.regular(episodes).count) эп.")].filter { !$0.isEmpty }.joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(Night.muted) }
                }
            }.padding(.horizontal, 18)
        }.frame(height: 330)
    }
    // Страница на Шикимори: оценка, отзывы, похожие. Открывается в Safari.
    @ViewBuilder var shikiLink: some View {
        if let url = Shikimori.url(shown) {
            Link(destination: url) {
                HStack(spacing: 8) {
                    Text(L("Открыть на Шикимори")).foregroundStyle(Night.text)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right").foregroundStyle(Night.muted)
                }.font(.system(size: 14, weight: .semibold)).padding(.horizontal, 14).frame(height: 40).background(Night.raised, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Night.stroke))
            }.accessibilityLabel(L("Открыть на Шикимори"))
        }
    }
    // Есть ли 4K: смотрим переводы последней вышедшей серии (новые обычно выходят в лучшем качестве). Ответ кэшируется на сутки.
    func checkUHD() async {
        let key = "uhd-\(item.id)", d = UserDefaults.standard
        if UHD.shared.has(item) { uhd = true }
        if let v = d.array(forKey: key) as? [Double], v.count == 2, Date().timeIntervalSince1970 - v[1] < 86400 { uhd = v[0] > 0 || uhd; if uhd { UHD.shared.set(item.id, true) }; return }
        let reg = Episode.regular(episodes)
        guard let e = episodes.last(where: { reg.contains($0.id) }) ?? episodes.last, let t = try? await store.translations(e, for: item) else { return }
        uhd = t.contains { $0.height >= 2160 } || UHD.shared.has(item)
        d.set([uhd ? 1 : 0, Date().timeIntervalSince1970], forKey: key)
        UHD.shared.set(item.id, uhd)
    }
    var actions: some View {
        VStack(spacing: 10) {
            Button { if let e = resume { start(e) } } label: {
                VStack(spacing: 6) {
                    HStack(spacing: 8) {
                        if pending != nil && pending == resume?.id { ProgressView().tint(Night.onAccent) } else { Image(systemName: "play.fill") }
                        Text(primaryTitle)
                    }.frame(maxWidth: .infinity)
                    if let e = resume, store.fraction(e.id) > 0, store.fraction(e.id) < 1 { ProgressLine(value: store.fraction(e.id)).padding(.horizontal, 30) }
                }
            }.buttonStyle(PillStyle(primary: true)).disabled(resume == nil)
            if let label = rememberedLabel {
                Button { if let e = resume ?? episodes.first { choose(e, pick: true) } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "captions.bubble").foregroundStyle(Night.muted)
                        Text(label).foregroundStyle(Night.text).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(L("Сменить")).foregroundStyle(Night.progress)
                    }.font(.system(size: 14, weight: .semibold)).frame(maxWidth: .infinity)
                }.buttonStyle(PillStyle()).disabled(episodes.isEmpty).accessibilityLabel(L("Перевод: \(label). Сменить"))
            }
            HStack(spacing: 10) {
                Button { store.favorite(item) } label: { Label(favorite ? L("В списке") : L("Мой список"), systemImage: favorite ? "checkmark" : "plus").frame(maxWidth: .infinity) }.buttonStyle(PillStyle())
                Button { downloadAll() } label: { Label(downloadedCount > 0 ? L("Скачано \(downloadedCount)") : L("Скачать все"), systemImage: downloadedCount == episodes.count && !episodes.isEmpty ? "checkmark.circle" : "arrow.down.circle").frame(maxWidth: .infinity) }
                    .buttonStyle(PillStyle()).disabled(episodes.isEmpty)
            }
        }
    }
    // Перевод, выбранный для этого аниме раньше: дальше серии включаются с ним сразу, без листа выбора.
    var rememberedLabel: String? {
        let parts = store.rememberedTranslation(item).split(separator: "|", maxSplits: 1).map(String.init)
        guard let kind = parts.first, !kind.isEmpty else { return nil }
        let group = Translation.groups[kind] ?? (kind.hasPrefix("sub") ? L("Субтитры") : kind.hasPrefix("voice") ? L("Озвучка") : L("Оригинал"))
        let authors = (parts.count > 1 ? parts[1] : "").trimmingCharacters(in: CharacterSet(charactersIn: " -–"))
        return authors.isEmpty || authors == "Original" ? group : "\(group) · \(authors)"
    }
    var downloadedCount: Int { episodes.filter { downloads.item($0.id) != nil }.count }
    var primaryTitle: String {
        guard let e = resume else { return busy ? L("Загрузка серий…") : L("Нет серий") }
        let last = store.lastEpisode(item); if last == 0 || (last != e.id && !store.isDone(last)) { return L("Смотреть · \(e.title)") }
        return store.isDone(e.id) ? L("Пересмотреть · \(e.title)") : L("Продолжить · \(e.title)")
    }
    var episodeList: some View {
        VStack(alignment: .leading, spacing: 8) {
            let regular = Episode.regular(episodes)
            Text(regular.isEmpty ? L("Серии") : L("Серии · \(regular.count)")).font(.system(size: 19, weight: .bold)).foregroundStyle(Night.text)
            if busy && episodes.isEmpty { ProgressView().frame(maxWidth: .infinity).padding() }
            if !busy && episodes.isEmpty { Button(L("Повторить")) { Task { await load() } }.buttonStyle(PillStyle()) }
            // Трейлеры и спецвыпуски — отдельным блоком после серий.
            LazyVStack(alignment: .leading, spacing: 6) { ForEach(episodes) { ep in
                if !regular.isEmpty, !regular.contains(ep.id), ep.id == episodes.first(where: { !regular.contains($0.id) })?.id { Text(L("Трейлеры и спецвыпуски")).font(.system(size: 17, weight: .bold)).foregroundStyle(Night.text).padding(.top, 10) }
                EpisodeRow(ep: ep, current: ep.id == resume?.id && store.lastEpisode(item) != 0, loading: pending == ep.id, tag: regular.contains(ep.id) ? fillers.tag(shown.malId, ep.number) : nil, rating: regular.contains(ep.id) ? fillers.rating(shown.malId, ep.number) : nil, open: { start(ep) }, download: { downloadTapped(ep) }, pick: { choose(ep, pick: true) }) } }
        }.padding(.horizontal, 18)
    }
    func next(after id: Int) -> Episode? { guard let i = episodes.firstIndex(where: { $0.id == id }), i + 1 < episodes.count else { return nil }; return episodes[i + 1] }
    func load() async {
        busy = true
        do {
            let (detailed, list) = try await store.details(item); full = detailed; episodes = list; store.seen(item, count: list.count)
            markAlmostWatched(list)
            status = list.isEmpty ? L("На сайте пока нет серий этого аниме") : ""
        } catch { status = error.localizedDescription }
        busy = false
        Task { await checkUHD() }
        #if DEBUG
        if QA.has("--demo-progress"), episodes.count > 2 { store.markDone(episodes[0].id); UserDefaults.standard.set(episodes[1].id, forKey: "last-\(item.id)"); UserDefaults.standard.set(0.4, forKey: "watch-\(episodes[1].id)") }
        if QA.has("--choose-first"), let first = episodes.first { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { start(first) } }
        if QA.has("--download-first"), let first = episodes.first { DispatchQueue.main.asyncAfter(deadline: .now() + 1) { downloadTapped(first) } }
        #endif
        if autoResume && !started, let e = resume { started = true; start(e, auto: true) }
    }
    // Серия скачана — играем файл сразу, как Netflix; иначе выбираем перевод.
    func start(_ ep: Episode, auto: Bool = false) {
        if let d = downloads.item(ep.id), d.state == .done { playback = downloads.playback(d, hasNext: next(after: ep.id) != nil, store: store); return }
        choose(ep, auto: auto)
    }
    // Перевод уже выбирали для этого аниме — серия включается (или скачивается) с ним сразу. Лист выбора — только
    // в первый раз, когда у серии нет этого перевода, или по кнопке «Сменить» / долгому нажатию на серию.
    func choose(_ ep: Episode, auto: Bool = false, download: Bool = false, all: Bool = false, pick: Bool = false) {
        let remembered = store.rememberedTranslation(item)
        let direct = !pick && (auto || !remembered.isEmpty)
        Task {
            pending = ep.id; defer { pending = nil }
            translations = []; status = direct ? L("\(ep.title) — загрузка переводов…") : ""; working = direct
            if !direct { chooser = Chooser(episode: ep, download: download, all: all) }
            do {
                translations = try await store.translations(ep, for: item)
                status = translations.isEmpty ? L("Нет доступных переводов") : ""
                if direct, !remembered.isEmpty, let t = translations.first(where: { $0.signature == remembered }) {
                    if download { await self.download(t, ep, all: all) } else { await play(t, ep) }
                } else if direct { working = false; chooser = Chooser(episode: ep, download: download, all: all) }
            } catch { status = error.localizedDescription }
            working = false
        }
    }
    func play(_ t: Translation, _ ep: Episode) async {
        guard !store.token.isEmpty else { login = true; return }
        status = L("Подготовка видео и субтитров…"); working = true; pending = ep.id
        defer { working = false; pending = nil }
        do {
            var value = try await store.playback(t, ep, item); value.hasNext = next(after: ep.id) != nil
            if episodes.count > 1 { value.episodes = episodes.map { EpisodeChoice(id: $0.id, title: $0.title, done: store.isDone($0.id)) } }
            status = ""
            if chooser != nil { chooser = nil; try? await Task.sleep(for: .milliseconds(400)) }
            playback = value
        } catch { status = error.localizedDescription }
    }
    // Серии, досмотренные до титров по старому правилу (≥ 90%), но не засчитанные, — засчитываем.
    func markAlmostWatched(_ list: [Episode]) {
        let almost = list.filter { !store.isDone($0.id) && UserDefaults.standard.double(forKey: "watch-\($0.id)") >= 0.9 }
        for e in almost { store.markDone(e.id) }
        if let top = almost.map({ Int($0.number) }).max() { let it = shown; Task { await ShikiAccount.shared.episodeDone(it, number: top); await store.sync() } }
    }
    func finished(_ value: Playback, done: Bool, next wantsNext: Bool) {
        if done { store.markDone(value.episodeId); downloads.watched(value.episodeId)
            if let ep = episodes.first(where: { $0.id == value.episodeId }) { let item = shown; Task { await ShikiAccount.shared.episodeDone(item, number: Int(ep.number)) } } }
        Task { await store.sync() }
        if let id = PlayerController.picked { PlayerController.picked = nil; if let ep = episodes.first(where: { $0.id == id }) { upNext = { start(ep, auto: true) } }; return }
        guard wantsNext, let ep = next(after: value.episodeId) else { return }
        upNext = { start(ep, auto: true) }
    }
    func runUpNext() { guard let f = upNext else { return }; upNext = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: f) }
    // MARK: Загрузки
    func downloadTapped(_ ep: Episode) {
        if let d = downloads.item(ep.id) { if downloads.canRetry(d) { downloads.retry(ep.id, store: store) }; return }
        choose(ep, download: true)
    }
    func downloadAll() {
        guard let first = episodes.first(where: { downloads.item($0.id) == nil }) else { return }
        choose(first, download: true, all: true)
    }
    func download(_ t: Translation, _ ep: Episode, all: Bool) async {
        var needsLogin = store.token.isEmpty
        #if DEBUG
        if QA.value("--qa-download-url") != nil { needsLogin = false }
        #endif
        guard !needsLogin else { login = true; return }
        chooser = nil; working = true; pending = ep.id
        defer { working = false; pending = nil }
        do {
            status = L("Ставлю в очередь: \(ep.title)…")
            try await downloads.enqueue(t, ep, item, store: store)
            if all {
                // Остальные серии — тем же переводом (у каждой серии свои id переводов, совпадают команда и тип).
                let rest = episodes.filter { downloads.item($0.id) == nil }
                for (n, e) in rest.enumerated() {
                    status = L("Ставлю в очередь: \(n + 1) из \(rest.count)…")
                    guard let list = try? await store.translations(e, for: item), let match = list.first(where: { $0.signature == t.signature }) ?? list.first(where: { $0.kind == t.kind }) else { continue }
                    try? await downloads.enqueue(match, e, item, store: store)
                }
            }
            status = L("Загрузка идёт — следите во вкладке «Загрузки»")
        } catch { status = error.localizedDescription }
    }
}
// Метка «Филлер»/«Рекап» и оценка серии с MyAnimeList — в списке серий и в загрузках.
struct EpisodeMarks: View {
    let tag: String?
    let rating: Double?
    var body: some View {
        if let tag { Text(tag).font(.system(size: 11, weight: .bold)).foregroundStyle(tag == L("Филлер") ? Color(red: 1, green: 0.77, blue: 0.42) : Color(red: 0.67, green: 0.73, blue: 1)).padding(.horizontal, 6).padding(.vertical, 1).background((tag == L("Филлер") ? Color(red: 1, green: 0.72, blue: 0.3) : Color(red: 0.59, green: 0.67, blue: 1)).opacity(0.16), in: RoundedRectangle(cornerRadius: 6)) }
        if let rating { Text("★ " + ScoreChip.text(rating)).font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(ScoreChip.color(rating)).accessibilityLabel(L("Оценка серии ") + ScoreChip.text(rating)) }
    }
}
struct EpisodeRow: View {
    @EnvironmentObject var store: AnimeStore
    @EnvironmentObject var downloads: DownloadCenter
    let ep: Episode
    let current: Bool
    var loading = false
    // «Филлер» или «Рекап» с MyAnimeList.
    var tag: String? = nil
    // Оценка серии на MyAnimeList (по десятибалльной).
    var rating: Double? = nil
    let open: () -> Void
    let download: () -> Void
    var pick: (() -> Void)? = nil
    var body: some View {
        let done = store.isDone(ep.id), f = store.fraction(ep.id), d = downloads.item(ep.id)
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10).fill(current ? Night.accent : Night.raised).frame(width: 44, height: 44)
                        if loading { ProgressView().tint(current ? Night.onAccent : Night.text) }
                        else if done && !current { Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(Night.muted) }
                        else { Image(systemName: "play.fill").font(.system(size: 14)).foregroundStyle(current ? Night.onAccent : Night.text) }
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(ep.title).font(.system(size: 15, weight: .semibold)).foregroundStyle(done && !current ? Night.muted : Night.text).lineLimit(1)
                        HStack(spacing: 6) {
                            EpisodeMarks(tag: tag, rating: rating)
                            Text(caption(done: done, d: d)).font(.system(size: 12)).foregroundStyle(current ? Night.progress : Night.muted).lineLimit(1)
                        }
                        if f > 0 && f < 1 { ProgressLine(value: f).frame(maxWidth: 180) }
                    }
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            .contextMenu { if let pick { Button(L("Выбрать перевод"), systemImage: "captions.bubble", action: pick) } }
            Button(action: download) {
                Group {
                    switch d?.state {
                    case .done?: Image(systemName: "checkmark.circle.fill").foregroundStyle(Night.progress)
                    case .failed?: Image(systemName: "exclamationmark.arrow.circlepath").foregroundStyle(Night.danger)
                    case .running?, .queued?: ProgressRing(value: d?.progress ?? 0).frame(width: 22, height: 22)
                    case nil: Image(systemName: "arrow.down.circle").foregroundStyle(Night.text)
                    }
                }.font(.system(size: 22)).frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(d == nil ? L("Скачать \(ep.title)") : d?.state == .done ? L("Скачано") : L("Загрузка"))
            .contextMenu { if d != nil { Button(L("Удалить загрузку"), systemImage: "trash", role: .destructive) { downloads.remove(ep.id) } } }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(current ? Night.surface : Night.surface.opacity(0.45), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(current ? Night.accent.opacity(0.35) : Night.stroke))
    }
    func caption(done: Bool, d: DownloadItem?) -> String {
        var parts: [String] = []
        if current { parts.append(L("Продолжить")) } else if done { parts.append(L("Просмотрено")) }
        if let date = ep.uploaded { parts.append(EpisodeRow.date.string(from: date)) }
        if d?.state == .done { parts.append(L("на устройстве")) }
        return parts.joined(separator: " · ")
    }
    static let date: DateFormatter = { let f = DateFormatter(); f.locale = Lang.locale; f.dateFormat = "d MMM yyyy"; return f }()
}
struct TranslationSheet: View {
    let episode: Episode; @Binding var translations: [Translation]; let remembered: String; let needsLogin: Bool; @Binding var status: String
    var download = false; var all = false; var quality = 720
    @State var showOthers = false
    @State var picked: Int?
    let pick: (Translation) -> Void; let login: () -> Void; let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(download ? (all ? L("Скачать все серии") : L("Скачать · \(episode.title)")) : episode.title).font(.system(size: 20, weight: .bold)).foregroundStyle(Night.text)
                    Text(download ? L("Выберите перевод · ") + (quality >= DownloadCenter.best ? L("наилучшее качество") : L("качество до \(quality)p")) : L("Выберите перевод")).font(.system(size: 13)).foregroundStyle(Night.muted)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).frame(width: 36, height: 36).background(Night.raised, in: Circle()) }.foregroundStyle(Night.text).accessibilityLabel(L("Закрыть"))
            }
            if needsLogin { Button(L("Войти в Anime 365"), action: login).buttonStyle(PillStyle(primary: true)) }
            if translations.isEmpty { Text(status.isEmpty ? L("Загрузка переводов…") : status).font(.system(size: 14)).foregroundStyle(Night.muted); ProgressView().frame(maxWidth: .infinity).padding() }
            else if picked != nil, !status.isEmpty { Text(status).font(.system(size: 13)).foregroundStyle(Night.muted).lineLimit(2) }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(groups.filter { $0.1.first?.main ?? false || $0.1.contains { $0.signature == remembered } }, id: \.0) { title, list in section(title, list) }
                    let others = groups.filter { !($0.1.first?.main ?? false) && !$0.1.contains { $0.signature == remembered } }
                    if !others.isEmpty {
                        Button { withAnimation { showOthers.toggle() } } label: {
                            HStack { Text(L("Другие языки · \(others.reduce(0) { $0 + $1.1.count })")); Spacer(); Image(systemName: showOthers ? "chevron.up" : "chevron.down") }
                                .font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.muted).padding(.top, 10)
                        }.buttonStyle(.plain)
                        if showOthers { ForEach(others, id: \.0) { title, list in section(title, list) } }
                    }
                }
            }
        }.padding(18).background(NightBackground()).presentationDetents([.medium, .large])
        // Не получилось (ошибка сети, нет видео) — снимаем спиннер, можно выбрать другой перевод.
        .onChange(of: status) { _, v in if picked != nil, !v.isEmpty, !v.hasPrefix(L("Подготовка")), !v.hasPrefix(L("Ставлю")) { picked = nil } }
        .task(id: translations.count) {
            #if DEBUG
            if QA.has("--pick-first"), let t = translations.first { pick(t) }
            #endif
        }
    }
    @ViewBuilder func section(_ title: String, _ list: [Translation]) -> some View {
        Text(title).font(.system(size: 13, weight: .bold)).foregroundStyle(Night.muted).padding(.top, 6)
        ForEach(list) { t in
            Button { guard picked == nil else { return }; picked = t.id; pick(t) } label: {
                HStack {
                    if picked == t.id { ProgressView().tint(Night.text) }
                    Text(t.name.isEmpty ? (t.kind == "raw" ? L("Японская дорожка без перевода") : L("Без названия")) : t.name).multilineTextAlignment(.leading).lineLimit(2)
                    Spacer()
                    if t.bd { Text("BD").font(.system(size: 11, weight: .heavy)).foregroundStyle(Night.onAccent).padding(.horizontal, 5).padding(.vertical, 2).background(Night.progress, in: RoundedRectangle(cornerRadius: 4)).accessibilityLabel("Blu-ray") }
                    if t.height >= 2160 { UHDBadge() }
                    if picked == nil, t.signature == remembered { Image(systemName: "star.fill").foregroundStyle(Night.fresh).accessibilityLabel(L("Вы смотрели с этим переводом")) }
                }.padding(.vertical, 6).frame(maxWidth: .infinity, alignment: .leading)
            }.buttonStyle(PillStyle())
        }
    }
    var groups: [(String, [Translation])] {
        // Порядок разделов — как в списке после очистки: запомненный перевод, русские субтитры, озвучка, оригинал, остальное.
        var order: [String] = []; for t in translations where !order.contains(t.group) { order.append(t.group) }
        let g = Dictionary(grouping: translations, by: \.group)
        var out = order.compactMap { k in g[k].map { (k, $0) } }
        if let i = out.firstIndex(where: { $0.1.contains { $0.signature == remembered } }), i > 0 { out.insert(out.remove(at: i), at: 0) }
        return out
    }
}
