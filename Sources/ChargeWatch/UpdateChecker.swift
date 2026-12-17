import Foundation

final class UpdateChecker {
    struct Release: Decodable {
        let tagName: String
        let htmlURL: URL

        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case htmlURL = "html_url"
        }

        var version: String {
            tagName.hasPrefix("v") ? String(tagName.dropFirst()) : tagName
        }
    }

    static let checkInterval: TimeInterval = 24 * 60 * 60
    static let retryInterval: TimeInterval = 60 * 60
    private static let latestReleaseURL = URL(string: "https://api.github.com/repos/maksimovic/charge-watch/releases/latest")!

    private(set) var available: Release?
    private var nextCheck = Date.distantPast

    func checkIfDue(completion: @escaping () -> Void) {
        guard Date() >= nextCheck else { return }
        nextCheck = .distantFuture
        var request = URLRequest(url: Self.latestReleaseURL)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            var release: Release?
            if let data, (response as? HTTPURLResponse)?.statusCode == 200 {
                release = try? JSONDecoder().decode(Release.self, from: data)
            }
            DispatchQueue.main.async {
                self.nextCheck = Date().addingTimeInterval(release == nil ? Self.retryInterval : Self.checkInterval)
                if let release {
                    let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
                    self.available = Self.isNewer(release.version, than: current) ? release : nil
                }
                completion()
            }
        }.resume()
    }

    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let new = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let old = current.split(separator: ".").map { Int($0) ?? 0 }
        for index in 0..<max(new.count, old.count) {
            let a = index < new.count ? new[index] : 0
            let b = index < old.count ? old[index] : 0
            if a != b {
                return a > b
            }
        }
        return false
    }
}
