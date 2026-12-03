import Foundation

// Offline checks of the addon protocol code, on the shapes the Android app
// documents (AddonModels.kt). Run in CI; exits non-zero on the first failure.

var failed = 0
func check(_ condition: Bool, _ what: String) {
    print(condition ? "ok   \(what)" : "FAIL \(what)")
    if !condition { failed += 1 }
}
func json(_ text: String) -> JSON { try! JSONSerialization.jsonObject(with: Data(text.utf8)) as! JSON }

// Addresses people paste.
check(Addon.normalizeBase("https://a.example/tok/manifest.json") == "https://a.example/tok", "strip manifest.json")
check(Addon.normalizeBase(" a.example/ ") == "https://a.example", "add scheme, strip slash")
check(Addon.normalizeBase("http://10.0.0.2:7000/addon.json") == "http://10.0.0.2:7000", "strip any .json")

// Manifest.
let manifest = AddonManifest(json: json("""
{"id":"x","name":"Hi","version":"1.2","resources":["search","stream"],
 "settings":[{"key":"quality","default":"high","options":[{"value":"hires","label":"Hi-Res"},{"value":"lossless"},{"value":"high"}]},
             {"key":"region","default":"FR"},{"key":"n","default":5}],
 "allowDownloads":0,"bitchordAuth":"false"}
"""))
check(manifest.isPlayable && !manifest.requiresBitChordAuth && !manifest.downloadsAllowed, "manifest flags")
check(manifest.qualityOptions.map(\.value) == ["hires", "lossless", "high"], "quality options")
check(manifest.qualityOptions.first?.label == "Hi-Res", "quality label")
check(manifest.defaults == ["quality": "high", "region": "FR", "n": "5"], "setting defaults")

// Requests: best quality listed overrides the declared default.
var config = AddonConfig(baseURL: "https://a.example/tok", name: "Hi", defaults: manifest.defaults, qualityOptions: manifest.qualityOptions)
let search = try! Addon.endpoint(config, ["search"], extra: ["q": "Daft Punk & co"]).absoluteString
check(search == "https://a.example/tok/search?n=5&q=Daft%20Punk%20%26%20co&quality=hires&region=FR", "search URL: \(search)")
config.quality = "lossless"
let stream = try! Addon.endpoint(config, ["stream", "tidal:12/3"]).absoluteString
check(stream == "https://a.example/tok/stream/tidal:12%2F3?n=5&quality=lossless&region=FR", "stream URL: \(stream)")

// Streams.
let dash = AddonStream(json: json("""
{"url":"https://im-fa.manifest.tidal.com/1/manifests/Eg","format":"dash","quality":"Tidal · Hi-Res FLAC (DASH)","streamQuality":"[Tidal] HI_RES_LOSSLESS 24-bit 96 kHz"}
"""))
check(dash.transport == "dash" && dash.bits == 24 && dash.sampleRateHz == 96000, "DASH Hi-Res read from labels")
let flac = AddonStream(json: json(#"{"url":"https://c/x.flac","format":"flac","codec":"FLAC","sampleRate":44.1,"bitDepth":16}"#))
check(flac.transport == nil && flac.label == "FLAC · 16 bits / 44.1 kHz", "FLAC label: \(flac.label)")
let mp3 = AddonStream(json: json(#"{"url":"https://c/x","format":"mp3","bitrate":320000}"#))
check(mp3.kbps == 320, "bitrate in bps")
check(AddonStream(json: json(#"{"url":"u","encrypted":"widevine"}"#)).isEncrypted, "DRM refused")
check(!AddonStream(json: json(#"{"url":"u","encrypted":false}"#)).isEncrypted, "encrypted false")
check(AddonStream(json: json(#"{"error":"Deezer ARL required"}"#)).error == "Deezer ARL required", "error text kept")

// Matching a YouTube Music track.
let song = Song(videoId: "v", title: "Get Lucky (feat. Pharrell Williams) [Official Audio]", artist: "Daft Punk, Pharrell Williams", durationText: "6:09")
let rows = json("""
{"tracks":[
 {"id":"1","title":"Get Lucky","artist":"Daft Punk","duration":369,"audioModes":["DOLBY_ATMOS"]},
 {"id":"2","title":"Get Lucky (Radio Edit)","artist":"Daft Punk","duration":248},
 {"id":"3","title":"Get Lucky","artist":"Daft Punk","duration":368.0,"audioQuality":"HI_RES_LOSSLESS"},
 {"id":"4","title":"Get Lucky","artist":"Someone Else","duration":369}
]}
""").a("tracks").map(AddonTrack.init(json:))
check(AddonMatcher.query(for: song) == "Get Lucky Daft Punk", "query: \(AddonMatcher.query(for: song))")
check(AddonMatcher.best(rows, for: song)?.id == "3", "picks the stereo Hi-Res full-length row")
check(AddonMatcher.best([rows[3]], for: song) == nil, "rejects another artist")
let accented = Song(videoId: "w", title: "Façon Sex", artist: "Nekfeu", durationText: "3:10")
check(AddonMatcher.best([AddonTrack(json: ["id": "9", "title": "FACON SEX", "artist": "Nekfeu", "duration": 191])], for: accented)?.id == "9", "folds case and accents")


// Account request signing.
check(SHA1.hex("abc") == "a9993e364706816aba3e25717850c26c9cd0d89d", "SHA-1 abc")
check(SHA1.hex("") == "da39a3ee5e6b4b0d3255bfef95601890afd80709", "SHA-1 empty")
check(SHA1.hex("abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq") == "84983e441c3bd26ebaae4aa1f95129e5e54670f1", "SHA-1 two blocks")
let session = AccountSession(cookie: "YSC=x; __Secure-3PAPISID=other; SAPISID=SAPI/abc; HSID=h")
check(session.sapisid == "SAPI/abc", "SAPISID from cookie")
check(session.authorization(origin: "https://music.youtube.com", now: Date(timeIntervalSince1970: 1_700_000_000))
      == "SAPISIDHASH 1700000000_2414f9c46405c002165474453cc6d1360afe3e1f", "SAPISIDHASH")
check(AccountSession(cookie: "YSC=x").sapisid == nil, "no SAPISID")

print(failed == 0 ? "All checks passed." : "\(failed) check(s) failed.")
exit(failed == 0 ? 0 : 1)
