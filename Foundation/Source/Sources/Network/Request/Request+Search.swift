import Foundation

public enum SearchRequestError: Error, Equatable {
    case unsupported
    case notFound
    case invalidResponse
    case rejected(status: Int)
}

@available(iOS 15, macOS 12, *)
public extension Network {
    func searchNotes(query: String, limit: Int, untilId: String?) async throws -> NoteFetchResult<[NMNote]> {
        var body: [String: Any] = ["query": query, "limit": limit]
        if let untilId { body["untilId"] = untilId }
        let data = try await searchData(target: .notes_search, body: body)
        guard let objects = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw SearchRequestError.invalidResponse
        }
        let page = decodeNoteArray(objects)
        guard page.result.count == objects.count else { throw SearchRequestError.invalidResponse }
        return page
    }

    func searchNotesByTag(tag: String, limit: Int, untilId: String?) async throws -> NoteFetchResult<[NMNote]> {
        var normalized = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("#") { normalized.removeFirst() }
        var body: [String: Any] = ["tag": normalized, "limit": limit]
        if let untilId { body["untilId"] = untilId }
        let data = try await searchData(target: .notes_search_by_tag, body: body)
        guard let objects = try JSONSerialization.jsonObject(with: data) as? [Any] else {
            throw SearchRequestError.invalidResponse
        }
        let page = decodeNoteArray(objects)
        guard page.result.count == objects.count else { throw SearchRequestError.invalidResponse }
        return page
    }

    func searchUsers(query: String, limit: Int, offset: Int) async throws -> [NMUserLite] {
        let data = try await searchData(target: .users_search, body: [
            "query": query, "limit": limit, "offset": offset, "detail": false,
        ])
        return try JSONDecoder().decode([NMUserLite].self, from: data)
    }

    func searchExactUser(username: String, host: String?) async throws -> NoteFetchResult<NMUserDetails?> {
        var body: [String: Any] = ["username": username]
        if let host, host.caseInsensitiveCompare(base.host ?? "") != .orderedSame { body["host"] = host }
        let data = try await searchData(target: .user_show, body: body)
        let result = searchNoteWithUserDetailed(data: data)
        guard result.result != nil else { throw SearchRequestError.invalidResponse }
        return result
    }

    private func searchData(target: RequestTarget, body: [String: Any]) async throws -> Data {
        try Task.checkCancellation()
        // The app activates and destroys account credentials on the main thread.
        let request = try await MainActor.run {
            // A destroyed account must not retry its query anonymously.
            guard !credential.isEmpty else { throw CancellationError() }
            return makeAPIRequest(for: target)
        }
        try Task.checkCancellation()
        var payload = request
        injectBodyForPost(for: &payload, with: body)
        let session = URLSession(configuration: .ephemeral, delegate: SearchRedirectPolicy(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (data, response) = try await session.data(for: payload)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else { throw SearchRequestError.invalidResponse }
        return try Self.validateSearchResponse(data, status: response.statusCode, target: target)
    }
}

extension Network {
    static func validateSearchResponse(_ data: Data, status: Int, target: RequestTarget) throws -> Data {
        // Read the code independently of optional/version-dependent error fields.
        struct Envelope: Decodable {
            struct Detail: Decodable { let code: String }
            let error: Detail
        }
        let code = (try? JSONDecoder().decode(Envelope.self, from: data))?.error.code
        if target == .user_show, code == "NO_SUCH_USER" { throw SearchRequestError.notFound }
        if code == "UNAVAILABLE" || code == "ROLE_PERMISSION_DENIED" || code == "NO_SUCH_ENDPOINT"
            || (code == nil && (status == 404 || status == 405 || status == 501))
        {
            throw SearchRequestError.unsupported
        }
        guard (200 ..< 300).contains(status), code == nil else { throw SearchRequestError.rejected(status: status) }
        return data
    }
}

// Search text and account credentials must never be forwarded to a different origin.
private final class SearchRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
        newRequest _: URLRequest, completionHandler: @escaping (URLRequest?) -> Void,
    ) {
        completionHandler(nil)
    }
}
