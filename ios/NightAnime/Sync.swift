import Foundation
import Network

// Общая история просмотра в том же формате, что у Android и ТВ (State.java):
// побеждает более свежая запись по отметке времени, просмотренные серии объединяются.
// Токен Anime 365 в обмен не попадает.
enum HistoryState {
    static var d: UserDefaults { .standard }
    static func now() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }
    static func savePosition(_ key: String, _ value: Int) { d.set(value, forKey: key); d.set(now(), forKey: "ts-" + key) }
    static func int64(_ key: String) -> Int64 { (d.object(forKey: key) as? NSNumber)?.int64Value ?? 0 }
    static func number(_ any: Any?) -> Int64 { (any as? NSNumber)?.int64Value ?? 0 }
    // Объекты с сайта содержат null, а UserDefaults такие словари не принимает — храним их как JSON.
    static func storeJSON(_ value: Any?, _ key: String) { d.set(value.flatMap { try? JSONSerialization.data(withJSONObject: $0) }, forKey: key) }
    static func loadJSON(_ key: String) -> Any? { d.data(forKey: key).flatMap { try? JSONSerialization.jsonObject(with: $0) } }

    static func export() -> [String: Any] {
        var o: [String: Any] = ["v": 1]
        for k in ["favorites", "history"] {
            let items = (d.array(forKey: k) as? [Data] ?? []).compactMap { try? JSONSerialization.jsonObject(with: $0) }
            o[k] = ["t": int64("t-" + k), "items": items]
        }
        var series: [String: Any] = [:], done: [Int] = [], positions: [String: Any] = [:]
        for (k, v) in d.dictionaryRepresentation() {
            if k.hasPrefix("done-"), (v as? Bool) == true, let id = Int(k.dropFirst(5)) { done.append(id) }
            else if k.hasPrefix("last-"), let sid = Optional(String(k.dropFirst(5))) { series[sid] = ["last": number(v), "tr": d.string(forKey: "tr-" + sid) ?? "", "t": int64("stamp-" + sid)] }
            else if k.hasPrefix("position-") { positions[k] = ["v": number(v), "t": int64("ts-" + k)] }
        }
        o["series"] = series; o["done"] = done; o["positions"] = positions
        if let item = loadJSON("lp-item") {
            o["lastPlay"] = ["item": item, "episode": loadJSON("lp-episode") ?? [:], "translation": loadJSON("lp-translation") ?? [:], "t": int64("lp-t")]
        }
        return o
    }

    @MainActor static func merge(_ i: [String: Any], into store: AnimeStore) {
        for k in ["favorites", "history"] {
            // Свежий список побеждает; пустой список (например, на новом телефоне) берётся с другого устройства.
            let localEmpty = (d.array(forKey: k) ?? []).isEmpty
            guard let l = i[k] as? [String: Any], let items = l["items"] as? [[String: Any]], number(l["t"]) > int64("t-" + k) || (localEmpty && !items.isEmpty) else { continue }
            let parsed = items.map(AnimeItem.init)
            d.set(parsed.map(\.raw), forKey: k); d.set(max(number(l["t"]), int64("t-" + k)), forKey: "t-" + k)
            if k == "favorites" { store.favorites = parsed } else { store.history = parsed }
        }
        for (sid, value) in i["series"] as? [String: Any] ?? [:] {
            guard let s = value as? [String: Any], number(s["t"]) > int64("stamp-" + sid) else { continue }
            d.set(Int(number(s["last"])), forKey: "last-" + sid)
            if let tr = s["tr"] as? String, !tr.isEmpty { d.set(tr, forKey: "tr-" + sid) }
            d.set(number(s["t"]), forKey: "stamp-" + sid)
        }
        for id in i["done"] as? [Any] ?? [] { d.set(true, forKey: "done-\(number(id))") }
        for (k, value) in i["positions"] as? [String: Any] ?? [:] {
            guard k.hasPrefix("position-"), let p = value as? [String: Any], number(p["t"]) > int64("ts-" + k) else { continue }
            d.set(Int(number(p["v"])), forKey: k); d.set(number(p["t"]), forKey: "ts-" + k)
        }
        if let lp = i["lastPlay"] as? [String: Any], number(lp["t"]) > int64("lp-t"), let item = lp["item"] {
            storeJSON(item, "lp-item"); storeJSON(lp["episode"] ?? [:], "lp-episode"); storeJSON(lp["translation"] ?? [:], "lp-translation"); d.set(number(lp["t"]), forKey: "lp-t")
        }
        store.objectWillChange.send()
    }
}

// Ищет сервис в домашней сети по Bonjour (домашний сервер Yoru объявляет _yoru-sync._tcp).
// Синхронизация с приставкой через _nightanime._tcp отключена в 2.3.12: история идёт через аккаунт Yoru.
enum Bonjour {
    static func find(_ type: String) async -> NWEndpoint? {
        await withCheckedContinuation { (c: CheckedContinuation<NWEndpoint?, Never>) in
            let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: .tcp)
            var finished = false
            let finish: (NWEndpoint?) -> Void = { e in guard !finished else { return }; finished = true; browser.cancel(); c.resume(returning: e) }
            browser.browseResultsChangedHandler = { results, _ in if let r = results.first { finish(r.endpoint) } }
            browser.stateUpdateHandler = { if case .failed = $0 { finish(nil) } }
            browser.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { finish(nil) }
        }
    }
}
