import AuthenticationServices
import Foundation
import Security
import UIKit

/// Generic-password Keychain items for the Strava secret and tokens.
enum Keychain {
    static let service = "it.andrealin.ftmsledger.strava"

    static func read(_ account: String) -> String? {
        var item: CFTypeRef?
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ value: String, account: String) {
        delete(account)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
            kSecValueData as String: Data(value.utf8),
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Optional Strava upload: the only networked feature, off until the owner
/// connects an account with their own Strava API application.
///
/// A walk is sent as a manual activity (sport, start, elapsed time, distance,
/// `trainer`). No samples, no Bluetooth identifiers. Failed uploads stay on the
/// phone and can be retried.
@MainActor
@Observable
final class StravaClient: NSObject {
    enum StravaError: LocalizedError {
        case notConfigured
        case cancelled
        case http(Int, String)
        case malformed

        var errorDescription: String? {
            switch self {
            case .notConfigured: "Enter the Client ID and Client Secret of your Strava API application first."
            case .cancelled: "Strava sign-in was cancelled."
            case let .http(code, message): "Strava answered \(code). \(message)"
            case .malformed: "Strava sent an answer ftmsLedger could not read."
            }
        }
    }

    static let redirectURI = "ftmsledger://localhost/strava"
    private static let secretAccount = "client-secret"
    private static let accessAccount = "access-token"
    private static let refreshAccount = "refresh-token"
    private static let expiryAccount = "expires-at"
    private static let athleteAccount = "athlete"

    private(set) var isConnected = Keychain.read(StravaClient.refreshAccount) != nil
    private(set) var athleteName = Keychain.read(StravaClient.athleteAccount)
    private var session: ASWebAuthenticationSession?

    var hasSecret: Bool { Keychain.read(Self.secretAccount) != nil }

    func saveSecret(_ secret: String) {
        let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { Keychain.delete(Self.secretAccount) } else { Keychain.write(trimmed, account: Self.secretAccount) }
    }

    // MARK: Connect

    func connect(clientID: String) async throws {
        guard !clientID.isEmpty, let secret = Keychain.read(Self.secretAccount) else { throw StravaError.notConfigured }
        var components = URLComponents(string: "https://www.strava.com/oauth/mobile/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: clientID),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "approval_prompt", value: "auto"),
            URLQueryItem(name: "scope", value: "activity:write"),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: components.url!, callback: .customScheme("ftmsledger")) { url, error in
                if let url { continuation.resume(returning: url) } else {
                    continuation.resume(throwing: (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? StravaError.cancelled : (error ?? StravaError.cancelled))
                }
            }
            session.presentationContextProvider = self
            self.session = session
            session.start()
        }
        session = nil
        guard let code = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "code" })?.value else {
            throw StravaError.cancelled
        }
        try await exchange(["client_id": clientID, "client_secret": secret, "code": code, "grant_type": "authorization_code"])
    }

    func disconnect() async {
        if let token = Keychain.read(Self.accessAccount) {
            var request = URLRequest(url: URL(string: "https://www.strava.com/oauth/deauthorize")!)
            request.httpMethod = "POST"
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            _ = try? await URLSession.shared.data(for: request)
        }
        for account in [Self.accessAccount, Self.refreshAccount, Self.expiryAccount, Self.athleteAccount] {
            Keychain.delete(account)
        }
        isConnected = false
        athleteName = nil
    }

    // MARK: Upload

    /// Creates the activity and records its id on the walk. Practice walks are never sent.
    func upload(_ session: WalkSession, clientID: String, runningThresholdCenti: Int) async throws {
        guard !session.isPractice, session.stravaActivityID == nil, session.status == .completed else { return }
        let token = try await accessToken(clientID: clientID)
        let running = session.avgSpeedTimeWeightedCenti >= runningThresholdCenti
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.timeZone = .current
        local.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        var description = "Logged by ftmsLedger from a walking pad."
        if !session.notes.isEmpty { description = session.notes + "\n\n" + description }
        let form: [String: String] = [
            "name": running ? "Treadmill run" : "Walking pad walk",
            "sport_type": running ? "Run" : "Walk",
            "start_date_local": local.string(from: session.startedAt),
            "elapsed_time": String(max(1, session.elapsedTimeMs / 1000)),
            "distance": String(session.distanceM),
            "trainer": "1",
            "description": description,
        ]
        session.stravaSyncRaw = SyncState.pending.rawValue
        do {
            let json = try await post("https://www.strava.com/api/v3/activities", form: form, token: token)
            guard let id = json["id"] as? NSNumber else { throw StravaError.malformed }
            session.stravaActivityID = id.stringValue
            session.stravaSyncRaw = SyncState.synced.rawValue
        } catch {
            session.stravaSyncRaw = SyncState.failed.rawValue
            throw error
        }
    }

    // MARK: Tokens

    private func accessToken(clientID: String) async throws -> String {
        guard let refresh = Keychain.read(Self.refreshAccount) else { throw StravaError.notConfigured }
        let expiry = Keychain.read(Self.expiryAccount).flatMap(TimeInterval.init) ?? 0
        if let access = Keychain.read(Self.accessAccount), expiry - 300 > Date.now.timeIntervalSince1970 {
            return access
        }
        guard let secret = Keychain.read(Self.secretAccount) else { throw StravaError.notConfigured }
        try await exchange(["client_id": clientID, "client_secret": secret, "refresh_token": refresh, "grant_type": "refresh_token"])
        guard let access = Keychain.read(Self.accessAccount) else { throw StravaError.malformed }
        return access
    }

    private func exchange(_ form: [String: String]) async throws {
        let json = try await post("https://www.strava.com/oauth/token", form: form, token: nil)
        guard let access = json["access_token"] as? String,
              let refresh = json["refresh_token"] as? String,
              let expires = json["expires_at"] as? NSNumber else { throw StravaError.malformed }
        Keychain.write(access, account: Self.accessAccount)
        Keychain.write(refresh, account: Self.refreshAccount)
        Keychain.write(expires.stringValue, account: Self.expiryAccount)
        if let athlete = json["athlete"] as? [String: Any], let first = athlete["firstname"] as? String {
            Keychain.write(first, account: Self.athleteAccount)
            athleteName = first
        }
        isConnected = true
    }

    private func post(_ url: String, form: [String: String], token: String?) async throws -> [String: Any] {
        var request = URLRequest(url: URL(string: url)!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+")
        request.httpBody = Data(form.map { key, value in
            "\(key)=\(value.addingPercentEncoding(withAllowedCharacters: allowed) ?? "")"
        }.joined(separator: "&").utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (200..<300).contains(status) else {
            throw StravaError.http(status, (json["message"] as? String) ?? "")
        }
        return json
    }
}

extension StravaClient: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor(windowScene: scenes.first!)
    }
}
