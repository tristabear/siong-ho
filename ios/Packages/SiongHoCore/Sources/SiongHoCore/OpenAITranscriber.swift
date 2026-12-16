import Foundation

public enum TranscriptionError: LocalizedError, Equatable {
    case invalidKey
    case quotaExceeded
    case rateLimited
    case fileTooLarge
    case server(Int, String)
    case network(String)
    case badResponse

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "OpenAI API 金鑰無效，請到設定重新輸入。"
        case .quotaExceeded: return "OpenAI 帳號的額度用完了，請到 OpenAI 帳務頁面加值。"
        case .rateLimited: return "OpenAI 目前太忙，請稍等一下再試。"
        case .fileTooLarge: return "影片太長了，聲音檔超過 OpenAI 的 25 MB 上限。請剪短一點再試。"
        case .server(let code, _): return "OpenAI 回傳錯誤（\(code)），請稍後再試。"
        case .network: return "連不上 OpenAI，請檢查網路連線。"
        case .badResponse: return "OpenAI 的回應無法讀取，請稍後再試。"
        }
    }
}

/// transcribe.py's transcribe_text(): the user's own key (BYOK, DECISIONS.md
/// #8) sent straight from the phone to OpenAI. Nothing goes through any
/// server of ours.
public struct OpenAITranscriber: Sendable {
    public static let defaultModel = "gpt-transcribe"
    public static let maxUploadBytes = 25 * 1024 * 1024

    let apiKey: String
    let model: String
    let session: URLSession
    let endpoint: URL

    public init(apiKey: String, model: String = defaultModel, session: URLSession = .shared,
                endpoint: URL = URL(string: "https://api.openai.com/v1/audio/transcriptions")!) {
        self.apiKey = apiKey
        self.model = model
        self.session = session
        self.endpoint = endpoint
    }

    public func transcribe(audio: URL, prompt: String) async throws -> String {
        let audioData = try Data(contentsOf: audio)
        if audioData.count > Self.maxUploadBytes { throw TranscriptionError.fileTooLarge }

        let boundary = "siongho-\(UUID().uuidString)"
        var body = Data()
        func field(_ name: String, _ value: String) {
            body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8)
        }
        field("model", model)
        field("language", "zh")
        field("prompt", prompt)
        field("response_format", "json")
        body += Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.m4a\"\r\nContent-Type: audio/mp4\r\n\r\n".utf8)
        body += audioData
        body += Data("\r\n--\(boundary)--\r\n".utf8)

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 600
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")

        let data: Data, response: URLResponse
        do {
            (data, response) = try await session.upload(for: request, from: body)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as URLError where error.code == .cancelled {
            throw CancellationError()
        } catch {
            throw TranscriptionError.network(error.localizedDescription)
        }

        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Self.error(status: status, body: data) }
        struct Reply: Decodable { let text: String }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw TranscriptionError.badResponse
        }
        return reply.text
    }

    static func error(status: Int, body: Data) -> TranscriptionError {
        struct Envelope: Decodable { struct E: Decodable { let code: String?; let message: String? }; let error: E? }
        let envelope = try? JSONDecoder().decode(Envelope.self, from: body)
        switch status {
        case 401: return .invalidKey
        case 413: return .fileTooLarge
        case 429:
            return envelope?.error?.code == "insufficient_quota" ? .quotaExceeded : .rateLimited
        default:
            return .server(status, envelope?.error?.message ?? "")
        }
    }

    /// The web app's check: OpenAI keys start with "sk-".
    public static func looksLikeKey(_ key: String) -> Bool {
        key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("sk-")
    }
}
