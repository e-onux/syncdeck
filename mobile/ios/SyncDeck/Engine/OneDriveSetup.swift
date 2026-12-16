import Foundation

/// Recovery for primary OneDrive discovery only. Read Microsoft Graph through
/// the native iOS network stack, then verify the exact drive-addressed root
/// rclone will use before saving anything. Never selects an arbitrary drive.
enum OneDriveSetup {
    struct Drive: Equatable { let id: String; let type: String }
    typealias Load = (URLRequest) async throws -> (Data, HTTPURLResponse)

    static func supportsPrimary(_ settings: [String: String]) -> Bool {
        settings["type"] == "onedrive" && settings["tenant_url", default: ""].isEmpty
            && settings["client_credentials"] != "true"
    }

    static func resolve(settings: [String: String], load: Load = fetch) async throws -> Drive {
        guard supportsPrimary(settings),
              let data = settings["token"]?.data(using: .utf8),
              let token = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let access = token["access_token"] as? String, !access.isEmpty else {
            throw URLError(.userAuthenticationRequired)
        }
        let hosts = ["global": "graph.microsoft.com", "us": "graph.microsoft.us",
                     "de": "graph.microsoft.de", "cn": "microsoftgraph.chinacloudapi.cn"]
        let region = settings["region"] ?? ""
        guard let host = hosts[region.isEmpty ? "global" : region] else { throw URLError(.badURL) }
        func get(_ path: String) async throws -> [String: Any] {
            var url = URLComponents()
            url.scheme = "https"
            url.host = host
            url.path = "/v1.0" + path
            var request = URLRequest(url: url.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
            request.setValue("Bearer \(access)", forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await load(request)
            guard response.statusCode == 200 else {
                // Never include tokens, request headers or the full account
                // response in the error presented by the wizard.
                throw EngineError(method: "onedrive/setup", status: response.statusCode,
                                  message: "OneDrive HTTP \(response.statusCode)" + (response.value(forHTTPHeaderField: "Retry-After").flatMap(Int.init).map { " Retry-After: \($0)" } ?? ""))
            }
            guard let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw URLError(.cannotParseResponse)
            }
            return object
        }
        let drive = try await get("/me/drive")
        let root = try await get("/me/drive/root")
        let parent = root["parentReference"] as? [String: Any] ?? [:]
        let type = parent["driveType"] as? String ?? drive["driveType"] as? String ?? ""
        guard ["personal", "business", "documentLibrary"].contains(type),
              let rootID = root["id"] as? String, !rootID.isEmpty else { throw URLError(.cannotParseResponse) }
        var candidates = [parent["driveId"] as? String, drive["id"] as? String].compactMap { $0 }
        // Some personal accounts return a b! alias that Graph cannot open.
        // A legacy personal item id can also carry its drive's hexadecimal id.
        // It is only accepted if the drive-addressed endpoint returns this
        // exact same root item, never on the strength of its format alone.
        if type == "personal", let prefix = rootID.split(separator: "!").first,
           rootID.contains("!"), String(prefix).range(of: #"^[0-9a-fA-F]{16}$"#, options: .regularExpression) != nil {
            candidates.append(String(prefix))
        }
        var tried: Set<String> = []
        for id in candidates where id.range(of: #"^[A-Za-z0-9!_-]+$"#, options: .regularExpression) != nil {
            guard tried.insert(id).inserted else { continue }
            do {
                let verified = try await get("/drives/\(id)/root")
                if verified["id"] as? String == rootID { return Drive(id: id, type: type) }
            } catch let error as EngineError where error.status == 400 || error.status == 404 {
                continue // Try the account's other representation of this drive.
            }
        }
        throw URLError(.cannotParseResponse)
    }

    private static func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        // Authorization must never follow a redirect to another host.
        final class NoRedirect: NSObject, URLSessionTaskDelegate {
            func urlSession(_ session: URLSession, task: URLSessionTask,
                            willPerformHTTPRedirection response: HTTPURLResponse,
                            newRequest request: URLRequest) async -> URLRequest? { nil }
        }
        let (data, response) = try await URLSession.shared.data(for: request, delegate: NoRedirect())
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}
