import CryptoKit
import Foundation
import Network

/// Your sign-in to one web connector. Kept in the Keychain.
nonisolated struct MCPToken: Codable, Equatable, Sendable {
    var access: String
    var refresh: String?
    var expires: Date?
    var issuer: String
    var clientID: String
    var clientSecret: String?
    var tokenEndpoint: URL
    var resource: String

    /// Needs renewing within a minute.
    func stale(now: Date = .now) -> Bool { expires.map { $0 < now + 60 } ?? false }
}

/// Signing in to a web connector the way the MCP rules describe it (read 26 Nov): find who signs you in, register
/// Bloub there, open your browser, and take the answer on an address only this Mac can reach. OAuth with PKCE.
nonisolated enum MCPAuth {
    typealias Send = Compatible.Send
    static let overNetwork: Send = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    /// An app ID you made yourself, for a service that doesn't let apps sign up (Google).
    struct AppID: Codable, Equatable, Sendable { var id: String; var secret: String }

    static func signIn(server: URL, challenge: String, app: AppID? = nil, rights: [String] = [], send: Send = overNetwork,
                       browse: @escaping @Sendable (URL) async -> Void, wait: Duration = .seconds(300)) async throws -> MCPToken {
        // 1. Which sign-in service does this server name?
        var places = parameter("resource_metadata", in: challenge).flatMap(URL.init).map { [$0] } ?? []
        places += wellKnown("oauth-protected-resource", for: server)
        guard let about = try await first(of: places.filter { secure($0) }, send: send),
              let resource = about["resource"] as? String, covers(resource, server),
              let issuer = (about["authorization_servers"] as? [String])?.first, let issuerURL = URL(string: issuer), secure(issuerURL)
        else { throw MCPError.failed("This server doesn't say how to sign in, in a way Bloub can check.") }
        // Your app ID and its secret go to Google's sign-in and nowhere else.
        if app != nil, issuerURL.host() != "accounts.google.com" { throw MCPError.failed("This server doesn't use Google's sign-in, so your app ID stays here.") }
        // 2. What that service can do.
        var addresses = wellKnown("oauth-authorization-server", for: issuerURL) + wellKnown("openid-configuration", for: issuerURL)
        addresses.append(issuerURL.appending(path: ".well-known/openid-configuration"))
        guard let service = try await first(of: addresses, send: send), let named = service["issuer"] as? String,
              // Google's servers write its name with a closing slash, its sign-in service without.
              named == issuer || (app != nil && named + "/" == issuer),
              (service["code_challenge_methods_supported"] as? [String])?.contains("S256") == true,
              let authorize = endpoint(service, "authorization_endpoint"), let tokens = endpoint(service, "token_endpoint"),
              app == nil || ["oauth2.googleapis.com", "accounts.google.com"].contains(tokens.host() ?? "")
        else { throw MCPError.failed("The sign-in service of this server isn't safe enough for Bloub to use.") }
        let register = endpoint(service, "registration_endpoint")
        guard app != nil || register != nil else {
            throw MCPError.failed("This server only accepts apps that were registered by hand. Bloub can't do that yet.")
        }

        let door = try Door()
        defer { door.close() }
        let redirect = "http://127.0.0.1:\(try await door.open())/callback"
        // 3. Register Bloub there, unless you brought your own app ID.
        let clientID: String, secret: String?
        if let app {
            (clientID, secret) = (app.id, app.secret)
        } else {
            var request = URLRequest(url: register!)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = MCP.data(["client_name": "Bloub", "redirect_uris": [redirect], "application_type": "native",
                                         "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"],
                                         "token_endpoint_auth_method": "none"])
            let (data, response) = try await send(request)
            guard response.statusCode < 300, let client = MCP.object(data), let given = client["client_id"] as? String else {
                throw MCPError.failed("The sign-in service refused to register Bloub.")
            }
            (clientID, secret) = (given, client["client_secret"] as? String)
        }
        // 4. You sign in, in your browser.
        let verifier = random(), state = random()
        var scope = parameter("scope", in: challenge) ?? (about["scopes_supported"] as? [String])?.joined(separator: " ")
        if (service["scopes_supported"] as? [String])?.contains("offline_access") == true, scope?.contains("offline_access") != true {
            scope = [scope, "offline_access"].compactMap { $0 }.joined(separator: " ")
        }
        if app != nil { scope = rights.joined(separator: " ") } // only the rights Google documents for this service
        var query = [("response_type", "code"), ("client_id", clientID), ("redirect_uri", redirect), ("state", state),
                     ("code_challenge", challengeCode(verifier)), ("code_challenge_method", "S256"), ("resource", resource)]
        if let scope, !scope.isEmpty { query.append(("scope", scope)) }
        if app != nil { query += [("access_type", "offline"), ("prompt", "consent")] } // Google's way to stay signed in
        guard var page = URLComponents(url: authorize, resolvingAgainstBaseURL: false) else { throw MCPError.failed("Bad sign-in address.") }
        page.percentEncodedQuery = [page.percentEncodedQuery, form(query)].compactMap { $0 }.joined(separator: "&")
        guard let address = page.url else { throw MCPError.failed("Bad sign-in address.") }
        door.expect(state) // before the browser opens: the answer may be quick
        await browse(address)
        let back = try await door.answer(wait: wait)
        // The answer must come from the service we sent you to.
        let iss = back["iss"]
        if iss != nil || service["authorization_response_iss_parameter_supported"] as? Bool == true, iss != named {
            throw MCPError.failed("The sign-in answer came from somewhere else, so Bloub threw it away.")
        }
        guard let code = back["code"] else { throw MCPError.failed("You were not signed in.") }
        // 5. Trade the answer for the key to the server.
        var fields = [("grant_type", "authorization_code"), ("code", code), ("redirect_uri", redirect),
                      ("client_id", clientID), ("code_verifier", verifier), ("resource", resource)]
        if let secret { fields.append(("client_secret", secret)) }
        return try await token(fields, at: tokens, send: send,
                               keeping: MCPToken(access: "", issuer: named, clientID: clientID, clientSecret: secret, tokenEndpoint: tokens, resource: resource))
    }

    static func refresh(_ old: MCPToken, send: Send = overNetwork) async throws -> MCPToken {
        guard let refresh = old.refresh else { throw MCPError.signInNeeded(challenge: "") }
        var fields = [("grant_type", "refresh_token"), ("refresh_token", refresh), ("client_id", old.clientID), ("resource", old.resource)]
        if let secret = old.clientSecret { fields.append(("client_secret", secret)) }
        return try await token(fields, at: old.tokenEndpoint, send: send, keeping: old)
    }

    private static func token(_ fields: [(String, String)], at url: URL, send: Send, keeping: MCPToken) async throws -> MCPToken {
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = Data(form(fields).utf8)
        let (data, response) = try await send(request)
        guard response.statusCode == 200, let body = MCP.object(data), let access = body["access_token"] as? String else {
            throw MCPError.signInNeeded(challenge: "")
        }
        var token = keeping
        token.access = access
        token.refresh = body["refresh_token"] as? String ?? keeping.refresh
        token.expires = (body["expires_in"] as? NSNumber).map { Date.now + $0.doubleValue }
        return token
    }

    // MARK: Small parts

    static func secure(_ url: URL) -> Bool { ProviderRegistry.address(url.absoluteString) != nil }

    private static func endpoint(_ service: [String: Any], _ name: String) -> URL? {
        (service[name] as? String).flatMap(URL.init).flatMap { $0.scheme == "https" ? $0 : nil }
    }

    /// The key we get is for `resource`; it must be the server you added, or a part of the same site that holds it.
    static func covers(_ resource: String, _ server: URL) -> Bool {
        guard let resource = URL(string: resource), resource.scheme == server.scheme, resource.host() == server.host(),
              resource.port == server.port else { return false }
        let base = resource.path().hasSuffix("/") ? String(resource.path().dropLast()) : resource.path()
        return server.path() == base || server.path().hasPrefix(base + "/")
    }

    /// `/.well-known/<name>` with the address's path behind it, then without.
    static func wellKnown(_ name: String, for url: URL) -> [URL] {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return [] }
        parts.query = nil
        let path = parts.path == "/" ? "" : parts.path
        return (path.isEmpty ? [""] : [path, ""]).compactMap { tail in
            parts.path = "/.well-known/\(name)\(tail)"
            return parts.url
        }
    }

    private static func first(of addresses: [URL], send: Send) async throws -> [String: Any]? {
        for address in addresses {
            var request = URLRequest(url: address)
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await send(request)
            if response.statusCode == 200, let object = MCP.object(data) { return object }
        }
        return nil
    }

    /// `name="value"` from a `WWW-Authenticate` header.
    static func parameter(_ name: String, in challenge: String) -> String? {
        guard let start = challenge.range(of: "\(name)=\"")?.upperBound, let end = challenge[start...].firstIndex(of: "\"") else { return nil }
        return String(challenge[start..<end])
    }

    private static func form(_ fields: [(String, String)]) -> String {
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return fields.map { "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: plain) ?? "")" }.joined(separator: "&")
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private static func random() -> String {
        var generator = SystemRandomNumberGenerator() // the system's secure source
        return base64URL(Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &generator) }))
    }
    static func challengeCode(_ verifier: String) -> String { base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))) }
}

/// A tiny web address on this Mac only (127.0.0.1), open while you sign in, for the browser to come back to.
nonisolated private final class Door: @unchecked Sendable {
    private let listener: NWListener
    private let queue = DispatchQueue(label: "bloub.signin")
    // Only touched on `queue`.
    private var state = ""
    private var waiting: CheckedContinuation<[String: String], Error>?
    private var arrived: [String: String]?

    init() throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: parameters)
    }

    func open() async throws -> UInt16 {
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            nonisolated(unsafe) var told = false
            listener.stateUpdateHandler = { [listener] change in
                guard !told else { return }
                switch change {
                case .ready: told = true; continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): told = true; continuation.resume(throwing: error)
                case .cancelled: told = true; continuation.resume(throwing: CancellationError())
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { return }
            let line = String(decoding: data ?? Data(), as: UTF8.self).prefix { $0 != "\r" && $0 != "\n" }.split(separator: " ")
            let parts = line.count > 1 && line[0] == "GET" ? URLComponents(string: String(line[1])) : nil
            let fields = Dictionary((parts?.queryItems ?? []).compactMap { item in item.value.map { (item.name, $0) } }) { first, _ in first }
            // Only the browser that carries our one-time word counts; anything else on this Mac is turned away.
            let ours = parts?.path == "/callback" && !state.isEmpty && fields["state"] == state
            let page = ours ? "Done. You can close this tab and go back to Bloub." : "Not found."
            let reply = "HTTP/1.1 \(ours ? "200 OK" : "404 Not Found")\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(page.utf8.count)\r\nConnection: close\r\n\r\n\(page)"
            connection.send(content: Data(reply.utf8), completion: .contentProcessed { _ in connection.cancel() })
            guard ours else { return }
            arrived = fields
            waiting?.resume(returning: fields)
            waiting = nil
        }
    }

    /// The one-time word the answer must carry.
    func expect(_ word: String) { queue.sync { state = word } }

    func answer(wait: Duration) async throws -> [String: String] {
        let timer = Task { [weak self] in
            try await Task.sleep(for: wait)
            self?.give(up: MCPError.failed("The sign-in took too long. Try again."))
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { [self] in
                    if let arrived { continuation.resume(returning: arrived) }
                    else if Task.isCancelled { continuation.resume(throwing: CancellationError()) }
                    else { waiting = continuation }
                }
            }
        } onCancel: {
            give(up: CancellationError())
        }
    }

    private func give(up error: Error) {
        queue.async { [self] in
            waiting?.resume(throwing: error)
            waiting = nil
        }
    }

    func close() { listener.cancel() }
}
