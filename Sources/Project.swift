import Foundation

/// Where the app comes from, and whether there is a newer one.
enum Project {
    static let home = URL(string: "https://github.com/wendersonrodrigues/micpin-plus")!
    static let license = home.appendingPathComponent("blob/micpin-plus/LICENSE")
    static let latestRelease = home.appendingPathComponent("releases/latest")

    private static let latestReleaseData =
        URL(string: "https://api.github.com/repos/wendersonrodrigues/micpin-plus/releases/latest")!

    static var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    enum Update: Equatable {
        case latest
        case available(String)
        case unknown
    }

    /// Asks GitHub once. The only time the app uses the network, and only on a
    /// click; downloading is left to the browser.
    static func checkForUpdate(_ done: @escaping (Update) -> Void) {
        var request = URLRequest(url: latestReleaseData, cachePolicy: .reloadIgnoringLocalCacheData,
                                 timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MicPinPlus", forHTTPHeaderField: "User-Agent")

        URLSession.shared.dataTask(with: request) { data, _, _ in
            let update = data.map { self.update(in: $0, current: version) } ?? .unknown
            DispatchQueue.main.async { done(update) }
        }.resume()
    }

    static func update(in data: Data, current: String) -> Update {
        struct Release: Decodable {
            var tag_name: String
        }

        guard let tag = (try? JSONDecoder().decode(Release.self, from: data))?.tag_name,
              let latest = releaseVersion(inTag: tag) else {
            return .unknown
        }

        return isVersion(latest, newerThan: current) ? .available(latest) : .latest
    }
}
