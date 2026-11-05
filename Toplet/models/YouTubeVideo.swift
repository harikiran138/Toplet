import Foundation

/// A YouTube video chosen by the user: its id and where to start. `parse` accepts what people paste (watch, short, Shorts,
/// live and embed links, or a bare id) and refuses everything else, so only YouTube pages reach the player.
struct YouTubeVideo: Equatable {
    let id: String
    var start: Int = 0

    /// A link is pasted text: its start time is capped so that no value can overflow.
    private static let longestStart = 86_400 * 365

    private static let idCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")

    static func isValidID(_ text: String) -> Bool {
        text.count == 11 && text.unicodeScalars.allSatisfy(idCharacters.contains)
    }

    static func parse(_ text: String) -> YouTubeVideo? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValidID(trimmed) { return YouTubeVideo(id: trimmed) }
        let link = trimmed.contains("://") ? trimmed : "https://" + trimmed
        guard let parts = URLComponents(string: link), ["http", "https"].contains(parts.scheme?.lowercased()),
              let host = parts.host?.lowercased()
        else { return nil }
        let path = parts.path.split(separator: "/").map(String.init)
        let query = parts.queryItems ?? []
        let id: String?
        switch host {
        case "youtu.be":
            id = path.first
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com", "www.youtube-nocookie.com":
            if path.first == "watch" {
                id = query.first { $0.name == "v" }?.value
            } else if path.count >= 2, ["embed", "shorts", "live", "v"].contains(path[0]) {
                id = path[1]
            } else {
                id = nil
            }
        default:
            id = nil
        }
        guard let id, isValidID(id) else { return nil }
        let start = query.first { $0.name == "t" || $0.name == "start" }?.value
        return YouTubeVideo(id: id, start: start.map(seconds) ?? 0)
    }

    /// "90", "90s" and "1h2m3s" all appear in shared links; anything else starts at the beginning.
    private static func seconds(_ text: String) -> Int {
        if let plain = Int(text) { return min(max(0, plain), longestStart) }
        var total = 0
        var number = ""
        for character in text {
            if character.isNumber {
                number.append(character)
                continue
            }
            guard let value = Int(number), value <= longestStart, let unit = ["h": 3600, "m": 60, "s": 1][String(character)] else { return 0 }
            total = min(total + value * unit, longestStart)
            number = ""
        }
        return number.isEmpty ? total : 0
    }

    var embedURL: URL {
        URL(string: "https://www.youtube.com/embed/\(id)?autoplay=1&playsinline=1&rel=0&start=\(start)")!
    }

    var watchURL: URL {
        URL(string: "https://www.youtube.com/watch?v=\(id)&t=\(start)")!
    }
}
