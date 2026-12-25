import Foundation

enum KeyProvider: String, CaseIterable {
    case gemini = "Gemini"
    case openRouter = "OpenRouter"
    case soniox = "Soniox"
    
case turboWorker = "Whisper Worker"


    var account: SecretStore.Name {
        switch self {
        case .gemini: .gemini
        case .openRouter: .openrouter
        case .soniox: .soniox
            
case .turboWorker: .turboWorker

        }
    }

    var dashboard: URL {
        switch self {
        case .gemini: URL(string: "https://aistudio.google.com/api-keys")!
        case .openRouter: URL(string: "https://openrouter.ai/settings/keys")!
        case .soniox: URL(string: "https://console.soniox.com/")!
            
case .turboWorker: URL(string: "https://spokenly-gemini-search.nglucas810.workers.dev/turbo/v1")!

        }
    }

    static func cleaned(_ input: String) -> String? {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.utf8.allSatisfy({ (33...126).contains($0) }) else { return nil }
        return value
    }

    func request(key: String) -> URLRequest {
        let endpoint: String
        switch self {
        case .gemini: endpoint = "https://generativelanguage.googleapis.com/v1beta/openai/models"
        case .openRouter: endpoint = "https://openrouter.ai/api/v1/key"
        case .soniox: endpoint = "https://api.soniox.com/v1/models"
            
case .turboWorker: endpoint = "https://spokenly-gemini-search.nglucas810.workers.dev/turbo/v1/models"

        }
        var request = URLRequest(url: URL(string: endpoint)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        return request
    }

    enum Check: Equatable {
        case accepted, rejected, limited, unavailable, offline

        var message: String {
            switch self {
            case .accepted: "Connection successful. Key accepted."
            case .rejected: "Access denied. Check the key and its permissions."
            case .limited: "Too many requests. Try again later."
            case .unavailable: "Couldn’t verify this key. Try again later."
            case .offline: "Couldn’t connect. Check your internet connection."
            }
        }
    }

    func result(status: Int, data: Data) -> Check {
        switch status {
        case 401, 403: return .rejected
        case 429: return .limited
        case 200:
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            let valid: Bool
            switch self {
            case .gemini: valid = json?["data"] is [[String: Any]]
            case .openRouter: valid = json?["data"] is [String: Any]
            case .soniox: valid = json?["models"] is [[String: Any]]
                
case .turboWorker: valid = json?["data"] is [[String: Any]]

            }
            return valid ? .accepted : .unavailable
        default: return .unavailable
        }
    }

    func check(key: String) async -> Check {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request(key: key), delegate: NoRedirects())
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            return result(status: http.statusCode, data: data)
        } catch {
            return .offline
        }
    }
}

private final class NoRedirects: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? {
        nil
    }
}
