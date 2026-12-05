import ClerkKit
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

struct ServiceError: LocalizedError {
    var status: Int? = nil
    let message: String
    var errorDescription: String? { message }
}

@MainActor
enum API {
    static let base = URL(
        string: Bundle.main.object(forInfoDictionaryKey: "EidolaAPIBaseURL") as? String ?? "https://api.eidola.io/api")!
    private struct Detail: Decodable { let error: String }
    private struct Uploaded: Decodable { let url: URL }
    private struct Acknowledgement: Decodable {}

    private static func request(_ path: String, query: [String: String], method: String) async throws -> URLRequest {
        var url = base
        for part in path.split(separator: "/") { url.appendPathComponent(String(part)) }
        var parts = URLComponents(url: url, resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let endpoint = parts.url else {
            throw ServiceError(message: "Sign in to continue.")
        }
        var request = URLRequest(url: endpoint)
        request.httpMethod = method
        request.cachePolicy = .reloadIgnoringLocalCacheData
        #if targetEnvironment(simulator)
        if ProcessInfo.processInfo.environment["EIDOLA_UI_RESPONSES"] != nil { return request }
        #endif
        if let token = try await Clerk.shared.auth.getToken() {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        } else if method != "GET" { throw ServiceError(message: "Sign in to continue.") }
        return request
    }

    private static func send<T: Decodable>(_ request: URLRequest) async throws -> T {
        #if targetEnvironment(simulator)
        // UI tests can exercise authenticated mutations without contacting the live service.
        if let fixtures = ProcessInfo.processInfo.environment["EIDOLA_UI_RESPONSES"] {
            let routes = try JSONSerialization.jsonObject(with: Data(fixtures.utf8)) as? [String: Any]
            let key = (request.httpMethod ?? "GET") + " " + (request.url?.path ?? "")
            guard let fixture = routes?[key] else { throw ServiceError(message: "Missing simulator fixture for " + key) }
            return try JSONDecoder().decode(T.self, from: JSONSerialization.data(withJSONObject: fixture))
        }
        #endif
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let detail = try? JSONDecoder().decode(Detail.self, from: data)
            throw ServiceError(status: (response as? HTTPURLResponse)?.statusCode, message: detail?.error ?? "Eidola could not complete the request.")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    static func fetch<T: Decodable>(_ path: String, _ query: [String: String] = [:]) async throws -> T {
        try await send(request(path, query: query, method: "GET"))
    }

    static func write<T: Decodable>(_ path: String, _ body: [String: Any] = [:], method: String = "POST") async throws
        -> T
    {
        var req = try await request(path, query: [:], method: method)
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(req)
    }
    static func change(_ path: String, _ body: [String: Any] = [:], method: String = "POST") async throws {
        let _: Acknowledgement = try await write(path, body, method: method)
    }

    static func upload(_ jpeg: Data) async throws -> URL {
        let boundary = UUID().uuidString
        var req = try await request("upload", query: [:], method: "POST")
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var data = Data(
            "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"discovery.jpg\"\r\nContent-Type: image/jpeg\r\n\r\n"
                .utf8)
        data.append(jpeg)
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        req.httpBody = data
        let result: Uploaded = try await send(req)
        return result.url
    }
}
