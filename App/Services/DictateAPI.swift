import Foundation
#if os(iOS) && !KEYBOARD_EXTENSION
import UIKit
#endif

// Client for POST https://taoslite.com/api/dictate.
// Contract: docs/dictate/CLAUDE.md → "API contract" in xdrabbit/taos-lite (PR #145).
// Field names below are copied from that section; change them only with it.

enum DictateStyle: String, CaseIterable, Identifiable, Codable {
    case formal, professional, conversational, casual, romantic, verbatim
    var id: String { rawValue }
    var label: String { L("style.\(rawValue)") }
}

/// The SHAPE of the text (contract "Format"), separate from the style (tone).
enum DictateFormat: String, CaseIterable, Identifiable, Codable {
    case text, list, email, markdown, bullets
    var id: String { rawValue }
    var label: String { L("format.\(rawValue)") }
    var symbol: String {
        switch self {
        case .text: return "text.alignleft"
        case .list: return "checklist"
        case .email: return "envelope"
        case .markdown: return "number"
        case .bullets: return "list.bullet"
        }
    }
}

struct Language: Identifiable, Hashable {
    let code: String   // catalog code (Whisper's), never a display name
    var id: String { code }
    var label: String { L("lang.\(code)") }

    /// A short, deliberate list. Every code exists in taos-lite's lib/languages/catalog.ts.
    static let all: [Language] = ["en", "es", "fr", "pt", "it", "de"].map(Language.init)
    static func named(_ code: String) -> Language { all.first { $0.code == code } ?? Language(code: "en") }
}

/// Response of a speak (1 or 2b) or re-style (3) request.
struct DictateResult: Decodable, Equatable {
    let raw: String
    let styled: String
    let style: String
    let lang: String
    let format: String?
    let chunks: Int?
    let lost: Int?
}

/// Response of an earlier chunk (2a).
struct ChunkResponse: Decodable {
    struct Chunk: Decodable { let index: Int; let text: String; let ms: Int }
    let chunk: Chunk
}

/// One entry of `prior` on the last chunk.
enum PriorChunk: Encodable {
    case text(String, ms: Int)
    case lost(ms: Int)

    private enum K: String, CodingKey { case text, lost, ms }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case let .text(t, ms): try c.encode(t, forKey: .text); try c.encode(ms, forKey: .ms)
        case let .lost(ms): try c.encode(true, forKey: .lost); try c.encode(ms, forKey: .ms)
        }
    }
}

/// Live notes: one heard piece (contract §5).
struct LivePieceResult: Decodable, Equatable {
    let heard: String
    let heardLang: String
    let text: String
    let textLang: String
}

/// Live notes: the end-of-session summary (contract §6).
struct LiveSummaryResult: Decodable, Equatable {
    let title: String
    let summary: String
    let points: [String]
}

private struct OK: Decodable { let ok: Bool? }

struct DecodeResult: Decodable, Equatable {
    let raw: String
    let cleaned: String
    let translation: String
    let notes: [String]
    let sourceLanguage: String?
    /// A long message's gist, in the reader's language (absent for short ones).
    let summary: String?
    /// What the writer asks of the reader.
    let asks: [String]?
}

enum DictateError: LocalizedError, Equatable {
    case nothingHeard            // 422
    case notAvailable            // 404
    case signedOut               // 401 after one refresh
    case server(Int, String)     // anything else with a message
    case network(String)

    var errorDescription: String? {
        switch self {
        case .nothingHeard: return L("error.nothing_heard")
        case .notAvailable: return L("error.not_available")
        case .signedOut: return L("error.signed_out")
        case let .server(_, msg): return msg
        case let .network(msg): return msg
        }
    }

    /// Contract: retry once on 502/504 and network failures, never on 4xx.
    var retryable: Bool {
        switch self {
        case .network: return true
        case let .server(code, _): return code == 502 || code == 504
        default: return false
        }
    }
}

/// Supplies a fresh access token; `forceRefresh` after a 401.
protocol TokenProvider: Sendable {
    func accessToken(forceRefresh: Bool) async throws -> String
}

struct DictateAPI {
    let tokens: TokenProvider
    var session: URLSession = .shared

    // MARK: Requests

    /// 1. One recording, or 2b. the last chunk of a long one (when `prior` is non-nil).
    func speak(audio: URL?, source: String, style: DictateStyle, target: String?, format: DictateFormat = .text,
               prior: [PriorChunk]? = nil, chunkIndex: Int? = nil, chunkMs: Int? = nil) async throws -> DictateResult {
        var form = MultipartForm()
        if let audio { try form.addFile(name: "audio", url: audio) }
        form.add("source", source)
        form.add("style", style.rawValue)
        if format != .text { form.add("format", format.rawValue) }
        form.add("target", target ?? "same")
        form.addWords()
        form.addDialects()
        if let prior {
            let json = try JSONEncoder().encode(prior)
            form.add("prior", String(decoding: json, as: UTF8.self))
            if let chunkIndex { form.add("chunk_index", String(chunkIndex)) }
            if let chunkMs { form.add("chunk_ms", String(chunkMs)) }
        }
        return try await send(form: form, timeout: prior == nil ? 200 : 280)
    }

    /// 2a. An earlier chunk: transcribe only.
    func chunk(audio: URL, source: String, index: Int, ms: Int) async throws -> ChunkResponse {
        var form = MultipartForm()
        try form.addFile(name: "audio", url: audio)
        form.add("source", source)
        form.add("chunk_part", "1")
        form.addWords()
        form.addDialects()
        form.add("chunk_index", String(index))
        form.add("chunk_ms", String(ms))
        return try await send(form: form, timeout: 210)
    }

    /// 3. Same words, another style or language.
    func restyle(raw: String, style: DictateStyle, source: String, target: String?,
                 format: DictateFormat = .text) async throws -> DictateResult {
        try await send(json: ["raw": raw, "style": style.rawValue, "source": source, "target": target ?? "same",
                              "format": format.rawValue,
                              "words": SharedPrefs.words, "dialects": SharedPrefs.dialects], timeout: 160)
    }

    /// 4. Decoder.
    func decode(raw: String, reader: String, other: String) async throws -> DecodeResult {
        try await send(json: ["mode": "decode", "raw": raw, "reader": reader, "other": other,
                              "words": SharedPrefs.words, "dialects": SharedPrefs.dialects], timeout: 90)
    }

    /// 5. Live notes: one piece of a room, cut at a pause.
    func live(audio: URL, mine: String, theirs: String, context: String) async throws -> LivePieceResult {
        var form = MultipartForm()
        try form.addFile(name: "audio", url: audio)
        form.add("mode", "live")
        form.add("mine", mine)
        form.add("theirs", theirs)
        if !context.isEmpty { form.add("context", String(context.suffix(600))) }
        form.addWords()
        form.addDialects()
        return try await send(form: form, timeout: 90)
    }

    /// 6. Live notes: title, summary and key points, written for `reader`.
    func summarize(transcript: String, reader: String) async throws -> LiveSummaryResult {
        try await send(json: ["mode": "summarize", "raw": String(transcript.suffix(60_000)), "reader": reader],
                       timeout: 120)
    }

    /// Keep one Live line in the TAOS saved store (shows at taoslite.com/live/saved). Text only.
    func saveLiveLine(_ body: [String: Any]) async throws {
        let url = URL(string: "/api/live/saved/lines", relativeTo: TaosConfig.dictateURL)!.absoluteURL
        let _: OK = try await send(json: body, timeout: 20, url: url)
    }

    /// Delete this account and everything it owns on TAOS (POST /api/account/delete).
    /// The body is the server's half of "are you sure"; the screen asks first.
    func deleteAccount() async throws {
        struct Deleted: Decodable { let deleted: Bool? }
        let url = URL(string: "/api/account/delete", relativeTo: TaosConfig.dictateURL)!.absoluteURL
        let reply: Deleted = try await send(json: ["confirm": "DELETE"], timeout: 60, url: url)
        guard reply.deleted == true else { throw DictateError.server(0, L("delete.failed")) }
    }

    // MARK: Transport

    /// Read aloud: the TAOS voice for `text` (POST /api/tts, the website's speech
    /// route; same bearer token). MP3 bytes. `lang` picks the voice's language.
    func speech(text: String, lang: String?) async throws -> Data {
        let url = URL(string: "/api/tts", relativeTo: TaosConfig.dictateURL)!.absoluteURL
        var body: [String: Any] = ["text": text, "engine": "openai"]
        if let lang { body["targetLanguage"] = lang; body["sourceLanguage"] = lang }
        let json = try JSONSerialization.data(withJSONObject: body)
        let work = await BackgroundWork.begin()
        defer { Task { await BackgroundWork.end(work) } }
        let configure: (inout URLRequest) -> Void = { req in
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = json
        }
        var (data, status) = try await raw(timeout: 60, url: url, forceRefresh: false, configure: configure)
        if status == 401 {
            (data, status) = try await raw(timeout: 60, url: url, forceRefresh: true, configure: configure)
            if status == 401 { throw DictateError.signedOut }
        }
        guard (200..<300).contains(status) else { throw Self.error(status: status, data: data) }
        return data
    }

    private func send<T: Decodable>(form: MultipartForm, timeout: TimeInterval) async throws -> T {
        let body = form.finish()
        return try await perform(timeout: timeout, url: TaosConfig.dictateURL) { req in
            req.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
    }

    private func send<T: Decodable>(json: [String: Any], timeout: TimeInterval,
                                    url: URL = TaosConfig.dictateURL) async throws -> T {
        let body = try JSONSerialization.data(withJSONObject: json)
        return try await perform(timeout: timeout, url: url) { req in
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = body
        }
    }

    /// One attempt with 401 → refresh → retry once, plus one retry on 502/504/network.
    private func perform<T: Decodable>(timeout: TimeInterval, url: URL,
                                       configure: (inout URLRequest) -> Void) async throws -> T {
        // Leaving TAOS mid-request (to paste in Messages) used to freeze the app and lose
        // the answer; the server logs showed the same recording sent again minutes later.
        // Ask iOS for time to finish.
        let work = await BackgroundWork.begin()
        defer { Task { await BackgroundWork.end(work) } }
        do {
            return try await attempt(timeout: timeout, url: url, configure: configure)
        } catch let e as DictateError where e.retryable {
            return try await attempt(timeout: timeout, url: url, configure: configure)
        }
    }

    private func attempt<T: Decodable>(timeout: TimeInterval, url: URL,
                                       configure: (inout URLRequest) -> Void) async throws -> T {
        var (data, status) = try await raw(timeout: timeout, url: url, forceRefresh: false, configure: configure)
        if status == 401 {
            (data, status) = try await raw(timeout: timeout, url: url, forceRefresh: true, configure: configure)
            if status == 401 { throw DictateError.signedOut }
        }
        guard (200..<300).contains(status) else { throw Self.error(status: status, data: data) }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw DictateError.server(status, L("error.bad_reply"))
        }
    }

    private func raw(timeout: TimeInterval, url: URL, forceRefresh: Bool,
                     configure: (inout URLRequest) -> Void) async throws -> (Data, Int) {
        let token: String
        do { token = try await tokens.accessToken(forceRefresh: forceRefresh) }
        catch let e as DictateError { throw e }
        catch { throw DictateError.signedOut }
        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        configure(&req)
        do {
            let (data, resp) = try await session.data(for: req)
            return (data, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw DictateError.network(L("error.network"))
        }
    }

    private static func error(status: Int, data: Data) -> DictateError {
        switch status {
        case 422: return .nothingHeard
        case 404: return .notAvailable
        default:
            let msg = (try? JSONDecoder().decode([String: String].self, from: data))?["error"]
            return .server(status, msg.map(inOurLanguage) ?? String(format: L("error.http"), status))
        }
    }
}

/// The server writes some messages in both languages, "English · Español" (the daily
/// limit, 2026-12-11). Show the half that matches the phone.
func inOurLanguage(_ message: String) -> String {
    let halves = message.components(separatedBy: " · ")
    guard halves.count == 2 else { return message }
    let spanish = Locale.preferredLanguages.first?.hasPrefix("es") ?? false
    return halves[spanish ? 1 : 0]
}

/// Minimal multipart/form-data builder.
struct MultipartForm {
    let boundary = "taos-\(UUID().uuidString)"
    private var data = Data()
    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    mutating func add(_ name: String, _ value: String) {
        data.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
    }

    /// The contract asks for a filename and type that match the audio: `audio.m4a` / `audio/mp4`.
    /// "Our words", as the JSON string the contract asks for. Omitted when empty.
    mutating func addWords() {
        let words = SharedPrefs.words
        guard !words.isEmpty, let json = try? JSONSerialization.data(withJSONObject: words) else { return }
        add("words", String(decoding: json, as: UTF8.self))
    }

    /// Dialects, as the JSON string the contract asks for. Omitted when none set.
    mutating func addDialects() {
        let dialects = SharedPrefs.dialects
        guard !dialects.isEmpty, let json = try? JSONSerialization.data(withJSONObject: dialects) else { return }
        add("dialects", String(decoding: json, as: UTF8.self))
    }

    mutating func addFile(name: String, url: URL) throws {
        let bytes = try Data(contentsOf: url)
        data.append("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"; filename=\"audio.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n")
        data.append(bytes)
        data.append("\r\n")
    }

    func finish() -> Data {
        var out = data
        out.append("--\(boundary)--\r\n")
        return out
    }
}

private extension Data {
    mutating func append(_ s: String) { append(Data(s.utf8)) }
}

/// Extra time from iOS so a request in flight finishes after the user leaves the app
/// (UIApplication.beginBackgroundTask). Nothing on the Mac, where apps aren't frozen.
enum BackgroundWork {
    #if os(iOS) && !KEYBOARD_EXTENSION
    @MainActor static func begin() -> UIBackgroundTaskIdentifier {
        var id = UIBackgroundTaskIdentifier.invalid
        id = UIApplication.shared.beginBackgroundTask(withName: "taos.dictate.request") {
            // Out of time: give it back; the request fails and the caller shows an error.
            UIApplication.shared.endBackgroundTask(id)
            id = .invalid
        }
        return id
    }

    @MainActor static func end(_ id: UIBackgroundTaskIdentifier) {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
    }
    #else
    static func begin() async -> Int { 0 }
    static func end(_ id: Int) async {}
    #endif
}
