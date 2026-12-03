// Linux probe of StreamResolver, run by CI: for each player client, does it
// hand out a URL, and does googlevideo serve both an early and a later range
// of it? Build: swiftc Core/*.swift Player/StreamResolver.swift Tools/StreamProbe/main.swift
// Results come from a datacenter IP, which YouTube treats more harshly than a phone.
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

let videos = [
    ("kJQP7kiw5Fk", "Despacito"),
    ("fJ9rUzIMcZQ", "Bohemian Rhapsody"),
    ("RgKAFK5djSk", "See You Again"),
]

func fetch(_ url: URL, headers: [String: String], range: String) async -> String {
    var request = URLRequest(url: url)
    request.timeoutInterval = 20
    headers.forEach { request.setValue($1, forHTTPHeaderField: $0) }
    request.setValue("bytes=\(range)", forHTTPHeaderField: "Range")
    do {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return "\(status) (\(data.count) o)"
    } catch {
        return "erreur \(error.localizedDescription)"
    }
}

for (videoId, title) in videos {
    print("== \(title) (\(videoId))")
    for client in StreamResolver.clients {
        do {
            let stream = try await StreamResolver.resolve(videoId: videoId, using: [client])
            if stream.isHLS {
                let manifest = await fetch(stream.url, headers: stream.headers, range: "0-")
                print("  \(client.label): HLS, manifeste \(manifest)")
            } else {
                let early = await fetch(stream.url, headers: stream.headers, range: "0-1048575")
                let later = await fetch(stream.url, headers: stream.headers, range: "2097152-3145727")
                print("  \(client.label): \(stream.format), début \(early), plus loin \(later)")
            }
        } catch {
            print("  \(client.label): \(error.localizedDescription)")
        }
    }
}
