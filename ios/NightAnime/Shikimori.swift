import Foundation
import SwiftUI
import AuthenticationServices

// Оценки и ссылки Шикимори. id на Шикимори совпадает с id MyAnimeList, а его Anime 365 отдаёт в myAnimeListId.
// Карточки просят оценку при показе; запросы собираются пачками до 50 id (лимит Шикимори ~5 в секунду),
// результат кэшируется на 3 дня, чтобы главная открывалась без сети к Шикимори.
@MainActor final class Shikimori: ObservableObject {
    static let shared = Shikimori()
    static let site = "https://shikimori.io"
    @Published private(set) var scores: [Int: Double] = [:]
    private var stamps: [Int: Double] = [:]
    // Сколько серий вышло у онгоинга, как на Шикимори: «3 / 12», а если всего неизвестно — «1180 / ?».
    struct Aired { let out: Int, total: Int, ongoing: Bool; var text: String? { ongoing && out > 0 ? "\(out) / \(total > 0 ? "\(total)" : "?")" : nil } }
    @Published private(set) var airedInfo: [Int: Aired] = [:]
    func aired(_ item: AnimeItem) -> String? { item.malId > 0 ? airedInfo[item.malId]?.text : nil }
    // Запись старого вида (без серий) и онгоинг старше 6 часов переспрашиваем: серии выходят чаще, чем меняется оценка.
    private func current(_ id: Int) -> Bool {
        guard scores[id] != nil, let a = airedInfo[id] else { return false }
        return !a.ongoing || Date().timeIntervalSince1970 - (stamps[id] ?? 0) < 6 * 3600
    }
    private var queue = Set<Int>(), asked = Set<Int>()
    private var running = false
    private static let ttl: Double = 3 * 24 * 3600

    init() {
        if let d = UserDefaults.standard.dictionary(forKey: "shiki-scores") as? [String: [Double]] {
            let now = Date().timeIntervalSince1970
            for (k, v) in d { if let id = Int(k), v.count >= 2, now - v[1] < Self.ttl { scores[id] = v[0]; stamps[id] = v[1]; if v.count >= 5 { airedInfo[id] = Aired(out: Int(v[2]), total: Int(v[3]), ongoing: v[4] > 0) } } }
        }
    }

    func score(_ item: AnimeItem) -> Double? { item.malId > 0 ? scores[item.malId] : nil }
    func want(_ item: AnimeItem) {
        let id = item.malId
        guard id > 0, !current(id), !asked.contains(id) else { return }
        #if DEBUG
        if QA.has("--fixtures") { return }
        #endif
        asked.insert(id); queue.insert(id)
        if !running { running = true; Task { await drain() } }
    }
    private func drain() async {
        try? await Task.sleep(for: .milliseconds(400))
        while !queue.isEmpty {
            let ids = Array(queue.prefix(50)); queue.subtract(ids)
            await fetch(ids)
            try? await Task.sleep(for: .milliseconds(400))
        }
        running = false
        save()
    }
    private func fetch(_ ids: [Int]) async {
        guard var c = URLComponents(string: Self.site + "/api/animes") else { return }
        c.queryItems = [URLQueryItem(name: "ids", value: ids.map(String.init).joined(separator: ",")), URLQueryItem(name: "limit", value: "50")]
        guard let url = c.url else { return }
        var r = URLRequest(url: url, timeoutInterval: 15)
        r.setValue("Yoru/2.3 (iOS)", forHTTPHeaderField: "User-Agent")
        guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let a = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            asked.subtract(ids); return   // попробуем при следующем показе
        }
        let now = Date().timeIntervalSince1970
        var got: [Int: Double] = [:], eps: [Int: Aired] = [:]
        for o in a {
            guard let id = (o["id"] as? NSNumber)?.intValue else { continue }
            let s = (o["score"] as? String).flatMap(Double.init) ?? (o["score"] as? NSNumber)?.doubleValue ?? 0
            got[id] = s
            eps[id] = Aired(out: (o["episodes_aired"] as? NSNumber)?.intValue ?? 0, total: (o["episodes"] as? NSNumber)?.intValue ?? 0, ongoing: o["status"] as? String == "ongoing")
        }
        // Нет у Шикимори — запоминаем 0, чтобы не спрашивать снова и показывать оценку MAL.
        for id in ids { stamps[id] = now; if got[id] == nil { got[id] = 0 }; if eps[id] == nil { eps[id] = Aired(out: 0, total: 0, ongoing: false) } }
        asked.subtract(ids)
        scores.merge(got) { $1 }; airedInfo.merge(eps) { $1 }
    }
    private func save() {
        var d: [String: [Double]] = [:]
        for (id, s) in scores { d["\(id)"] = [s, stamps[id] ?? 0] + (airedInfo[id].map { [Double($0.out), Double($0.total), $0.ongoing ? 1 : 0] } ?? []) }
        UserDefaults.standard.set(d, forKey: "shiki-scores")
    }

    // Ссылка Шикимори, вставленная в поиск: shikimori.one/animes/z52991-sousou-no-frieren, /mangas/2-berserk, /ranobe/….
    enum Link: Equatable { case anime(Int), manga(Int) }
    static func link(_ text: String) -> Link? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: t.contains("://") ? t : "https://" + t), let host = u.host?.lowercased(), host.contains("shikimori") else { return nil }
        let parts = u.path.split(separator: "/").map(String.init)
        guard parts.count >= 2, let id = Int(parts[1].drop { !$0.isNumber }.prefix { $0.isNumber }), id > 0 else { return nil }
        switch parts[0] { case "animes": return .anime(id); case "mangas", "ranobe": return .manga(id); default: return nil }
    }
    // Аниме: та же запись на Anime 365 по id MyAnimeList. Манга: название с Шикимори → поиск на MangaLib, затем Com-X.
    enum Found { case anime(AnimeItem), manga(MangaItem), title(String) }
    static func resolve(_ link: Link, store: AnimeStore) async throws -> Found? {
        switch link {
        case .anime(let id):
            if let item = try await store.shelf(["myAnimeListId": "\(id)"], limit: 1).first { return .anime(item) }
            return try await info("animes", id).map { .title($0.ru.isEmpty ? $0.en : $0.ru) }
        case .manga(let id):
            var names: (ru: String, en: String)? = try await info("mangas", id)
            if names == nil { names = try await info("ranobe", id) }
            guard let n = names else { return nil }
            // Поиск возвращает похожие тайтлы первыми («Памятник Берсерку»), поэтому ищем точное совпадение названия.
            let norm = { (s: String) in s.lowercased().filter { $0.isLetter || $0.isNumber } }
            let wanted = Set([n.ru, n.en].map(norm).filter { !$0.isEmpty })
            var fallback: MangaItem?
            for q in [n.ru, n.en] where !q.isEmpty {
                for src in MangaSource.allCases {
                    guard let list = try? await MangaAPI.search(src, q, page: 1).0 else { continue }
                    if let m = list.first(where: { wanted.contains(norm($0.title)) || wanted.contains(norm($0.subtitle)) }) { return .manga(m) }
                    if fallback == nil { fallback = list.first }
                }
            }
            if let m = fallback { return .manga(m) }
            return .title(n.ru.isEmpty ? n.en : n.ru)
        }
    }
    private static func info(_ kind: String, _ id: Int) async throws -> (ru: String, en: String)? {
        guard let url = URL(string: site + "/api/\(kind)/\(id)") else { return nil }
        var r = URLRequest(url: url, timeoutInterval: 15); r.setValue("Yoru/2.3 (iOS)", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let o = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return (o["russian"] as? String ?? "", o["name"] as? String ?? "")
    }

    // Описание с Шикимори — короче и аккуратнее, чем у Anime 365. Разметку [character=…]Имя[/character] убираем.
    @Published private(set) var texts: [Int: String] = [:]
    func text(_ item: AnimeItem) -> String? { texts[item.malId].flatMap { $0.isEmpty ? nil : $0 } }
    func loadText(_ item: AnimeItem) async {
        let id = item.malId
        guard id > 0, texts[id] == nil else { return }
        #if DEBUG
        if QA.has("--fixtures") { return }
        #endif
        let key = "shiki-text-\(id)", d = UserDefaults.standard
        if let v = d.array(forKey: key), v.count == 2, let t = v[0] as? String, let at = v[1] as? Double, Date().timeIntervalSince1970 - at < 7 * 86400 { texts[id] = t; return }
        guard let o = try? await Self.json("/api/animes/\(id)") as? [String: Any] else { return }
        let raw = o["description"] as? String ?? ""
        let t = raw.replacingOccurrences(of: "\\[[^\\]]*\\]", with: "", options: .regularExpression).replacingOccurrences(of: "\r", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
        texts[id] = t
        if let s = (o["score"] as? String).flatMap(Double.init), s > 0 { scores[id] = s; stamps[id] = Date().timeIntervalSince1970; airedInfo[id] = Aired(out: (o["episodes_aired"] as? NSNumber)?.intValue ?? 0, total: (o["episodes"] as? NSNumber)?.intValue ?? 0, ongoing: o["status"] as? String == "ongoing") }
        d.set([t, Date().timeIntervalSince1970], forKey: key)
    }

    // Оценка манги и комиксов: ищем тайтл на Шикимори по названию (точное совпадение русского или оригинального).
    // Результат на неделю: [id Шикимори, оценка, время]; 0 — на Шикимори такого нет.
    @Published private(set) var manga: [String: [Double]] = UserDefaults.standard.dictionary(forKey: "shiki-manga") as? [String: [Double]] ?? [:]
    func mangaScore(_ m: MangaItem) -> (id: Int, score: Double)? {
        guard let v = manga[m.id], v.count == 3, v[0] > 0 else { return nil }
        return (Int(v[0]), v[1])
    }
    // Ищем мангу на Шикимори по точному совпадению названия. «Не нашлось» помним только для этого же названия
    // (страница сперва открывается с заглушкой), а сетевые ошибки не кэшируем вовсе.
    func loadManga(_ m: MangaItem) async {
        let sig = Self.norm(m.title) + "|" + Self.norm(m.subtitle)
        if let v = manga[m.id], v.count == 3, Date().timeIntervalSince1970 - v[2] < 7 * 86400, v[0] > 0 || UserDefaults.standard.string(forKey: "shiki-manga-miss-\(m.id)") == sig { return }
        #if DEBUG
        if QA.has("--fixtures") { return }
        #endif
        let wanted = Set([m.title, m.subtitle].map(Self.norm).filter { !$0.isEmpty })
        guard !wanted.isEmpty else { return }
        var found: [String: Any]?, failed = false
        for q in [m.title, m.subtitle] where !q.isEmpty && found == nil {
            for kind in ["mangas", "ranobe"] where found == nil {
                var c = URLComponents(); c.queryItems = [URLQueryItem(name: "search", value: q), URLQueryItem(name: "limit", value: "8")]
                guard let a = try? await Self.json("/api/\(kind)?" + (c.percentEncodedQuery ?? "")) as? [[String: Any]] else { failed = true; continue }
                if let hit = a.first(where: { wanted.contains(Self.norm($0["russian"] as? String ?? "")) || wanted.contains(Self.norm($0["name"] as? String ?? "")) }) {
                    found = hit; UserDefaults.standard.set(kind, forKey: "shiki-manga-kind-\(m.id)")
                }
            }
        }
        if Task.isCancelled || (found == nil && failed) { return }
        let id = (found?["id"] as? NSNumber)?.doubleValue ?? 0
        let score = (found?["score"] as? String).flatMap(Double.init) ?? 0
        manga[m.id] = [id, score, Date().timeIntervalSince1970]
        UserDefaults.standard.set(sig, forKey: "shiki-manga-miss-\(m.id)")
        UserDefaults.standard.set(manga, forKey: "shiki-manga")
    }
    static func mangaURL(_ m: MangaItem) -> URL? {
        guard let s = shared.mangaScore(m) else { return nil }
        return URL(string: site + "/" + (UserDefaults.standard.string(forKey: "shiki-manga-kind-\(m.id)") ?? "mangas") + "/\(s.id)")
    }
    nonisolated static func norm(_ s: String) -> String { s.lowercased().filter { $0.isLetter || $0.isNumber } }
    static func json(_ path: String) async throws -> Any {
        guard let url = URL(string: site + path) else { throw URLError(.badURL) }
        var r = URLRequest(url: url, timeoutInterval: 15); r.setValue("Yoru/2.3 (iOS)", forHTTPHeaderField: "User-Agent")
        // Шикимори пускает ~5 запросов в секунду: на 429 ждём и пробуем ещё раз.
        for attempt in 0..<3 {
            let (data, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 && attempt < 2 { try await Task.sleep(for: .milliseconds(700 * (attempt + 1))); continue }
            guard code == 200 else { throw URLError(.badServerResponse) }
            return try JSONSerialization.jsonObject(with: data)
        }
        throw URLError(.badServerResponse)
    }

    static func url(_ item: AnimeItem) -> URL? { item.malId > 0 ? URL(string: site + "/animes/\(item.malId)") : search(item.title) }
    static func search(_ q: String) -> URL? {
        var c = URLComponents(string: site + "/animes"); c?.queryItems = [URLQueryItem(name: "search", value: q)]; return c?.url
    }
}

// Есть ли у аниме 4K: последние переводы сериала (новые серии обычно выходят в лучшем качестве).
// Карточки спрашивают при показе, не больше трёх запросов сразу; ответ хранится двое суток.
@MainActor final class UHD: ObservableObject {
    static let shared = UHD()
    @Published private(set) var known: [Int: Bool] = [:]
    private var stamps: [Int: Double] = [:]
    private var queue: [Int] = [], asked = Set<Int>(), running = 0
    private static let ttl: Double = 2 * 24 * 3600
    init() {
        let now = Date().timeIntervalSince1970
        for (k, v) in UserDefaults.standard.dictionary(forKey: "uhd-cache2") as? [String: [Double]] ?? [:] {
            if let id = Int(k), v.count == 2, now - v[1] < Self.ttl { known[id] = v[0] > 0; stamps[id] = v[1] }
        }
    }
    func has(_ item: AnimeItem) -> Bool { known[item.id] == true }
    func set(_ id: Int, _ value: Bool) { known[id] = value; stamps[id] = Date().timeIntervalSince1970; save() }
    func want(_ item: AnimeItem, store: AnimeStore) {
        let id = item.id
        guard id > 0, known[id] == nil, !asked.contains(id) else { return }
        #if DEBUG
        if QA.has("--fixtures") { return }
        #endif
        asked.insert(id); queue.append(id); pump(store)
    }
    private func pump(_ store: AnimeStore) {
        while running < 3, !queue.isEmpty {
            let id = queue.removeFirst(); running += 1
            Task {
                if let a = try? await store.request("translations", ["seriesId": "\(id)", "isActive": "1", "limit": "1000", "fields": "height"]) as? [[String: Any]] {
                    known[id] = a.contains { (($0["height"] as? NSNumber)?.intValue ?? 0) >= 2160 }; stamps[id] = Date().timeIntervalSince1970
                } else { asked.remove(id) }
                running -= 1
                if queue.isEmpty && running == 0 { save() } else { pump(store) }
            }
        }
    }
    private func save() {
        var d: [String: [Double]] = [:]
        for (id, v) in known { d["\(id)"] = [v ? 1 : 0, stamps[id] ?? 0] }
        UserDefaults.standard.set(d, forKey: "uhd-cache2")
    }
}

// MARK: Аккаунт Шикимори
// Вход через OAuth (ключи приложения — из Info.plist, их подставляет generate-project.py из локального файла).
// Токены лежат в связке ключей. Оценка и прогресс уходят в список пользователя: «смотрю» или «просмотрено».
// Список оценённого и просмотренного подтягивается в «Моё».
struct ShikiRate: Identifiable, Codable, Equatable {
    var id: Int            // id записи user_rate
    var malId: Int
    var title: String
    var subtitle: String
    var poster: String
    var kind: String
    var total: Int
    var score: Int
    var status: String
    var episodes: Int
    var siteScore: Double
    var updated: String
    static let statuses: [(String, String)] = [("watching", L("Смотрю")), ("rewatching", L("Пересматриваю")), ("completed", L("Просмотрено")), ("planned", L("Запланировано")), ("on_hold", L("Отложено")), ("dropped", L("Брошено"))]
    static func statusTitle(_ s: String) -> String { statuses.first { $0.0 == s }?.1 ?? s }
    init?(_ o: [String: Any]) {
        guard let id = (o["id"] as? NSNumber)?.intValue, let a = o["anime"] as? [String: Any], let mal = (a["id"] as? NSNumber)?.intValue else { return nil }
        self.id = id; malId = mal
        title = (a["russian"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? a["name"] as? String ?? ""
        subtitle = a["name"] as? String ?? ""
        let img = (a["image"] as? [String: Any])?["original"] as? String ?? ""
        poster = img.isEmpty ? "" : (img.hasPrefix("http") ? img : Shikimori.site + img)
        kind = a["kind"] as? String ?? ""
        total = (a["episodes"] as? NSNumber)?.intValue ?? 0
        score = (o["score"] as? NSNumber)?.intValue ?? 0
        status = o["status"] as? String ?? ""
        episodes = (o["episodes"] as? NSNumber)?.intValue ?? 0
        siteScore = (a["score"] as? String).flatMap(Double.init) ?? 0
        updated = o["updated_at"] as? String ?? ""
    }
}

@MainActor final class ShikiAccount: ObservableObject {
    static let shared = ShikiAccount()
    static let redirect = "yoru://shikimori"
    static let agent = "Yoru/2.3 (iOS)"
    private static let vault = "com.resvvt.nightanime.shikimori"
    @Published private(set) var nickname = UserDefaults.standard.string(forKey: "shiki-nick") ?? ""
    @Published private(set) var userId = UserDefaults.standard.integer(forKey: "shiki-user")
    @Published private(set) var rates: [Int: ShikiRate] = [:]     // по malId
    @Published private(set) var loading = false
    @Published var message = ""
    private var tokens: [String: Any] = [:]

    // Ключи приложения Шикимори: из сборки (shikimori.local.json) или введённые один раз на экране «Подключить Шикимори».
    @Published private(set) var appKeys: [String: String] = [:]
    var clientId: String { let v = Self.info("ShikimoriClientId"); return v.isEmpty ? appKeys["id"] ?? "" : v }
    var clientSecret: String { let v = Self.info("ShikimoriClientSecret"); return v.isEmpty ? appKeys["secret"] ?? "" : v }
    var configured: Bool { !clientId.isEmpty && !clientSecret.isEmpty }
    var builtIn: Bool { !Self.info("ShikimoriClientId").isEmpty && !Self.info("ShikimoriClientSecret").isEmpty }
    func setAppKeys(id: String, secret: String) {
        appKeys = ["id": id, "secret": secret]
        Self.saveKeychain(try? JSONSerialization.data(withJSONObject: appKeys), account: "app")
    }
    var signedIn: Bool { userId > 0 && tokens["access_token"] is String }
    private static func info(_ k: String) -> String { let v = Bundle.main.object(forInfoDictionaryKey: k) as? String ?? ""; return v.hasPrefix("$(") ? "" : v }

    init() {
        if let d = Self.keychain(), let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] { tokens = o }
        if let d = Self.keychain(account: "app"), let o = try? JSONSerialization.jsonObject(with: d) as? [String: String] { appKeys = o }
        if let d = UserDefaults.standard.data(forKey: "shiki-rates"), let list = try? JSONDecoder().decode([ShikiRate].self, from: d) {
            rates = Dictionary(list.map { ($0.malId, $0) }, uniquingKeysWith: { a, _ in a })
        }
        #if DEBUG
        // Демо для проверки вида без ключей приложения: запись в сеть не пройдёт, но экраны видны.
        if QA.has("--shiki-demo") {
            userId = 1; nickname = "demo"; tokens = ["access_token": "demo", "expires_at": 9e12]
            let a: [[String: Any]] = [["id": 1, "score": 10, "status": "completed", "episodes": 28, "updated_at": "2026-11-10", "anime": ["id": 52991, "russian": L("Провожающая в последний путь Фрирен"), "name": "Sousou no Frieren", "kind": "tv", "episodes": 28, "score": "9.25", "image": ["original": "/system/animes/original/52991.jpg"]]],
                                      ["id": 2, "score": 0, "status": "watching", "episodes": 3, "updated_at": "2026-11-15", "anime": ["id": 59978, "russian": L("Провожающая в последний путь Фрирен 2"), "name": "Sousou no Frieren 2nd Season", "kind": "tv", "episodes": 10, "score": "8.9", "image": ["original": "/system/animes/original/59978.jpg"]]],
                                      ["id": 3, "score": 9, "status": "completed", "episodes": 64, "updated_at": "2026-10-01", "anime": ["id": 5114, "russian": L("Стальной алхимик: Братство"), "name": "Fullmetal Alchemist: Brotherhood", "kind": "tv", "episodes": 64, "score": "9.1", "image": ["original": "/system/animes/original/5114.jpg"]]],
                                      ["id": 4, "score": 0, "status": "planned", "episodes": 0, "updated_at": "2026-09-01", "anime": ["id": 30001, "russian": L("Запланировано"), "name": "Planned", "kind": "tv", "episodes": 12, "score": "7.5", "image": ["original": ""]]],
                                      ["id": 5, "score": 0, "status": "on_hold", "episodes": 4, "updated_at": "2026-09-02", "anime": ["id": 30002, "russian": L("Отложено"), "name": "On hold", "kind": "tv", "episodes": 12, "score": "7.5", "image": ["original": ""]]],
                                      ["id": 6, "score": 0, "status": "dropped", "episodes": 2, "updated_at": "2026-09-03", "anime": ["id": 30003, "russian": L("Брошено"), "name": "Dropped", "kind": "tv", "episodes": 12, "score": "7.5", "image": ["original": ""]]]]
            rates = Dictionary(a.compactMap(ShikiRate.init).map { ($0.malId, $0) }, uniquingKeysWith: { a, _ in a })
        }
        #endif
    }
    var authorizeURL: URL? {
        var c = URLComponents(string: Shikimori.site + "/oauth/authorize")
        c?.queryItems = [URLQueryItem(name: "client_id", value: clientId), URLQueryItem(name: "redirect_uri", value: Self.redirect),
                         URLQueryItem(name: "response_type", value: "code"), URLQueryItem(name: "scope", value: "user_rates")]
        return c?.url
    }
    // Вызывается с адресом, на который Шикимори вернул после входа: yoru://shikimori?code=…
    func finish(_ callback: URL) async throws {
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw APIError(message: L("Шикимори не вернул код входа"))
        }
        try await token(["grant_type": "authorization_code", "code": code, "redirect_uri": Self.redirect])
        let me = try await call("GET", "/api/users/whoami") as? [String: Any]
        guard let id = (me?["id"] as? NSNumber)?.intValue else { throw APIError(message: L("Не удалось узнать пользователя Шикимори")) }
        userId = id; nickname = me?["nickname"] as? String ?? ""
        UserDefaults.standard.set(id, forKey: "shiki-user"); UserDefaults.standard.set(nickname, forKey: "shiki-nick")
        YoruAccount.shared.vaultChanged("shikimori")
        await refresh()
    }
    func signOut() {
        tokens = [:]; Self.saveKeychain(nil); userId = 0; nickname = ""; rates = [:]
        for k in ["shiki-user", "shiki-nick", "shiki-rates"] { UserDefaults.standard.removeObject(forKey: k) }
    }
    // Вход для аккаунта Yoru (общий формат с Mac и Android): ключи приложения и токены, шифруются паролем Yoru.
    func vaultPayload() -> Data? {
        guard signedIn, let access = tokens["access_token"] as? String else { return nil }
        let o: [String: Any] = ["id": clientId, "secret": clientSecret, "access": access, "refresh": tokens["refresh_token"] as? String ?? "",
                                "expires": Int64(((tokens["expires_at"] as? NSNumber)?.doubleValue ?? 0) * 1000), "userId": userId, "nickname": nickname]
        return try? JSONSerialization.data(withJSONObject: o)
    }
    // Вход пришёл из аккаунта Yoru; nil — «Выйти везде» на другом устройстве.
    func install(_ data: Data?) {
        guard let data else { return signOut() }
        guard let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        if let id = o["id"] as? String, let secret = o["secret"] as? String, !id.isEmpty, !secret.isEmpty, !builtIn { setAppKeys(id: id, secret: secret) }
        guard let access = o["access"] as? String, !access.isEmpty, let uid = (o["userId"] as? NSNumber)?.intValue, uid > 0 else { return }
        if uid != userId { rates = [:]; save() }
        tokens = ["access_token": access, "refresh_token": o["refresh"] as? String ?? "", "expires_at": ((o["expires"] as? NSNumber)?.doubleValue ?? 0) / 1000]
        Self.saveKeychain(try? JSONSerialization.data(withJSONObject: tokens))
        userId = uid; nickname = o["nickname"] as? String ?? ""
        UserDefaults.standard.set(uid, forKey: "shiki-user"); UserDefaults.standard.set(nickname, forKey: "shiki-nick")
    }
    func rate(_ item: AnimeItem) -> ShikiRate? {
        #if DEBUG
        // Проверка вида плиток на настоящем каталоге: статус каждой карточки берётся из её id.
        if QA.has("--shiki-demo-all"), item.malId > 0, item.malId % 7 > 0 {
            let s = ["completed", "watching", "rewatching", "planned", "on_hold", "dropped"][item.malId % 7 - 1]
            return ShikiRate(["id": item.malId, "status": s, "score": 0, "episodes": 0, "anime": ["id": item.malId, "russian": item.title, "name": item.subtitle]])
        }
        #endif
        return item.malId > 0 ? rates[item.malId] : nil
    }
    var list: [ShikiRate] { rates.values.sorted { $0.updated > $1.updated } }

    // Весь список пользователя (до 5000 записей за раз хватает с запасом).
    func refresh() async {
        guard signedIn else { return }
        #if DEBUG
        if QA.has("--shiki-demo") { return }
        #endif
        loading = true; defer { loading = false }
        do {
            guard let a = try await call("GET", "/api/users/\(userId)/anime_rates?limit=5000") as? [[String: Any]] else { return }
            rates = Dictionary(a.compactMap(ShikiRate.init).map { ($0.malId, $0) }, uniquingKeysWith: { a, _ in a })
            save(); message = ""
        } catch { message = error.localizedDescription }
    }
    // Оценка с телефона: создаёт или меняет запись. Статус — по тому, что посмотрено в приложении.
    func setScore(_ score: Int, for item: AnimeItem, watched: Int) async {
        guard signedIn, item.malId > 0 else { return }
        var fields: [String: Any] = ["score": score]
        let old = rates[item.malId]
        if old == nil || old?.status == "planned" { fields["status"] = Self.status(item, watched: watched) }
        if watched > (old?.episodes ?? 0) { fields["episodes"] = watched }
        await write(item, fields)
    }
    // Серия досмотрена: прогресс и статус «смотрю» → «просмотрено» на последней серии вышедшего тайтла.
    func episodeDone(_ item: AnimeItem, number: Int) async {
        guard signedIn, item.malId > 0, number > 0 else { return }
        let old = rates[item.malId]
        guard number > (old?.episodes ?? 0) || old?.status == "planned" else { return }
        var fields: [String: Any] = ["episodes": max(number, old?.episodes ?? 0)]
        if old?.status != "completed" && old?.status != "rewatching" { fields["status"] = Self.status(item, watched: number) }
        await write(item, fields)
    }
    func setStatus(_ status: String, for item: AnimeItem) async { await write(item, ["status": status]) }
    // Метка переноса: что смотрели (последняя серия и досмотрена ли) и что записано на Шикимори.
    // last- приходит синхронизацией: серии, досмотренные на ТВ или другом устройстве без входа в Шикимори, тоже отправятся.
    private func pushStamp(_ item: AnimeItem, _ r: ShikiRate?) -> String {
        let d = UserDefaults.standard, last = d.integer(forKey: "last-\(item.id)")
        return "\(d.object(forKey: "stamp-\(item.id)") ?? "")|\(last):\(d.bool(forKey: "done-\(last)"))|\(r?.status ?? ""):\(r?.episodes ?? 0)"
    }
    // Убрать тайтл из списка Шикимори. Перенос из Yoru не вернёт его, пока не будет досмотрена следующая серия.
    func removeRate(_ item: AnimeItem) async {
        guard signedIn, item.malId > 0, let old = rates[item.malId] else { return }
        do {
            _ = try await call("DELETE", "/api/v2/user_rates/\(old.id)")
            rates[item.malId] = nil; save(); message = ""
            let d = UserDefaults.standard
            var pushed = d.dictionary(forKey: "shiki-pushed") as? [String: String] ?? [:]
            pushed["\(item.id)"] = pushStamp(item, nil); d.set(pushed, forKey: "shiki-pushed")
        } catch { message = error.localizedDescription }
    }
    // Перенос того, что уже посмотрено в Yoru: история → «Смотрю»/«Просмотрено» с числом серий.
    // Только увеличивает прогресс; «Просмотрено» и «Пересматриваю» на Шикимори не трогает.
    @discardableResult
    // При запуске проверяются только тайтлы, где с прошлого раза что-то смотрели (метка stamp-) или изменилась запись на Шикимори.
    func importLocal(_ store: AnimeStore, all: Bool = false) async -> Int {
        guard signedIn else { return 0 }
        let d = UserDefaults.standard
        var pushed = d.dictionary(forKey: "shiki-pushed") as? [String: String] ?? [:]
        defer { d.set(pushed, forKey: "shiki-pushed") }
        var sent = 0
        for item in store.history.prefix(60) {
            let r = item.malId > 0 ? rates[item.malId] : nil
            let stamp = pushStamp(item, r)
            if !all && pushed["\(item.id)"] == stamp { continue }
            pushed["\(item.id)"] = stamp
            if let s = r?.status, s == "completed" || s == "rewatching" { continue }
            guard let (full, episodes) = try? await store.details(item) else { pushed["\(item.id)"] = nil; continue }
            let regular = Episode.regular(episodes)
            let done = episodes.filter { regular.contains($0.id) && store.isDone($0.id) }.map { Int($0.number) }.max() ?? 0
            guard full.malId > 0 else { continue }
            let old = rates[full.malId]
            // Статус ставится только по досмотренным сериям: включённая на секунду серия в «Смотрю» не попадает.
            if done > 0 && (done > (old?.episodes ?? 0) || old == nil || old?.status == "planned") {
                await episodeDone(full, number: done); sent += 1
            }
        }
        return sent
    }
    // Обратная сторона: что отмечено на Шикимори, отмечается просмотренным в Yoru. «Просмотрено» — все серии,
    // «Смотрю»/«Отложено»/«Брошено» — первые N серий; аниме в процессе появляется в «Продолжить просмотр».
    // Уже перенесённое (статус и число серий не менялись) пропускается; за раз — до 40 тайтлов, остальное в следующий раз.
    @discardableResult
    func pullToApp(_ store: AnimeStore) async -> Int {
        guard signedIn else { return 0 }
        #if DEBUG
        if QA.has("--shiki-demo") { return 0 }
        #endif
        let d = UserDefaults.standard
        var pulled = d.dictionary(forKey: "shiki-pulled") as? [String: String] ?? [:]
        var map = d.dictionary(forKey: "shiki-map") as? [String: Int] ?? [:]
        var changed = 0, budget = 40
        for r in list where r.status != "planned" && (r.episodes > 0 || r.status == "completed") {
            let key = "\(r.malId)", stamp = "\(r.status):\(r.episodes)"
            guard pulled[key] != stamp, budget > 0 else { continue }
            budget -= 1
            var item: AnimeItem?
            if let id = map[key], let h = store.history.first(where: { $0.id == id }) { item = h }
            if item == nil { item = try? await store.shelf(["myAnimeListId": key], limit: 1).first }
            guard let base = item else { pulled[key] = stamp; continue }      // нет на Anime 365
            map[key] = base.id
            guard let (full, episodes) = try? await store.details(base), !episodes.isEmpty else { continue }
            let regular = Episode.regular(episodes)
            let limit = r.status == "completed" || r.status == "rewatching" && r.episodes == 0 ? Int.max : r.episodes
            let list = episodes.filter { regular.contains($0.id) }.sorted { $0.number < $1.number }
            var marked = false
            for e in list where Int(e.number) <= limit && !store.isDone(e.id) { d.set(true, forKey: "done-\(e.id)"); marked = true }
            if marked { changed += 1; store.rememberEpisodes(full.id, episodes) }
            // В процессе: следующая серия — в «Продолжить просмотр», если в Yoru ещё не начинали.
            if r.status == "watching" || r.status == "rewatching", limit != Int.max, store.lastEpisode(full) == 0,
               let next = list.first(where: { Int($0.number) > limit }) {
                d.set(next.id, forKey: "last-\(full.id)")
                if !store.history.contains(where: { $0.id == full.id }) && store.history.count < 50 { store.history.append(full); store.save("history", store.history) }
            }
            pulled[key] = stamp
        }
        d.set(pulled, forKey: "shiki-pulled"); d.set(map, forKey: "shiki-map")
        if changed > 0 { store.objectWillChange.send() }
        return changed
    }
    // Двусторонний перенос: сначала Шикимори → Yoru, затем Yoru → Шикимори.
    @Published private(set) var syncing = false
    // Перенос по кнопке или после входа: этап и итог показывает плашка внизу на любом экране.
    @Published private(set) var reporting = false
    @Published private(set) var syncStep = ""
    @Published var syncResult = ""
    func syncBoth(_ store: AnimeStore, report: Bool = false) async {
        guard signedIn, !syncing else { return }
        syncing = true; reporting = report; syncResult = ""; if report { message = "" }
        defer { syncing = false; reporting = false }
        syncStep = L("Шикимори: загружаю ваш список…")
        await refresh()
        syncStep = L("Шикимори: переношу просмотренное в Yoru…")
        let got = await pullToApp(store)
        syncStep = L("Шикимори: отправляю просмотренное из Yoru…")
        let sent = await importLocal(store, all: report)
        if got > 0 { await store.sync() }
        if report {
            var parts: [String] = []
            if got > 0 { parts.append(L("из Шикимори: \(got)")) }
            if sent > 0 { parts.append(L("на Шикимори: \(sent)")) }
            message = !message.isEmpty ? message : parts.isEmpty ? L("Всё уже совпадает с Шикимори") : L("Перенесено ") + parts.joined(separator: ", ")
            syncResult = message
        }
    }
    static func status(_ item: AnimeItem, watched: Int) -> String {
        let o = item.object
        let total = (o["numberOfEpisodes"] as? NSNumber)?.intValue ?? 0
        let airing = (o["isAiring"] as? NSNumber)?.boolValue ?? false
        return !airing && total > 0 && watched >= total || watched == 0 ? "completed" : "watching"
    }
    private func write(_ item: AnimeItem, _ fields: [String: Any]) async {
        do {
            let result: Any
            if let old = rates[item.malId] {
                result = try await call("PATCH", "/api/v2/user_rates/\(old.id)", ["user_rate": fields])
            } else {
                var f = fields; f["user_id"] = userId; f["target_id"] = item.malId; f["target_type"] = "Anime"
                result = try await call("POST", "/api/v2/user_rates", ["user_rate": f])
            }
            guard let o = result as? [String: Any], let id = (o["id"] as? NSNumber)?.intValue else { return }
            var r = rates[item.malId] ?? ShikiRate(["id": id, "anime": ["id": item.malId, "russian": item.title, "name": item.subtitle]])!
            r.id = id
            r.score = (o["score"] as? NSNumber)?.intValue ?? r.score
            r.status = o["status"] as? String ?? r.status
            r.episodes = (o["episodes"] as? NSNumber)?.intValue ?? r.episodes
            r.updated = o["updated_at"] as? String ?? ISO8601DateFormatter().string(from: Date())
            if r.poster.isEmpty { r.poster = item.poster }
            if r.total == 0 { r.total = (item.object["numberOfEpisodes"] as? NSNumber)?.intValue ?? 0 }
            rates[item.malId] = r; save(); message = ""
        } catch { message = error.localizedDescription }
    }
    private func save() { if let d = try? JSONEncoder().encode(Array(rates.values)) { UserDefaults.standard.set(d, forKey: "shiki-rates") } }

    // MARK: Сеть
    private func token(_ form: [String: String]) async throws {
        var f = form; f["client_id"] = clientId; f["client_secret"] = clientSecret
        var r = URLRequest(url: URL(string: Shikimori.site + "/oauth/token")!, timeoutInterval: 20)
        r.httpMethod = "POST"; r.setValue(Self.agent, forHTTPHeaderField: "User-Agent")
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        var c = URLComponents(); c.queryItems = f.map { URLQueryItem(name: $0.key, value: $0.value) }
        r.httpBody = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: r)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, var o = try JSONSerialization.jsonObject(with: data) as? [String: Any], o["access_token"] is String else {
            if code == 400 || code == 401, form["grant_type"] == "refresh_token" {
                // Токены Шикимори одноразовые: если их уже обновило другое устройство, свежие лежат в аккаунте Yoru.
                let old = tokens["refresh_token"] as? String
                if await YoruAccount.shared.recover("shikimori"), tokens["refresh_token"] as? String != old { return }
                signOut(); throw APIError(message: L("Вход в Шикимори истёк — войдите снова"))
            }
            throw APIError(message: L("Шикимори не пустил (\(code))"))
        }
        o["expires_at"] = Date().timeIntervalSince1970 + ((o["expires_in"] as? NSNumber)?.doubleValue ?? 86400) - 60
        tokens = o; Self.saveKeychain(try? JSONSerialization.data(withJSONObject: o))
        if signedIn { YoruAccount.shared.vaultChanged("shikimori") }
    }
    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> Any {
        if ((tokens["expires_at"] as? NSNumber)?.doubleValue ?? 0) < Date().timeIntervalSince1970, let refresh = tokens["refresh_token"] as? String {
            try await token(["grant_type": "refresh_token", "refresh_token": refresh])
        }
        guard let access = tokens["access_token"] as? String, let url = URL(string: Shikimori.site + path) else { throw APIError(message: L("Войдите в Шикимори")) }
        for attempt in 0..<3 {
            var r = URLRequest(url: url, timeoutInterval: 20)
            r.httpMethod = method; r.setValue(Self.agent, forHTTPHeaderField: "User-Agent"); r.setValue("Bearer " + access, forHTTPHeaderField: "Authorization")
            if let body { r.httpBody = try JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
            let (data, resp) = try await URLSession.shared.data(for: r)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 429 && attempt < 2 { try await Task.sleep(for: .milliseconds(800 * (attempt + 1))); continue }
            if code == 401 { tokens["expires_at"] = 0; throw APIError(message: L("Шикимори попросил войти заново")) }
            guard (200..<300).contains(code) else { throw APIError(message: L("Шикимори ответил ошибкой \(code)")) }
            return data.isEmpty ? [:] : try JSONSerialization.jsonObject(with: data)
        }
        throw APIError(message: L("Шикимори занят — попробуйте позже"))
    }
    private static func keychain(account: String = "oauth") -> Data? {
        var result: CFTypeRef?
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: vault, kSecAttrAccount as String: account, kSecReturnData as String: true]
        return SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess ? result as? Data : nil
    }
    private static func saveKeychain(_ data: Data?, account: String = "oauth") {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: vault, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard let data else { return }
        var add = q; add[kSecValueData as String] = data; add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}

// Филлеры, рекапы и оценки серий. Ни Anime 365, ни Шикимори их не знают, а на MyAnimeList всё это есть
// в списке серий (myanimelist.net/anime/<id>/_/episode, по 100 серий на страницу). Jikan, который отдаёт
// то же самое в JSON, из России не открывается, поэтому читаем саму страницу. Ответ хранится:
// у онгоинга (или пока статус неизвестен) сутки, у вышедшего — две недели.
@MainActor final class Fillers: ObservableObject {
    static let shared = Fillers()
    // score — оценки серий из опроса MyAnimeList, от 1 до 5.
    struct Marks { var filler = Set<Int>(), recap = Set<Int>(), score: [Int: Double] = [:] }
    @Published private(set) var marks: [Int: Marks] = [:]
    private var stamps: [Int: (time: Double, ongoing: Bool)] = [:]
    private var loading = Set<Int>()
    private static let key = "fillers"

    init() {
        guard let d = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String: Any]] else { return }
        for (k, v) in d {
            guard let id = Int(k), let t = v["t"] as? Double else { continue }
            let sc = (v["s"] as? [String: Double] ?? [:]).reduce(into: [Int: Double]()) { if let n = Int($1.key) { $0[n] = $1.value } }
            marks[id] = Marks(filler: Set(v["f"] as? [Int] ?? []), recap: Set(v["r"] as? [Int] ?? []), score: sc)
            // В 2.3.10 оценок серий не было: такие записи загружаем заново.
            stamps[id] = (v["s"] == nil ? 0 : t, v["o"] as? Bool ?? true)
        }
    }

    // «Филлер», «Рекап» или nil для обычной серии с номером n.
    func tag(_ mal: Int, _ n: Double) -> String? {
        guard mal > 0, n > 0, n == n.rounded(), let m = marks[mal] else { return nil }
        return m.filler.contains(Int(n)) ? L("Филлер") : m.recap.contains(Int(n)) ? L("Рекап") : nil
    }

    // Оценка серии по десятибалльной шкале (на MyAnimeList зрители ставят от 1 до 5) или nil.
    func rating(_ mal: Int, _ n: Double) -> Double? {
        guard mal > 0, n > 0, n == n.rounded(), let v = marks[mal]?.score[Int(n)], v > 0 else { return nil }
        return v * 2
    }

    func load(_ item: AnimeItem) async {
        let mal = item.malId
        guard mal > 0, !loading.contains(mal) else { return }
        #if DEBUG
        if QA.has("--fixtures") { return }
        #endif
        let ongoing = Shikimori.shared.airedInfo[mal]?.ongoing ?? true
        if let s = stamps[mal], Date().timeIntervalSince1970 - s.time < (s.ongoing ? 86400 : 14 * 86400) { return }
        loading.insert(mal); defer { loading.remove(mal) }
        var m = Marks(), offset = 0
        while offset < 3000 {
            guard let url = URL(string: "https://myanimelist.net/anime/\(mal)/_/episode" + (offset > 0 ? "?offset=\(offset)" : "")) else { return }
            var r = URLRequest(url: url, timeoutInterval: 20)
            r.setValue("Yoru/2.3", forHTTPHeaderField: "User-Agent")   // без «Android»/«iPhone»: иначе MAL отдаёт мобильную страницу без пометок
            guard let (data, resp) = try? await URLSession.shared.data(for: r) else { return }
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            if code == 404 && offset > 0 { break }
            guard code == 200, let html = String(data: data, encoding: .utf8) else { return }
            let page = await Task.detached { Self.parse(html) }.value
            m.filler.formUnion(page.filler); m.recap.formUnion(page.recap); m.score.merge(page.score) { $1 }
            if page.rows < 100 { break }
            offset += 100
            try? await Task.sleep(for: .milliseconds(600))
        }
        marks[mal] = m; stamps[mal] = (Date().timeIntervalSince1970, ongoing)
        save()
    }

    nonisolated static func parse(_ html: String) -> (filler: [Int], recap: [Int], score: [Int: Double], rows: Int) {
        let rows = html.components(separatedBy: "class=\"episode-list-data").dropFirst()
        var filler: [Int] = [], recap: [Int] = [], score: [Int: Double] = [:]
        for row in rows {
            guard let a = row.range(of: "data-raw=\""), let b = row[a.upperBound...].firstIndex(of: "\""), let n = Int(row[a.upperBound..<b]), n > 0 else { continue }
            // Оценка — в том же теге, что и класс episode-poll (у серии без голосов её может не быть).
            if let p = row.range(of: "episode-poll"), let end = row[p.upperBound...].firstIndex(of: ">") {
                let cell = row[p.upperBound..<end]
                if let a2 = cell.range(of: "data-raw=\""), let b2 = cell[a2.upperBound...].firstIndex(of: "\""), let v = Double(cell[a2.upperBound..<b2]), v > 0 { score[n] = v }
            }
            let head = row.range(of: "episode-aired").map { row[..<$0.lowerBound] } ?? row[...]
            if head.contains("icon-episode-type-bg\">Filler<") { filler.append(n) }
            else if head.contains("icon-episode-type-bg\">Recap<") { recap.append(n) }
        }
        return (filler, recap, score, rows.count)
    }

    private func save() {
        var d: [String: [String: Any]] = [:]
        for (id, m) in marks { if let s = stamps[id] { d["\(id)"] = ["t": s.time, "o": s.ongoing, "f": Array(m.filler), "r": Array(m.recap), "s": Dictionary(uniqueKeysWithValues: m.score.map { ("\($0.key)", $0.value) })] } }
        UserDefaults.standard.set(d, forKey: Self.key)
    }
}

// Оценка IMDb на странице аниме. Её отдаёт seriesgraph.com (поиск по TMDB, на странице сериала — оценка IMDb
// и номер на MyAnimeList). Сопоставление проверяем, чтобы не показать оценку чужого сериала:
//  1) номер MyAnimeList у seriesgraph совпал с нашим;
//  2) или совпали название и год начала (One Piece, Hunter x Hunter 2011 — у них номера MAL нет);
//  3) или это продолжение: франшиза на Шикимори та же (на TMDB второй сезон — часть того же сериала).
// Ответ хранится неделю, «не нашли» — три дня. Спрашиваем только при открытии страницы аниме.
@MainActor final class Imdb: ObservableObject {
    static let shared = Imdb()
    @Published private(set) var values: [Int: Double] = [:]
    private var stamps: [Int: Double] = [:]
    private var loading = Set<Int>()
    private static let key = "imdb", site = "https://seriesgraph.com"
    struct Show { var mal = 0, vote = 0.0, year = 0, name = "" }

    init() {
        guard let d = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: [String: Double]] else { return }
        for (k, v) in d { if let id = Int(k), let t = v["t"] { stamps[id] = t; values[id] = v["v"] ?? 0 } }
    }

    func value(_ mal: Int) -> Double? { mal > 0 ? values[mal].flatMap { $0 > 0 ? $0 : nil } : nil }

    func load(_ mal: Int) async {
        guard mal > 0, !loading.contains(mal) else { return }
        #if DEBUG
        if QA.has("--fixtures") { return }
        #endif
        if let t = stamps[mal], Date().timeIntervalSince1970 - t < ((values[mal] ?? 0) > 0 ? 7 : 3) * 86400 { return }
        loading.insert(mal); defer { loading.remove(mal) }
        let found: Show?
        do { found = try await find(mal) } catch { return }   // сеть подвела — спросим в другой раз
        values[mal] = found?.vote ?? 0; stamps[mal] = Date().timeIntervalSince1970
        var d: [String: [String: Double]] = [:]
        for (id, t) in stamps { d["\(id)"] = ["t": t, "v": values[id] ?? 0] }
        UserDefaults.standard.set(d, forKey: Self.key)
    }

    private func text(_ s: String) async throws -> String {
        guard let url = URL(string: s) else { throw URLError(.badURL) }
        var r = URLRequest(url: url, timeoutInterval: 20); r.setValue("Yoru/2.3", forHTTPHeaderField: "User-Agent")
        let (data, resp) = try await URLSession.shared.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return String(decoding: data, as: UTF8.self)
    }
    private func anime(_ id: Int) async throws -> [String: Any] {
        guard let o = try await Shikimori.json("/api/animes/\(id)") as? [String: Any] else { throw URLError(.cannotParseResponse) }
        return o
    }

    nonisolated static func norm(_ s: String) -> String {
        var t = s.lowercased()
        if let r = t.range(of: #"\(\d{4}\)\s*$"#, options: .regularExpression) { t.removeSubrange(r) }
        return t.filter { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") }
    }
    nonisolated static func base(_ s: String) -> String {
        s.replacingOccurrences(of: #"\s*(season\s*\d+|\d+(st|nd|rd|th)\s*season|part\s*\d+)\s*$"#, with: "", options: [.regularExpression, .caseInsensitive]).trimmingCharacters(in: .whitespaces)
    }
    nonisolated static func show(_ html: String) -> Show {
        let s = html.replacingOccurrences(of: "\\\"", with: "\"")
        func first(_ pattern: String, in t: Substring) -> String? {
            guard let r = t.range(of: pattern, options: .regularExpression) else { return nil }
            let m = t[r]; guard let c = m.firstIndex(of: ":") else { return nil }
            return m[m.index(after: c)...].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
        }
        var out = Show()
        if let r = s.range(of: #""malInfo":\{"malId":\d+"#, options: .regularExpression) { out.mal = Int(s[r].split(separator: ":").last ?? "") ?? 0 }
        let info = s.range(of: "\"showInfo\":{").map { s[$0.lowerBound...] } ?? s[...]
        out.vote = Double(first(#""voteAverage":[0-9.]+"#, in: info) ?? "") ?? 0
        out.year = Int((first(#""firstAirDate":"\d{4}"#, in: info) ?? "").prefix(4)) ?? 0
        out.name = first(#""name":"[^"]+""#, in: info) ?? ""
        return out
    }

    // nil — не нашли; ошибка — сеть подвела.
    private func find(_ mal: Int) async throws -> Show? {
        let a = try await anime(mal)
        var names = (a["english"] as? [Any] ?? []).compactMap { $0 as? String }
        if let n = a["name"] as? String { names.append(n) }
        var seen = Set<Int>(), found: [Int] = []
        for q in names.map(Self.base) where !q.isEmpty {
            var c = URLComponents(string: Self.site + "/api/shows/search")!; c.queryItems = [URLQueryItem(name: "searchTerm", value: q)]
            let o = try JSONSerialization.jsonObject(with: Data(try await text(c.url!.absoluteString).utf8)) as? [String: Any]
            for x in (o?["results"] as? [[String: Any]] ?? []).prefix(4) {
                guard let id = x["id"] as? Int, !seen.contains(id) else { continue }
                if x["original_language"] as? String == "ja" || (x["origin_country"] as? [String] ?? []).contains("JP") { seen.insert(id); found.append(id) }
            }
        }
        var pages: [Show] = []
        for id in found.prefix(3) {
            let p = Self.show(try await text(Self.site + "/show/\(id)"))
            if p.mal == mal { return p }
            pages.append(p)
        }
        let year = Int(((a["aired_on"] as? String) ?? "").prefix(4)) ?? 0
        if let p = pages.first(where: { p in p.year == year && names.contains { Self.norm($0) == Self.norm(p.name) } }) { return p }
        guard let fr = a["franchise"] as? String, !fr.isEmpty else { return nil }
        var same: [Show] = []
        for p in pages where p.mal > 0 && (year == 0 || p.year <= year) {
            if try await anime(p.mal)["franchise"] as? String == fr { same.append(p) }
        }
        return same.max { $0.year < $1.year }
    }
}
