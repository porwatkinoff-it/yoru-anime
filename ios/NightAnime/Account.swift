import SwiftUI
import UIKit
import CryptoKit
import CommonCrypto
import Network
import AVFoundation
import VisionKit

// Аккаунт Yoru: своя регистрация по логину и паролю на сервере yoru-sync (Proxmox).
// В аккаунте лежат история, избранное, места в сериях, чтение манги, список загрузок и входы в сервисы.
// Пароль на сервер не уходит: устройство выводит из него два ключа — для входа и для шифрования.
// Входы в Anime 365, MangaLib и Com-X шифруются ключом от пароля, сервер видит только шифротекст.
enum YoruCrypto {
    static let rounds: UInt32 = 210_000
    // master = PBKDF2-HMAC-SHA256(пароль в NFC UTF-8, соль, 210000, 32 байта)
    static func master(_ password: String, salt: Data) -> Data {
        let pw = Array(password.precomposedStringWithCanonicalMapping.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        let s = [UInt8](salt)
        _ = pw.withUnsafeBufferPointer { p in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), UnsafeRawPointer(p.baseAddress!).assumingMemoryBound(to: Int8.self), pw.count,
                                 s, s.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), rounds, &out, 32)
        }
        return Data(out)
    }
    static func keys(_ password: String, salt: Data) async -> (auth: Data, enc: Data) {
        await Task.detached(priority: .userInitiated) {
            let m = SymmetricKey(data: master(password, salt: salt))
            return (Data(HMAC<SHA256>.authenticationCode(for: Data("yoru-auth".utf8), using: m)), Data(HMAC<SHA256>.authenticationCode(for: Data("yoru-enc".utf8), using: m)))
        }.value
    }
    static func seal(_ data: Data, _ key: Data) -> String? { (try? AES.GCM.seal(data, using: SymmetricKey(data: key)).combined)?.base64EncodedString() }
    static func open(_ text: String, _ key: Data) -> Data? {
        guard let d = Data(base64Encoded: text), let box = try? AES.GCM.SealedBox(combined: d) else { return nil }
        return try? AES.GCM.open(box, using: SymmetricKey(data: key))
    }
    static func random(_ n: Int) -> Data { var b = [UInt8](repeating: 0, count: n); _ = SecRandomCopyBytes(kSecRandomDefault, n, &b); return Data(b) }
}

struct YoruDevice: Identifiable { let id: String; let name: String; let last: Date; let current: Bool }

struct YoruLoginCode {
    let id: String
    let key: Data
    var shortCode: String { String(id.prefix(6)).uppercased() }

    init?(_ value: String) {
        guard value.utf8.count <= 110 else { return nil }
        let parts = value.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count == 4, parts[0] == "yoru-pair", parts[1] == "v1",
              parts[2].count == 32, parts[2].allSatisfy({ "0123456789abcdef".contains($0) }),
              let key = Data(base64Encoded: String(parts[3])), key.count == 32 else { return nil }
        id = String(parts[2])
        self.key = key
    }
}

@MainActor final class YoruAccount: ObservableObject {
    static let shared = YoruAccount()
    // Адрес сервера через Tailscale Funnel; можно поменять в окне аккаунта.
    // Домашний провайдер режет *.ts.net, поэтому дома запросы идут на сервер напрямую (findLAN).
    static let defaultServer = "https://yoru.tailfdcf3d.ts.net"
    static let services = ["anime365", "mangalib", "comx", "shikimori"]
    @Published var server = UserDefaults.standard.string(forKey: "yoru-server") ?? YoruAccount.defaultServer { didSet { UserDefaults.standard.set(server, forKey: "yoru-server") } }
    @Published private(set) var login = UserDefaults.standard.string(forKey: "yoru-login") ?? ""
    @Published var email = ""
    @Published var emailVerified = true
    @Published var mailEnabled = false
    @Published var devices: [YoruDevice] = []
    @Published var syncing = false
    @Published var lastSync: Date? = UserDefaults.standard.object(forKey: "yoru-synced") as? Date
    @Published var syncError: String?
    weak var store: AnimeStore?
    private var token = MangaAccounts.keychain("yoru-token") ?? ""
    private var enc = MangaAccounts.keychain("yoru-enc").flatMap { Data(base64Encoded: $0) }
    private var current: Task<Void, Never>?
    private var again = false
    private var debounce: Task<Void, Never>?
    private var installing = false
    private var installed: Set<String> = []
    var logged: Bool { !token.isEmpty }
    var d: UserDefaults { .standard }

    // MARK: запросы
    func call(_ path: String, _ body: [String: Any] = [:], auth: Bool = true) async throws -> [String: Any] {
        let typed = server.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let main = typed.isEmpty ? Self.defaultServer : (typed.contains("://") ? typed : "https://" + typed)
        guard !main.isEmpty else { throw APIError(message: L("Укажите адрес сервера Yoru")) }
        let payload = try JSONSerialization.data(withJSONObject: body)
        // Сначала адрес, который ответил в прошлый раз; при сетевой ошибке — второй (домашняя сеть или интернет).
        var bases = [main]
        if main == Self.defaultServer, let lan = d.string(forKey: "yoru-lan") { bases = d.bool(forKey: "yoru-via-lan") ? [lan, main] : [main, lan] }
        var result: (Data, URLResponse)?
        var looked = false
        var i = 0
        while i < bases.count {
            let base = bases[i]; i += 1
            guard let url = URL(string: base + path) else { continue }
            var r = URLRequest(url: url, timeoutInterval: base == main ? 25 : 6); r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            // В домашней сети (http) токен не отправляем: запрос подписан ключом sha256(токена),
            // а ответ сервер подписывает тем же ключом (server/yoru_sync.py, signed_device).
            var signed: LanSign?
            if auth && base != main && base.hasPrefix("http://") {
                let s = LanSign(token: token, path: path, body: payload)
                for (k, v) in s.headers { r.setValue(v, forHTTPHeaderField: k) }
                signed = s
            } else if auth { r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
            r.httpBody = payload
            if let ok = try? await URLSession.shared.data(for: r) {
                // Ответ без верной подписи — не наш сервер: считаем адрес недоступным.
                if let s = signed {
                    let http = ok.1 as? HTTPURLResponse
                    guard s.proofOK(code: http?.statusCode ?? 0, body: ok.0, proof: http?.value(forHTTPHeaderField: "X-Yoru-Proof")) else { continue }
                }
                result = ok
                if main == Self.defaultServer, d.bool(forKey: "yoru-via-lan") != (base != main) { d.set(base != main, forKey: "yoru-via-lan") }
                break
            }
            // Адрес приставки в сети неизвестен или сменился — ищем её заново один раз.
            if i == bases.count, main == Self.defaultServer, !looked {
                looked = true
                if let lan = await Self.findLAN(), !bases.contains(lan) { d.set(lan, forKey: "yoru-lan"); bases.append(lan) }
            }
        }
        guard let (data, response) = result else { throw APIError(message: L("Сервер Yoru недоступен. Проверьте интернет.")) }
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        let parsed = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        if parsed == nil && code == 200 { throw APIError(message: L("Сервер Yoru ответил непонятно. Проверьте интернет.")) }
        let j = parsed ?? [:]
        if code == 401 && auth { signedOut(); throw APIError(message: j["error"] as? String ?? L("Вход в аккаунт Yoru завершён. Войдите снова.")) }
        guard code == 200 else { throw APIError(message: j["error"] as? String ?? L("Сервер Yoru ответил ошибкой (\(code))")) }
        return j
    }
    // Домашний yoru-sync объявляет себя в сети как _yoru-sync._tcp (avahi): берём его IPv4 и порт.
    static func findLAN() async -> String? {
        #if DEBUG
        if QA.has("--no-tv") { return nil }
        #endif
        guard let endpoint = await Bonjour.find("_yoru-sync._tcp") else { return nil }
        return await withCheckedContinuation { (c: CheckedContinuation<String?, Never>) in
            let params = NWParameters.tcp
            (params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
            let conn = NWConnection(to: endpoint, using: params)
            var finished = false
            let finish: (String?) -> Void = { v in guard !finished else { return }; finished = true; conn.cancel(); c.resume(returning: v) }
            conn.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    if case .hostPort(let host, let port)? = conn.currentPath?.remoteEndpoint, case .ipv4(let a) = host {
                        let ip = "\(a)".split(separator: "%").first.map(String.init) ?? ""
                        finish(ip.isEmpty ? nil : "http://\(ip):\(port.rawValue)")
                    } else { finish(nil) }
                case .failed, .cancelled: finish(nil)
                default: break
                }
            }
            conn.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { finish(nil) }
        }
    }
    static var deviceName: String { "\(UIDevice.current.model) · iOS \(UIDevice.current.systemVersion)" }
    private func salt(_ who: String) async throws -> Data {
        let j = try await call("/v1/prelogin", ["login": who], auth: false)
        guard let s = (j["salt"] as? String).flatMap({ Data(base64Encoded: $0) }) else { throw APIError(message: L("Сервер Yoru ответил неожиданно")) }
        return s
    }
    private func signedIn(_ j: [String: Any], enc key: Data) async {
        token = j["token"] as? String ?? ""; enc = key
        login = j["login"] as? String ?? ""; d.set(login, forKey: "yoru-login")
        MangaAccounts.keychain("yoru-token", set: token); MangaAccounts.keychain("yoru-enc", set: key.base64EncodedString())
        // Входы этого устройства, сделанные до аккаунта, тоже уходят в аккаунт, но уступают более новым.
        // Только те, где здесь действительно есть вход: пустая отметка 1 заслонила бы вход из аккаунта.
        for s in Self.services where HistoryState.int64("vault-t-" + s) == 0 { if await payload(s) != nil { d.set(1, forKey: "vault-t-" + s) } }
        d.set(true, forKey: "vault-fix-1")
        await refreshMe(); await sync()
    }
    private func signedOut() {
        token = ""; enc = nil; login = ""; email = ""; devices = []; lastSync = nil
        MangaAccounts.keychain("yoru-token", set: nil); MangaAccounts.keychain("yoru-enc", set: nil)
        d.removeObject(forKey: "yoru-login"); d.removeObject(forKey: "yoru-synced")
        // После выхода входы этого устройства снова считаются «своими»: при следующем входе они уступят аккаунту.
        for s in Self.services { d.removeObject(forKey: "vault-t-" + s); d.removeObject(forKey: "vault-del-" + s) }
    }

    // MARK: вход и регистрация
    func register(login who: String, email: String, invite: String, password: String) async throws {
        let s = YoruCrypto.random(16)
        let k = await YoruCrypto.keys(password, salt: s)
        let j = try await call("/v1/register", ["login": who, "email": email, "invite": invite, "salt": s.base64EncodedString(), "auth": k.auth.base64EncodedString(), "device": Self.deviceName], auth: false)
        await signedIn(j, enc: k.enc)
    }
    func signIn(login who: String, password: String) async throws {
        let s = try await salt(who)
        let k = await YoruCrypto.keys(password, salt: s)
        let j = try await call("/v1/login", ["login": who, "auth": k.auth.base64EncodedString(), "device": Self.deviceName], auth: false)
        await signedIn(j, enc: k.enc)
    }
    func inspectLoginCode(_ code: YoruLoginCode) async throws -> String {
        guard logged, enc?.count == 32 else { throw APIError(message: L("Войдите в аккаунт Yoru заново.")) }
        let j = try await call("/v1/qr/status", ["id": code.id])
        guard let device = j["device"] as? String, !device.isEmpty else { throw APIError(message: L("Сервер не вернул имя устройства.")) }
        return device
    }
    func approveLoginCode(_ code: YoruLoginCode) async throws {
        // В QR находится одноразовый ключ передачи. Сервер получает только зашифрованный ключ хранилища.
        guard logged, let enc, enc.count == 32, let sealed = YoruCrypto.seal(enc, code.key) else {
            throw APIError(message: L("Войдите в аккаунт Yoru заново."))
        }
        _ = try await call("/v1/qr/approve", ["id": code.id, "sealedKey": sealed])
    }
    // Имя Telegram-бота, который выдаёт коды приглашения; nil — сервер его не назвал.
    func inviteBot() async -> String? {
        guard let b = (try? await call("/v1/info", auth: false))?["bot"] as? String,
              b.range(of: "^[A-Za-z0-9_]{5,32}$", options: .regularExpression) != nil else { return nil }
        return b
    }

    func forgot(_ who: String) async throws -> String {
        let j = try await call("/v1/forgot", ["login": who], auth: false)
        return j["note"] as? String ?? L("Если у аккаунта подтверждена почта, на неё отправлен код.")
    }
    // Новый пароль по коду из письма. Входы в сервисы были зашифрованы старым паролем — их придётся повторить.
    func reset(login who: String, code: String, password: String) async throws {
        let s = YoruCrypto.random(16)
        let k = await YoruCrypto.keys(password, salt: s)
        let j = try await call("/v1/reset", ["login": who, "code": code, "salt": s.base64EncodedString(), "auth": k.auth.base64EncodedString(), "device": Self.deviceName], auth: false)
        await signedIn(j, enc: k.enc)
    }
    func refreshMe() async {
        guard logged, let j = try? await call("/v1/me") else { return }
        // Связка ключей переживает удаление приложения, а UserDefaults — нет: логин берём с сервера.
        if let l = j["login"] as? String, !l.isEmpty, l != login { login = l; d.set(l, forKey: "yoru-login") }
        email = j["email"] as? String ?? ""; emailVerified = (j["emailVerified"] as? Bool) ?? true; mailEnabled = (j["mail"] as? Bool) ?? false
        devices = (j["devices"] as? [[String: Any]] ?? []).map { o in
            YoruDevice(id: o["id"] as? String ?? "", name: o["name"] as? String ?? L("Устройство"), last: Date(timeIntervalSince1970: Double(HistoryState.number(o["last"]))), current: (o["current"] as? Bool) ?? false)
        }
    }
    func verifyEmail(_ code: String) async throws { _ = try await call("/v1/verify-email", ["code": code]); await refreshMe() }
    func resend() async throws { _ = try await call("/v1/resend") }
    func changeEmail(_ new: String, password: String) async throws {
        let k = await YoruCrypto.keys(password, salt: try await salt(login))
        _ = try await call("/v1/email", ["email": new, "old": k.auth.base64EncodedString()]); await refreshMe()
    }
    // Смена пароля: входы в сервисы перешифровываются новым ключом прямо на устройстве.
    func changePassword(old: String, new: String) async throws {
        let oldKeys = await YoruCrypto.keys(old, salt: try await salt(login))
        let j = try await call("/v1/sync", ["state": await exportState()])
        let vault = (j["state"] as? [String: Any])?["vault"] as? [String: Any] ?? [:]
        let s = YoruCrypto.random(16)
        let k = await YoruCrypto.keys(new, salt: s)
        var out: [String: Any] = [:]
        for (svc, value) in vault {
            guard var e = value as? [String: Any] else { continue }
            if let text = e["d"] as? String {
                guard let plain = YoruCrypto.open(text, oldKeys.enc), let sealed = YoruCrypto.seal(plain, k.enc) else { continue }
                e["d"] = sealed
            }
            out[svc] = e
        }
        _ = try await call("/v1/password", ["old": oldKeys.auth.base64EncodedString(), "salt": s.base64EncodedString(), "auth": k.auth.base64EncodedString(), "vault": out])
        enc = k.enc; MangaAccounts.keychain("yoru-enc", set: k.enc.base64EncodedString())
        await refreshMe()
    }
    func signOut(all: Bool = false) async {
        if logged { _ = try? await call("/v1/logout", all ? ["all": true] : [:]) }
        signedOut()
    }
    func removeDevice(_ id: String) async throws { _ = try await call("/v1/logout", ["device": id]); await refreshMe() }
    func deleteAccount(password: String) async throws {
        let k = await YoruCrypto.keys(password, salt: try await salt(login))
        _ = try await call("/v1/delete", ["old": k.auth.base64EncodedString()])
        signedOut()
    }

    // MARK: синхронизация
    // Локальные изменения уходят на сервер через пару секунд, пачкой.
    func changed() {
        guard logged, !installing else { return }
        debounce?.cancel()
        debounce = Task { try? await Task.sleep(nanoseconds: 3_000_000_000); if !Task.isCancelled { await sync() } }
    }
    func vaultChanged(_ svc: String) {
        guard !installing else { return }
        d.set(HistoryState.now(), forKey: "vault-t-" + svc); d.removeObject(forKey: "vault-del-" + svc)
        changed()
    }
    // «Выйти везде»: вход в сервис стирается из аккаунта, остальные устройства выйдут при синхронизации.
    func forgetEverywhere(_ svc: String) {
        d.set(HistoryState.now(), forKey: "vault-t-" + svc); d.set(true, forKey: "vault-del-" + svc)
        changed()
    }
    // Вход в сервис на этом устройстве перестал работать: возможно, другое устройство уже обновило его в аккаунте.
    func recover(_ svc: String) async -> Bool {
        guard logged else { return false }
        installed.remove(svc); await sync(); return installed.contains(svc)
    }

    func sync(_ store: AnimeStore) async {
        self.store = store
        #if DEBUG
        // Проверка в симуляторе против локального сервера: --yoru-server=… и тестовый аккаунт.
        if let s = QA.value("--yoru-server"), server != s { server = s }
        // Проверка пути до сервера (интернет или домашняя сеть) без изменения данных.
        if QA.has("--yoru-ping") {
            let ok = (try? await call("/v1/prelogin", ["login": "qa-ping"], auth: false)) != nil
            d.set(ok ? "ok lan=\(d.bool(forKey: "yoru-via-lan")) \(d.string(forKey: "yoru-lan") ?? "-")" : "fail", forKey: "qa-yoru-ping")
        }
        if QA.has("--qa-seed"), d.object(forKey: "last-1001") == nil {
            let now = HistoryState.now(), item = AnimeItem(["id": 1001, "titles": ["ru": "Тест Yoru"]])
            store.favorites = [item]; d.set([item.raw], forKey: "favorites"); d.set(now, forKey: "t-favorites")
            d.set(3, forKey: "last-1001"); d.set(now, forKey: "stamp-1001"); d.set("voiceRu|QA", forKey: "tr-1001"); d.set(true, forKey: "done-5001")
            d.set(0.4, forKey: "watch-5002"); d.set(now, forKey: "ts-watch-5002"); HistoryState.savePosition("position-777", 120)
        }
        if let t = QA.value("--qa-anime-token"), store.token != t { store.token = t; Vault.save(t); vaultChanged("anime365") }
        if !logged, let p = QA.value("--yoru-password") {
            do {
                if let w = QA.value("--yoru-register") { try await register(login: w, email: w + "@example.com", invite: QA.value("--yoru-invite") ?? "", password: p) }
                else if let w = QA.value("--yoru-login") { try await signIn(login: w, password: p) }
            } catch { syncError = error.localizedDescription }
            return
        }
        #endif
        await sync()
    }
    func sync() async {
        guard logged, store != nil else { return }
        #if DEBUG
        if QA.value("--fixtures") != nil || QA.value("--player-file") != nil || QA.has("--no-sync") { return }
        #endif
        if let current { again = true; await current.value; if !again { return } }
        again = false
        let task = Task { await run() }
        current = task; await task.value; current = nil
    }
    private func run() async {
        guard let store else { return }
        syncing = true; defer { syncing = false }
        do {
            let j = try await call("/v1/sync", ["state": await exportState()])
            guard let st = j["state"] as? [String: Any] else { return }
            installing = true
            HistoryState.merge(st, into: store)
            mergeFractions(st)
            DownloadCenter.shared.mergeSync(st)
            MangaStore.shared.merge(st)
            await installVault(st)
            installing = false
            DownloadCenter.shared.autoRestore(store: store)
            syncError = nil; lastSync = Date(); d.set(lastSync, forKey: "yoru-synced")
        } catch { installing = false; syncError = error.localizedDescription }
    }
    func exportState() async -> [String: Any] {
        var o = HistoryState.export()
        var fr: [String: Any] = [:]
        for (k, v) in d.dictionaryRepresentation() where k.hasPrefix("watch-") {
            fr[k] = ["v": (v as? NSNumber)?.doubleValue ?? 0, "t": max(HistoryState.int64("ts-" + k), 1)]
        }
        o["fractions"] = fr
        DownloadCenter.shared.exportSync(into: &o)
        MangaStore.shared.export(into: &o)
        o["vault"] = await exportVault()
        return o
    }
    private func mergeFractions(_ st: [String: Any]) {
        for (k, value) in st["fractions"] as? [String: Any] ?? [:] {
            guard k.hasPrefix("watch-"), let e = value as? [String: Any], HistoryState.number(e["t"]) > HistoryState.int64("ts-" + k) else { continue }
            d.set((e["v"] as? NSNumber)?.doubleValue ?? 0, forKey: k); d.set(HistoryState.number(e["t"]), forKey: "ts-" + k)
        }
    }
    private func payload(_ svc: String) async -> Data? {
        if svc == "anime365" { guard let t = store?.token, !t.isEmpty else { return nil }; return try? JSONSerialization.data(withJSONObject: ["token": t]) }
        if svc == "shikimori" { return ShikiAccount.shared.vaultPayload() }
        return await MangaAccounts.shared.vaultPayload(svc)
    }
    private func exportVault() async -> [String: Any] {
        guard let enc else { return [:] }
        // До 2.3.1 вход в аккаунт ставил отметку 1 и сервисам без входа — тогда вход с другого устройства не приходил. Один раз чистим.
        if !d.bool(forKey: "vault-fix-1") {
            for s in Self.services where HistoryState.int64("vault-t-" + s) == 1 && !d.bool(forKey: "vault-del-" + s) {
                if await payload(s) == nil { d.removeObject(forKey: "vault-t-" + s) }
            }
            d.set(true, forKey: "vault-fix-1")
        }
        // Вход в Шикимори, сделанный до того, как он стал частью аккаунта, тоже уходит в аккаунт (уступая более новым).
        if HistoryState.int64("vault-t-shikimori") == 0, ShikiAccount.shared.vaultPayload() != nil { d.set(1, forKey: "vault-t-shikimori") }
        var v: [String: Any] = [:]
        for s in Self.services {
            let t = HistoryState.int64("vault-t-" + s)
            guard t > 0 else { continue }
            if d.bool(forKey: "vault-del-" + s) { v[s] = ["t": t, "d": NSNull()]; continue }
            if let p = await payload(s), let sealed = YoruCrypto.seal(p, enc) { v[s] = ["t": t, "d": sealed] }
        }
        return v
    }
    private func installVault(_ st: [String: Any]) async {
        guard let enc else { return }
        for (s, value) in st["vault"] as? [String: Any] ?? [:] {
            guard Self.services.contains(s), let e = value as? [String: Any], HistoryState.number(e["t"]) > HistoryState.int64("vault-t-" + s) else { continue }
            var plain: Data?
            if let text = e["d"] as? String {
                // Не расшифровалось — запись сделана другим паролем; не трогаем.
                guard let p = YoruCrypto.open(text, enc) else { continue }
                plain = p
            }
            switch s {
            case "anime365":
                guard let store else { continue }
                let t = plain.flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? [String: Any] }?["token"] as? String ?? ""
                if t.isEmpty { store.logout() } else { store.token = t; Vault.save(t); Task { await store.refreshAccount() } }
            case "shikimori":
                ShikiAccount.shared.install(plain)
                if let store, ShikiAccount.shared.signedIn { Task { await ShikiAccount.shared.syncBoth(store) } }
            default:
                await MangaAccounts.shared.install(s, plain)
            }
            d.set(HistoryState.number(e["t"]), forKey: "vault-t-" + s); d.removeObject(forKey: "vault-del-" + s)
            installed.insert(s)
        }
    }
}

// MARK: Экран аккаунта

struct YoruAccountCard: View {
    @ObservedObject var account = YoruAccount.shared
    @State var open = false
    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 14) {
                Image(systemName: account.logged ? "person.crop.circle.badge.checkmark" : "person.crop.circle.badge.plus").font(.system(size: 24)).foregroundStyle(account.logged ? Night.scoreHigh : Night.text).frame(width: 34)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Аккаунт Yoru")).font(.system(size: 17, weight: .bold)).foregroundStyle(Night.text)
                    Text(status).font(.system(size: 13)).foregroundStyle(Night.muted).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Text(account.logged ? L("Открыть") : L("Войти")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text)
            }
            .padding(14).background(Night.panel, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(Night.stroke))
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $open) { YoruAccountView() }
    }
    var status: String {
        guard account.logged else { return L("История, загрузки и входы в сервисы сохранятся в аккаунте — и после переустановки, и на других устройствах") }
        if let e = account.syncError { return account.login + " · " + e }
        return account.login + (account.lastSync.map { L(" · синхронизировано ") + $0.formatted(date: .omitted, time: .shortened) } ?? "")
    }
}

private struct YoruQRApprovalView: View {
    @ObservedObject var account: YoruAccount
    @Environment(\.dismiss) private var dismiss
    @State private var code: YoruLoginCode?
    @State private var device: String?
    @State private var error: String?
    @State private var reading = false
    @State private var working = false
    @State private var approved = false
    @State private var attempt = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(L("Вход по QR-коду")).font(.title2.bold())
                Spacer()
                Button(L("Закрыть")) { dismiss() }.buttonStyle(PillStyle())
            }
            if approved {
                Label(L("Вход подтверждён"), systemImage: "checkmark.circle").foregroundStyle(Night.scoreHigh)
            } else if let code, let device {
                Text(L("Устройство «\(device)» хочет войти в аккаунт «\(account.login)»."))
                Text(L("Сверьте код на экране устройства: \(code.shortCode).")).foregroundStyle(Night.meta)
                Button(L("Подтвердить вход")) { approve(code) }
                    .buttonStyle(PillStyle(primary: true, busy: working)).disabled(working)
            } else if reading {
                Text(L("Наведите камеру на QR-код входа из Yoru на компьютере или ТВ.")).foregroundStyle(Night.meta)
                YoruQRScanner(scan: received, fail: { message in reading = false; error = message })
                    .clipShape(RoundedRectangle(cornerRadius: 14))
            } else if error == nil {
                ProgressView(working ? L("Проверяем QR-код…") : L("Открываем камеру…"))
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
                Button(L("Сканировать заново")) {
                    code = nil; device = nil; self.error = nil; attempt += 1
                }.buttonStyle(PillStyle()).disabled(working)
            }
            Spacer(minLength: 0)
        }
        .padding(20).foregroundStyle(Night.text).background(NightBackground())
        .task(id: attempt) { await startCamera() }
        .interactiveDismissDisabled(working)
    }

    private func startCamera() async {
        guard DataScannerViewController.isSupported else {
            error = L("Сканирование QR-кодов недоступно на этом устройстве.")
            return
        }
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            error = L("Разрешите Yoru доступ к камере в настройках iPhone.")
            return
        }
        guard DataScannerViewController.isAvailable else {
            error = L("Камера сейчас недоступна.")
            return
        }
        reading = true
    }

    private func received(_ value: String) {
        guard reading else { return }
        reading = false
        guard let scanned = YoruLoginCode(value) else { error = L("Это не QR-код входа Yoru."); return }
        code = scanned; working = true
        Task {
            defer { working = false }
            do { device = try await account.inspectLoginCode(scanned) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func approve(_ code: YoruLoginCode) {
        error = nil; working = true
        Task {
            defer { working = false }
            do { try await account.approveLoginCode(code); approved = true; self.code = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}

private struct YoruQRScanner: UIViewControllerRepresentable {
    let scan: (String) -> Void
    let fail: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(scan: scan, fail: fail) }
    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])])
        scanner.delegate = context.coordinator
        DispatchQueue.main.async {
            if scanner.delegate != nil {
                do { try scanner.startScanning() }
                catch { context.coordinator.fail(L("Не удалось открыть сканер QR-кодов.")) }
            }
        }
        return scanner
    }
    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}
    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.delegate = nil
        scanner.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let scan: (String) -> Void
        let fail: (String) -> Void
        init(scan: @escaping (String) -> Void, fail: @escaping (String) -> Void) {
            self.scan = scan; self.fail = fail
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd items: [RecognizedItem], allItems: [RecognizedItem]) {
            for item in items {
                if case .barcode(let barcode) = item, let value = barcode.payloadStringValue {
                    scanner.stopScanning()
                    scan(value)
                    break
                }
            }
        }
        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            fail(L("Камера перестала быть доступна. Откройте сканер заново."))
        }
    }
}

struct YoruAccountView: View {
    enum Mode { case login, register, forgot, reset }
    @EnvironmentObject var store: AnimeStore
    @ObservedObject var account = YoruAccount.shared
    @Environment(\.dismiss) var dismiss
    @State var mode = Mode.login
    @State var who = ""
    @State var email = ""
    @State var invite = ""
    @State var password = ""
    @State var password2 = ""
    @State var code = ""
    @State var oldPassword = ""
    @State var busy = false
    // Какая кнопка сейчас выполняется — на ней спиннер.
    @State var working: String?
    @State var error: String?
    @State var note: String?
    @State var changing = false
    @State var confirmAll = false
    @State private var scanLogin = false
    @State private var inviteBot: String?
    @Environment(\.openURL) private var openURL
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack { Text(L("Аккаунт Yoru")).font(.system(size: 22, weight: .bold)).foregroundStyle(Night.text); Spacer(); Button(L("Закрыть")) { dismiss() }.buttonStyle(NightButtonStyle()) }
                if account.logged { panel } else { form }
                if let error { Text(error).font(.system(size: 14)).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45)) }
                if let note { Text(note).font(.system(size: 14)).foregroundStyle(Night.scoreHigh) }
            }.padding(20)
        }
        .background(NightBackground()).presentationDetents([.large])
        .sheet(isPresented: $scanLogin) { YoruQRApprovalView(account: account) }
        .task { if account.logged { await account.refreshMe() } }
        .task(id: mode) { if mode == .register && inviteBot == nil { inviteBot = await account.inviteBot() } }
    }

    // MARK: без входа
    @ViewBuilder var form: some View {
        Text(mode == .register ? L("Новый аккаунт: история, загрузки и входы в Anime 365, MangaLib и Com-X будут общими на всех ваших устройствах. Для регистрации нужен код приглашения.")
             : mode == .forgot || mode == .reset ? L("Код для нового пароля придёт на почту, подтверждённую в аккаунте. Входы в сервисы после смены пароля по почте нужно будет повторить.")
             : L("Войдите, чтобы история и загрузки не пропадали при переустановке и были общими на iPhone, Android, ТВ и Mac."))
            .font(.system(size: 13)).foregroundStyle(Night.meta)
        Picker("", selection: $mode) { Text(L("Вход")).tag(Mode.login); Text(L("Регистрация")).tag(Mode.register) }.pickerStyle(.segmented)
            .opacity(mode == .forgot || mode == .reset ? 0.5 : 1)
        field(mode == .login || mode == .forgot ? L("Логин или почта") : L("Логин"), text: $who, content: .username)
        if mode == .register {
            field(L("Почта для восстановления пароля"), text: $email, content: .emailAddress, keyboard: .emailAddress)
            field(L("Код приглашения"), text: $invite, content: .oneTimeCode)
            if let bot = inviteBot, let url = URL(string: "https://t.me/" + bot) {
                Button(L("Получить код в Telegram")) { openURL(url) }.buttonStyle(PillStyle())
            }
        }
        if mode == .reset { field(L("Код из письма"), text: $code, content: .oneTimeCode, keyboard: .numberPad) }
        if mode != .forgot {
            secure(mode == .reset ? L("Новый пароль") : L("Пароль"), text: $password, content: mode == .login ? .password : .newPassword)
            if mode != .login { secure(L("Повторите пароль"), text: $password2, content: .newPassword) }
        }
        Button(action: submit) {
            HStack { if busy { ProgressView().tint(Night.onAccent) }; Text(mode == .login ? L("Войти") : mode == .register ? L("Создать аккаунт") : mode == .forgot ? L("Прислать код") : L("Сменить пароль и войти")) }.frame(maxWidth: .infinity)
        }.buttonStyle(PillStyle(primary: true)).disabled(busy)
        HStack {
            if mode == .login { Button(L("Забыли пароль?")) { mode = .forgot; error = nil; note = nil }.buttonStyle(PillStyle()) }
            if mode == .forgot || mode == .reset { Button(L("Назад ко входу")) { mode = .login; error = nil; note = nil }.buttonStyle(PillStyle()) }
            if mode == .forgot { Button(L("У меня уже есть код")) { mode = .reset; error = nil }.buttonStyle(PillStyle()) }
        }
        // Свой адрес сервера синхронизации — только для проверки; обычный пользователь его не видит.
        #if DEBUG
        DisclosureGroup(L("Сервер")) {
            field(L("Адрес сервера"), text: $account.server, content: .URL, keyboard: .URL).padding(.top, 6)
        }.font(.system(size: 14)).foregroundStyle(Night.muted).tint(Night.muted)
        #endif
    }
    func submit() {
        error = nil; note = nil
        let w = who.trimmingCharacters(in: .whitespaces)
        if w.isEmpty { error = L("Введите логин"); return }
        if mode == .register || mode == .reset {
            if password.count < 8 { error = L("Пароль — не короче 8 символов"); return }
            if password != password2 { error = L("Пароли не совпадают"); return }
        }
        if mode == .login && password.isEmpty { error = L("Введите пароль"); return }
        busy = true
        Task {
            defer { busy = false }
            do {
                switch mode {
                case .login: try await account.signIn(login: w, password: password)
                case .register: try await account.register(login: w, email: email.trimmingCharacters(in: .whitespaces), invite: invite, password: password)
                case .forgot: note = try await account.forgot(w); mode = .reset
                case .reset: try await account.reset(login: w, code: code.trimmingCharacters(in: .whitespaces), password: password); note = L("Пароль изменён. Войдите в сервисы заново — их входы были зашифрованы старым паролем.")
                }
                password = ""; password2 = ""; code = ""
                if account.logged { await store.sync() }
            } catch { self.error = error.localizedDescription }
        }
    }

    // MARK: с входом
    @ViewBuilder var panel: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(account.login).font(.system(size: 20, weight: .bold)).foregroundStyle(Night.text)
            Text(account.email.isEmpty ? "" : account.email + (account.emailVerified ? L(" · подтверждена") : L(" · не подтверждена"))).font(.system(size: 13)).foregroundStyle(Night.muted)
            HStack {
                Button { Task { await account.sync() } } label: { HStack { if account.syncing { ProgressView().tint(Night.onAccent) }; Text(L("Синхронизировать")) } }.buttonStyle(PillStyle(primary: true)).disabled(account.syncing)
                if let t = account.lastSync { Text(t.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12)).foregroundStyle(Night.muted) }
            }
            if let e = account.syncError { Text(e).font(.system(size: 13)).foregroundStyle(Color(red: 1, green: 0.45, blue: 0.45)) }
        }.card()
        if !account.emailVerified {
            VStack(alignment: .leading, spacing: 10) {
                Text(L("Подтвердите почту")).font(.system(size: 16, weight: .bold)).foregroundStyle(Night.text)
                Text(account.mailEnabled ? L("Мы отправили код на \(account.email). Без подтверждённой почты пароль не восстановить.") : L("Отправка писем на сервере пока не настроена.")).font(.system(size: 13)).foregroundStyle(Night.meta)
                if account.mailEnabled {
                    field(L("Код из письма"), text: $code, content: .oneTimeCode, keyboard: .numberPad)
                    HStack {
                        Button(L("Подтвердить")) { run("verify") { try await account.verifyEmail(code.trimmingCharacters(in: .whitespaces)); code = ""; note = L("Почта подтверждена") } }.buttonStyle(PillStyle(primary: true, busy: working == "verify"))
                        Button(L("Прислать ещё раз")) { run("resend") { try await account.resend(); note = L("Код отправлен") } }.buttonStyle(PillStyle(busy: working == "resend"))
                    }
                }
            }.card()
        }
        VStack(alignment: .leading, spacing: 10) {
            Text(L("Устройства")).font(.system(size: 16, weight: .bold)).foregroundStyle(Night.text)
            Button { scanLogin = true } label: {
                Label(L("Сканировать QR-код входа"), systemImage: "qrcode.viewfinder")
            }.buttonStyle(PillStyle())
            ForEach(account.devices) { dev in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(dev.name + (dev.current ? L(" · это устройство") : "")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Night.text)
                        Text(L("Был в сети ") + dev.last.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12)).foregroundStyle(Night.muted)
                    }
                    Spacer()
                    if !dev.current { Button(L("Отключить")) { run("dev-\(dev.id)") { try await account.removeDevice(dev.id) } }.buttonStyle(PillStyle(busy: working == "dev-\(dev.id)")) }
                }
            }
        }.card()
        VStack(alignment: .leading, spacing: 10) {
            Button(changing ? L("Отмена") : L("Сменить пароль")) { changing.toggle(); error = nil }.buttonStyle(PillStyle())
            if changing {
                secure(L("Текущий пароль"), text: $oldPassword, content: .password)
                secure(L("Новый пароль"), text: $password, content: .newPassword)
                secure(L("Повторите новый пароль"), text: $password2, content: .newPassword)
                Button(L("Сохранить пароль")) {
                    if password.count < 8 { error = L("Пароль — не короче 8 символов"); return }
                    if password != password2 { error = L("Пароли не совпадают"); return }
                    run("password") { try await account.changePassword(old: oldPassword, new: password); oldPassword = ""; password = ""; password2 = ""; changing = false; note = L("Пароль изменён. На других устройствах войдите в аккаунт заново.") }
                }.buttonStyle(PillStyle(primary: true, busy: working == "password"))
            }
        }.card()
        HStack {
            Button(L("Выйти")) { run("out") { await account.signOut() } }.buttonStyle(PillStyle(busy: working == "out"))
            Button(L("Выйти на всех устройствах")) { confirmAll = true }.buttonStyle(PillStyle(busy: working == "out-all"))
        }
        .confirmationDialog(L("Выйти из аккаунта Yoru на всех устройствах?"), isPresented: $confirmAll, titleVisibility: .visible) {
            Button(L("Выйти везде"), role: .destructive) { run("out-all") { await account.signOut(all: true) } }
        } message: { Text(L("Входы в сервисы на устройствах останутся, а синхронизация остановится до нового входа.")) }
        Text(L("Выход из аккаунта Yoru не выходит из Anime 365, MangaLib и Com-X на этом устройстве.")).font(.system(size: 12)).foregroundStyle(Night.muted)
    }
    func run(_ key: String = "", _ f: @escaping () async throws -> Void) {
        error = nil; note = nil; busy = true; working = key
        Task { defer { busy = false; working = nil }; do { try await f() } catch { self.error = error.localizedDescription } }
    }
    func field(_ title: String, text: Binding<String>, content: UITextContentType, keyboard: UIKeyboardType = .default) -> some View {
        TextField("", text: text, prompt: Text(title).foregroundStyle(Night.muted))
            .textContentType(content).keyboardType(keyboard).textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12).foregroundStyle(Night.text).background(Night.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Night.stroke))
    }
    func secure(_ title: String, text: Binding<String>, content: UITextContentType) -> some View {
        SecureField("", text: text, prompt: Text(title).foregroundStyle(Night.muted))
            .textContentType(content).textInputAutocapitalization(.never).autocorrectionDisabled()
            .padding(12).foregroundStyle(Night.text).background(Night.surface, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(Night.stroke))
    }
}

extension View {
    func card() -> some View {
        frame(maxWidth: .infinity, alignment: .leading).padding(14).background(Night.panel, in: RoundedRectangle(cornerRadius: 16)).overlay(RoundedRectangle(cornerRadius: 16).stroke(Night.stroke))
    }
}

// Подпись запросов в домашней сети: те же вычисления, что у сервера и других версий приложения.
struct LanSign {
    let key: String, sign: String, headers: [(String, String)]
    init(token: String, path: String, body: Data) {
        let key = Self.hex(Data(SHA256.hash(data: Data(token.utf8))))
        let ts = String(Int64(Date().timeIntervalSince1970 * 1000))
        let sign = Self.hmac(key, Data("\(ts)\n\(path)\n".utf8) + body)
        self.key = key; self.sign = sign
        headers = [("X-Yoru-Device", Self.hex(Data(SHA256.hash(data: Data(key.utf8))))), ("X-Yoru-Time", ts), ("X-Yoru-Sign", sign)]
    }
    func proofOK(code: Int, body: Data, proof: String?) -> Bool {
        guard let proof else { return false }
        let want = Self.hmac(key, Data("\(sign)\n\(code)\n".utf8) + body)
        return want.count == proof.count && zip(want.utf8, proof.utf8).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }
    static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }
    static func hmac(_ key: String, _ msg: Data) -> String {
        hex(Data(HMAC<SHA256>.authenticationCode(for: msg, using: SymmetricKey(data: Data(key.utf8)))))
    }
}
