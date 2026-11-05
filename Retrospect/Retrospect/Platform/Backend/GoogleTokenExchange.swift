import Foundation

extension Session.GoogleOAuthAttempt {
    func tokenRequest(code: String) throws -> URLRequest {
        var url = URLComponents()
        url.scheme = "https"
        url.host = "oauth2.googleapis.com"
        url.path = "/token"
        guard let endpoint = url.url else { throw Session.GoogleOAuthError.unavailable }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        let fields = [
            ("client_id", configuration.clientID), ("redirect_uri", configuration.redirectURI),
            ("grant_type", "authorization_code"), ("code", code), ("code_verifier", verifier),
        ]
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        request.httpBody = Data(fields.map { key, value in
            key + "=" + (value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")
        }.joined(separator: "&").utf8)
        return request
    }
}

extension Backend {
    /// Google OAuth is an identity-provider exchange, separate from the app backend.
    struct GoogleTokenExchange {
        let network: URLSession

        init(network: URLSession = .shared) { self.network = network }

        func idToken(for attempt: Session.GoogleOAuthAttempt, code: String) async throws -> String {
            let (data, response) = try await network.data(for: attempt.tokenRequest(code: code))
            guard let response = response as? HTTPURLResponse, response.statusCode == 200 else {
                throw Session.GoogleOAuthError.invalidResponse
            }
            struct Token: Decodable {
                let idToken: String
                enum CodingKeys: String, CodingKey { case idToken = "id_token" }
            }
            let token = try JSONDecoder().decode(Token.self, from: data).idToken
            guard !token.isEmpty else { throw Session.GoogleOAuthError.invalidResponse }
            return token
        }
    }
}
