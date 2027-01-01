import Foundation

nonisolated struct DeveloperTeam: Codable, Equatable, Sendable {
    let id: String
    let name: String
    /// Free ones get ten new App IDs in seven days and profiles for seven days.
    let isFree: Bool
}

nonisolated struct DeveloperDevice: Equatable, Sendable {
    let udid: String
    let name: String
}

nonisolated struct DeveloperCertificate: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    /// What made it, such as "AltStore" or the name of a Mac.
    let machine: String?
    /// DER. This is what a profile lists, so it is also what is compared.
    let content: Data?
}

nonisolated struct DeveloperAppID: Codable, Equatable, Sendable {
    /// Apple's own number for it, needed to get a profile.
    let id: String
    let name: String
    /// "com.example.dune.ABCDE12345"
    let bundle: String
}

/// The App IDs of a team, and how many new ones there still can be. Nil when Apple does not say, as for paid accounts.
nonisolated struct DeveloperAppIDs: Equatable, Sendable {
    var all: [DeveloperAppID]
    var left: Int?
    var limit: Int?
}

/// The developer pages Xcode uses. Works with a free Apple ID too.
nonisolated struct DeveloperPortal: Sendable {
    let session: AppleSession
    let web: WebSession
    let anisette: @Sendable () async throws -> Anisette
    var base = URL(string: "https://developerservices2.apple.com/services/")!

    private static let version = "QH65B2"
    private static let client = "XABBG36SBA"

    // MARK: Teams

    func teams() async throws -> [DeveloperTeam] {
        let answer = try await ask("listTeams.action")
        return try list(answer["teams"], "teams") { team in
            guard let id = team["teamId"] as? String else { return nil }
            let members = (team["memberships"] as? [[String: Any]] ?? []).compactMap { ($0["name"] as? String)?.lowercased() }
            let isFree = team["type"] as? String == "Individual" && members.count == 1 && members[0].contains("free")
            return DeveloperTeam(id: id, name: team["name"] as? String ?? id, isFree: isFree)
        }
    }

    // MARK: This iPhone

    func devices(_ team: DeveloperTeam) async throws -> [DeveloperDevice] {
        let answer = try await ask("ios/listDevices.action", team)
        return try list(answer["devices"], "devices") { device in
            guard let udid = device["deviceNumber"] as? String else { return nil }
            return DeveloperDevice(udid: udid, name: device["name"] as? String ?? "")
        }
    }

    func add(_ device: DeveloperDevice, to team: DeveloperTeam) async throws {
        do {
            _ = try await ask("ios/addDevice.action", team, ["deviceNumber": device.udid, "name": device.name, "DTDK_Platform": "ios"])
        } catch AppleIDError.apple(35, let text) {
            // Somebody was faster. That is what we wanted.
            if !text.lowercased().contains("already exists") { throw AppleIDError.badDevice }
        }
    }

    // MARK: Certificates

    func certificates(_ team: DeveloperTeam) async throws -> [DeveloperCertificate] {
        let query = [
            URLQueryItem(name: "teamId", value: team.id),
            URLQueryItem(name: "filter[certificateType]", value: "IOS_DEVELOPMENT,DEVELOPMENT")
        ]
        let answer = try await askServices("certificates", "GET", query)
        guard let data = answer["data"] as? [[String: Any]] else { throw AppleIDError.badAnswer("apple certificates") }
        return data.compactMap { item in
            guard let id = item["id"] as? String, let about = item["attributes"] as? [String: Any] else { return nil }
            return DeveloperCertificate(
                id: id, name: about["name"] as? String ?? "", machine: about["machineName"] as? String,
                content: (about["certificateContent"] as? String).flatMap { Data(base64Encoded: $0, options: .ignoreUnknownCharacters) }
            )
        }
    }

    /// Apple only allows a few at a time. Freeside never takes one away by itself, because that stops the apps signed with it.
    func add(_ request: CertificateRequest, machine: String, to team: DeveloperTeam) async throws -> Data {
        do {
            _ = try await ask("ios/submitDevelopmentCSR.action", team, ["csrContent": request.pem, "machineId": UUID().uuidString, "machineName": machine])
        } catch AppleIDError.apple(let number, let text) where Self.isFull(number, text) {
            throw AppleIDError.tooManyCertificates
        }
        // The answer has no content, the list does. Sometimes only a moment later, and then it must not get lost: it counts already.
        var problem: Error = AppleIDError.badAnswer("apple certificates")
        for wait in [0, 1, 2, 3] {
            try await Task.sleep(for: .seconds(wait))
            do {
                let all = try await certificates(team).compactMap(\.content)
                if let new = all.first(where: { SigningCertificate.openKey(of: $0) == request.openKey }) { return new }
            } catch AppleIDError.signedOut { throw AppleIDError.signedOut } catch { problem = error }
        }
        throw problem
    }

    /// 3250 can also be a request Apple does not understand. Then replacing a certificate would be for nothing, so the text decides.
    static func isFull(_ number: Int, _ text: String) -> Bool {
        let low = text.lowercased()
        return number == 7460 || number == 3250 && ["already have", "maximum", "limit", "pending"].contains(where: low.contains)
    }

    /// Apps signed with it stop opening, so only after somebody said yes to exactly this one.
    func revoke(_ certificate: DeveloperCertificate, of team: DeveloperTeam) async throws {
        do {
            _ = try await askServices("certificates/\(certificate.id)", "DELETE", [URLQueryItem(name: "teamId", value: team.id)])
        } catch AppleIDError.apple(404, _) {
            // Gone already, for example from the try before. That is what we wanted.
        }
    }

    // MARK: App IDs

    func appIDs(_ team: DeveloperTeam) async throws -> DeveloperAppIDs {
        let answer = try await ask("ios/listAppIds.action", team)
        let all = try list(answer["appIds"], "app ids", Self.appID)
        return DeveloperAppIDs(all: all, left: Plist.number(answer["availableQuantity"]), limit: Plist.number(answer["maxQuantity"]))
    }

    func addAppID(_ bundle: String, name: String, to team: DeveloperTeam) async throws -> DeveloperAppID {
        // Apple only takes letters, numbers and spaces.
        let plain = name.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en_US"))
        let clean = String(plain.unicodeScalars.filter { $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == " ") })
            .split(separator: " ").joined(separator: " ")
        do {
            let answer = try await ask("ios/addAppId.action", team, ["identifier": bundle, "name": clean.isEmpty ? "App" : clean])
            guard let new = (answer["appId"] as? [String: Any]).flatMap(Self.appID) else { throw AppleIDError.badAnswer("apple app ids") }
            return new
        } catch AppleIDError.apple(let number, let text) {
            throw switch number {
            case 9120: AppleIDError.appIDLimit
            case 9401: AppleIDError.appIDTaken
            case 35, 9412: AppleIDError.badAppID
            default: AppleIDError.apple(number, text)
            }
        }
    }

    private static func appID(_ item: [String: Any]) -> DeveloperAppID? {
        guard let id = item["appIdId"] as? String, let bundle = item["identifier"] as? String else { return nil }
        return DeveloperAppID(id: id, name: item["name"] as? String ?? bundle, bundle: bundle)
    }

    // MARK: Profiles

    /// Apple makes a fresh one every time, with all devices and certificates of the team in it.
    func profile(_ app: DeveloperAppID, _ team: DeveloperTeam) async throws -> Data {
        do {
            let answer = try await ask("ios/downloadTeamProvisioningProfile.action", team, ["appIdId": app.id, "DTDK_Platform": "ios"])
            guard let data = (answer["provisioningProfile"] as? [String: Any])?["encodedProfile"] as? Data else { throw AppleIDError.badAnswer("apple profile") }
            return data
        } catch AppleIDError.apple(8201, _) {
            throw AppleIDError.badAppID
        }
    }

    // MARK: Asking

    private func list<T>(_ value: Any?, _ place: String, _ make: ([String: Any]) -> T?) throws -> [T] {
        guard let items = value as? [[String: Any]] else { throw AppleIDError.badAnswer("apple \(place)") }
        return items.compactMap(make)
    }

    private func headers(_ type: String) async throws -> [String: String] {
        try await anisette().headers.merging([
            "Content-Type": type, "Accept": type, "Accept-Language": "en-us", "User-Agent": "Xcode",
            "X-Apple-App-Info": "com.apple.gs.xcode.auth", "X-Xcode-Version": "27.0 (27A5218g)",
            "X-Apple-I-Identity-Id": session.dsid, "X-Apple-GS-Token": session.token
        ]) { $1 }
    }

    private func ask(_ path: String, _ team: DeveloperTeam? = nil, _ more: [String: String] = [:]) async throws -> [String: Any] {
        var body: [String: Any] = [
            "clientId": Self.client, "protocolVersion": Self.version, "requestId": UUID().uuidString, "userLocale": ["en_US"]
        ]
        if let team { body["teamId"] = team.id }
        body.merge(more) { $1 }
        var request = URLRequest(url: base.appending(path: "\(Self.version)/\(path)").appending(queryItems: [URLQueryItem(name: "clientId", value: Self.client)]))
        request.httpMethod = "POST"
        request.httpBody = try PropertyListSerialization.data(fromPropertyList: body, format: .xml, options: 0)
        for (name, value) in try await headers("text/x-xml-plist") { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await web.data(request)
        if response.statusCode == 401 { throw AppleIDError.signedOut }
        let answer = try Plist.read(data, from: "apple \(path)")
        guard let number = Plist.number(answer["resultCode"]) else { throw AppleIDError.badAnswer("apple \(path)") }
        guard number == 0 else { throw Self.problem(number, answer["userString"] as? String ?? answer["resultString"] as? String ?? "") }
        return answer
    }

    private func askServices(_ path: String, _ method: String, _ query: [URLQueryItem]) async throws -> [String: Any] {
        var parts = URLComponents()
        parts.queryItems = query
        var request = URLRequest(url: base.appending(path: "v1/\(path)"))
        request.httpMethod = "POST"
        request.httpBody = try JSONSerialization.data(withJSONObject: ["urlEncodedQueryParams": parts.percentEncodedQuery ?? ""])
        for (name, value) in try await headers("application/vnd.api+json") { request.setValue(value, forHTTPHeaderField: name) }
        request.setValue(method, forHTTPHeaderField: "X-HTTP-Method-Override")
        let (data, response) = try await web.data(request)
        if response.statusCode == 401 { throw AppleIDError.signedOut }
        // Nothing to say after deleting something.
        if data.isEmpty, (200..<300).contains(response.statusCode) { return [:] }
        if data.isEmpty { throw AppleIDError.apple(response.statusCode, "") }
        guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw AppleIDError.badAnswer("apple \(path)") }
        if let first = (answer["errors"] as? [[String: Any]])?.first {
            throw Self.problem(Plist.number(first["status"]) ?? response.statusCode, first["detail"] as? String ?? first["title"] as? String ?? "")
        }
        if let number = Plist.number(answer["resultCode"]), number != 0 { throw Self.problem(number, answer["userString"] as? String ?? "") }
        return answer
    }

    private static func problem(_ number: Int, _ text: String) -> AppleIDError {
        let low = text.lowercased()
        if number == 1100 || low.contains("session has expired") { return .signedOut }
        // Apple has no number of its own for this one.
        if low.contains("agreement") || low.contains("terms and conditions") { return .terms }
        return .apple(number, text)
    }
}
