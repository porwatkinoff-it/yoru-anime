import Foundation

// Язык берётся из настроек телефона: русский или английский (все остальные языки видят английский).
// Русская фраза в коде — ключ; перевод лежит в i18n/en.json, общем с Android. Вставки в ключе записаны как {}.
enum Lang {
    static let english = Bundle.main.preferredLocalizations.first?.hasPrefix("ru") != true
    static let locale = Locale(identifier: english ? "en_GB" : "ru_RU")
    private static let words: [String: String] = {
        guard english, let url = Bundle.main.url(forResource: "en", withExtension: "json"), let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: String].self, from: data)) ?? [:]
    }()
    static func text(_ key: String, _ args: [String] = []) -> String {
        let core = key.trimmingCharacters(in: .whitespacesAndNewlines)
        // Пробелы по краям остаются, как были в русской фразе.
        var out = english ? words[core].flatMap { w in key.range(of: core).map { key.replacingCharacters(in: $0, with: w) } } ?? key : key
        guard !args.isEmpty else { return out }
        let parts = out.components(separatedBy: "{}"); out = parts[0]
        for (i, part) in parts.dropFirst().enumerated() { out += (i < args.count ? args[i] : "") + part }
        return out
    }
    // Слова с сервера: «ТВ сериал», «Осень 2026», «5 серия», жанры. В памяти и на сервере они хранятся как пришли.
    static func server(_ s: String) -> String {
        guard english, !s.isEmpty else { return s }
        if let w = words[s] { return w }
        if let m = s.wholeMatch(of: /(.*?)(\d[\d.,\-–]*) серия(.*)/) { return "\(m.1)Episode \(m.2)\(m.3)" }
        if let m = s.wholeMatch(of: /Глава (\d.*)/) { return "Chapter \(m.1)" }
        if let m = s.wholeMatch(of: /(\S+) (\d{4})/), let w = words[String(m.1)] { return "\(w) \(m.2)" }
        return s
    }
    static func title(_ titles: [String: String]) -> String? { english ? titles["en"] ?? titles["romaji"] ?? titles["ru"] : titles["ru"] ?? titles["romaji"] }
    static func decimal(_ s: String) -> String { english ? s : s.replacingOccurrences(of: ".", with: ",") }
}
struct Phrase: ExpressibleByStringInterpolation {
    var key = "", args: [String] = []
    init(stringLiteral value: String) { key = value }
    init(stringInterpolation i: StringInterpolation) { key = i.key; args = i.args }
    struct StringInterpolation: StringInterpolationProtocol {
        var key = "", args: [String] = []
        init(literalCapacity: Int, interpolationCount: Int) {}
        mutating func appendLiteral(_ s: String) { key += s }
        mutating func appendInterpolation<T>(_ value: T) { key += "{}"; args.append("\(value)") }
    }
}
func L(_ phrase: Phrase) -> String { Lang.text(phrase.key, phrase.args) }
