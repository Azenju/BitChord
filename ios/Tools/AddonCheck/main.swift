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

// Lyrics formats.
let ttml = """
<tt xmlns="http://www.w3.org/ns/ttml" xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><head><metadata>
<ttm:agent type="person" xml:id="v1"/><ttm:agent type="person" xml:id="v2"/></metadata></head>
<body><div>
<p begin="00:10.500" end="00:13.000" ttm:agent="v1"><span begin="00:10.600" end="00:11.000">Hel</span><span begin="00:11.000" end="00:11.400">lo</span> <span begin="00:11.500" end="00:12.000">world,</span> <span ttm:role="x-bg"><span begin="00:12.100" end="00:12.900">(ooh)</span></span></p>
<p begin="00:20.000" end="00:22.000" ttm:agent="v2"><span begin="00:20.000" end="00:21.000">It&apos;s</span> <span begin="00:21.000" end="00:22.000">me</span></p>
</div></body></tt>
"""
let parsed = TTML.parse(ttml)
let sungLines = parsed.filter { !$0.isGap }
check(sungLines.count == 2, "TTML lines: \(sungLines.count)")
check(sungLines.first?.words.map(\.text) == ["Hello", "world,"], "TTML words: \(sungLines.first?.words.map(\.text) ?? [])")
check(sungLines.first?.words.first?.syllables.count == 2, "TTML syllables")
check(sungLines.first?.backing?.text == "(ooh)", "TTML backing vocal")
check(sungLines.last?.text == "It's me", "TTML entities: \(sungLines.last?.text ?? "")")
check(sungLines.last?.alignment == .end, "TTML duet side")
check(parsed.first?.isGap == true, "intro break")
check(abs((sungLines.first?.words.first?.charsSung(at: 11_000) ?? 0) - 3) < 0.01, "syllable sweep")
check(TTML.time("1:02.5") == 62_500 && TTML.time("750ms") == 750 && TTML.time("3.2s") == 3_200, "TTML times")

let lrc = LRC.parse("[ar:x]\n[00:12.00][00:45.50]Chorus\n[00:20.10]Verse\n[00:30.00]\n")
check(lrc.map(\.timeMs) == [0, 12_000, 20_100, 30_000, 45_500], "LRC stamps: \(lrc.map(\.timeMs))")
let enhanced = EnhancedLRC.parse("[00:01.00]<00:01.00>Hey <00:01.50>you\n[00:03.00]<00:03.00>Bye")
check(enhanced.first?.words.map(\.text) == ["Hey", "you"] && enhanced.first?.words.last?.endMs == 3_000, "enhanced LRC")
let karaoke = KaraokeLRC.parse("[1000,2000](1000,500)Hel(1500,500)lo (2000,1000)there")
check(karaoke.first?.words.map(\.text) == ["Hello", "there"], "karaoke LRC: \(karaoke.first?.words.map(\.text) ?? [])")
check(ProviderLyrics.parse(#"{"ttml":"<tt><body><p begin=\"1s\" end=\"2s\">Line</p></body></tt>"}"#)?.first?.text == "Line", "unwrap JSON TTML")
let split = LyricShaping.withBackgroundVocals([LyricLine(timeMs: 0, text: "Go now (go now)")])
check(split.first?.text == "Go now" && split.first?.backing?.text == "(go now)", "backing split")
check("Dracula (feat. JENNIE) [Official Video]".forLyricsSearch == "Dracula", "search title")
check("Song (Live)".forLyricsSearch == "Song (Live)", "keeps version")
check(LyricsTranslation.splitMarked("a\n\u{E000}0001\u{E001}\nb") == ["a", "b"], "translation markers")
check(LyricsSource.ordered([.lrclib]).first == .lrcRed && LyricsSource.ordered([.lrclib]).count == LyricsSource.allCases.count, "source order upgrade")
var growing = LyricWord(startMs: 0, endMs: 2_000, text: "love")
check(growing.canGrow && GrowingWord(growing).sample(0, at: 400).scale > 1, "held word grows")
growing.endMs = 300
check(!growing.canGrow, "quick word does not grow")

// Top Picks (TopPicks.kt, AppleCatalogue.kt, AppleArtistPhotos.kt)
check(normalizedArtistName("  Beyoncé   Knowles ") == "beyonce knowles", "artist name folding")
check(AppleCatalogue.matchKey("KR$NA") == AppleCatalogue.matchKey("Krsna") && AppleCatalogue.matchKey("Vishal-Shekhar") == "vishalshekhar", "Apple match key")
check(AppleCatalogue.titleKey("Night Drive (feat. X) - Single") == "nightdrive" && AppleCatalogue.titleKey("War") == nil, "Apple title key")
check(AppleArtistPhotos.isArtistPhoto("https://is1-ssl.mzstatic.com/image/thumb/AMCArtistImages/ab/1/2/3/x/600x600bb.jpg")
      && !AppleArtistPhotos.isArtistPhoto("https://is1-ssl.mzstatic.com/image/thumb/Music126/v4/x/600x600bb.jpg"), "artist photo bucket")
check(AppleArtistPhotos.parseOgImage(#"<meta property="og:image" content="https://is1-ssl.mzstatic.com/image/thumb/Features/v4/a/1200x630cw.png">"#)
      == "https://is1-ssl.mzstatic.com/image/thumb/Features/v4/a/1200x630cw.png", "og:image")
check(TopPicks.yearOf("Single • 2019 • Remaster 2024") == 2024 && TopPicks.yearOf("Album") == 0, "release year")
let historyRows = [
    Song(videoId: "a", title: "A", artist: "One, Two", artistId: "UC1"),
    Song(videoId: "b", title: "B", artist: "Two", artistId: "UC2"),
    Song(videoId: "c", title: "C", artist: "One", artistId: "UC1"),
    Song(videoId: "d", title: "D", artist: "Various Artists", artistId: "UC9"),
]
let rankedArtists = TopPicks.rankArtists(historyRows, [ArtistRef(name: "Three", browseId: "UC3")])
check(rankedArtists.map { $0.browseId ?? "" } == ["UC1", "UC2", "UC3"] && rankedArtists.first?.name == "One", "artist ranking: \(rankedArtists)")
let sample = TopPicks.weightedSample(Array(1...10), count: 3)
check(sample.count == 3 && Set(sample).count == 3, "weighted sample")
check(TopPickMood.core.allSatisfy(\.isCoreMood) && !TopPickMood.work.isCoreMood && TopPickMood.allCases.count == 28, "moods")
check(TopPickMood.heartbreak.params == TopPickMood.feelingBlue.params && TopPickMood.work.shelfWords.contains("flow"), "mood categories")
check(TopPicks.isMix(ShelfItem(title: "My Supermix", subtitle: "", thumbnailURL: nil, videoId: nil, browseId: "VLRDTMAK5uy_x"))
      && TopPicks.watchTarget(ShelfItem(title: "", subtitle: "", thumbnailURL: nil, videoId: nil, browseId: "VLRDTMAK5uy_x"))?.playlistId == "RDTMAK5uy_x", "mix ids")
let landing: JSON = [
    "header": ["musicImmersiveHeaderRenderer": [
        "title": ["runs": [["text": "Artist"]]],
        "monthlyListenerCount": ["runs": [["text": "1,2 M auditeurs mensuels"]]],
        "startRadioButton": ["buttonRenderer": ["navigationEndpoint": ["watchEndpoint": [
            "playlistId": "RDEMabc", "videoId": "v1", "params": "wAEB%3D"]]]],
        "playButton": ["buttonRenderer": ["navigationEndpoint": ["watchEndpoint": ["playlistId": "RDAOabc"]]]],
    ] as JSON],
    "contents": ["singleColumnBrowseResultsRenderer": ["tabs": [["tabRenderer": ["content": ["sectionListRenderer": ["contents": [
        ["musicCarouselShelfRenderer": [
            "header": ["musicCarouselShelfBasicHeaderRenderer": ["title": ["runs": [["text": "Singles"]]]]],
            "contents": [["musicTwoRowItemRenderer": [
                "title": ["runs": [["text": "New One"]]],
                "subtitle": ["runs": [["text": "Single • 2025"]]],
                "navigationEndpoint": ["browseEndpoint": ["browseId": "MPREb_1"]],
            ] as JSON]],
        ] as JSON],
    ]]]]]]]],
]
let page = Parser.artistLanding(landing)
check(page.name == "Artist" && page.radio?.params == "wAEB=" && page.shuffle?.playlistId == "RDAOabc"
      && page.monthlyListenerCount == "1,2 M auditeurs mensuels" && page.sections.first?.items.first?.browseId == "MPREb_1",
      "artist landing")
let release = TopPicks.latestRelease([TopPicks.ArtistCard(page: page, browseId: "UC1")])
check(release?.kind == .latestRelease && release?.title == "New One" && release?.artistName == "Artist", "latest release")
let queue: JSON = ["contents": [
    ["playlistPanelVideoWrapperRenderer": [
        "primaryRenderer": ["playlistPanelVideoRenderer": [
            "videoId": "omv", "title": ["runs": [["text": "Song"]]],
            "longBylineText": ["runs": [["text": "Artist"], ["text": " • "], ["text": "12 M vues"]]],
            "navigationEndpoint": ["watchEndpoint": ["watchEndpointMusicSupportedConfigs": ["watchEndpointMusicConfig": ["musicVideoType": "MUSIC_VIDEO_TYPE_OMV"]]]],
        ] as JSON],
        "counterpart": [["counterpartRenderer": ["playlistPanelVideoRenderer": [
            "videoId": "atv", "title": ["runs": [["text": "Song"]]],
            "longBylineText": ["runs": [["text": "Artist"], ["text": " • "], ["text": "Album"]]],
            "navigationEndpoint": ["watchEndpoint": ["watchEndpointMusicSupportedConfigs": ["watchEndpointMusicConfig": ["musicVideoType": "MUSIC_VIDEO_TYPE_ATV"]]]],
        ] as JSON]]],
    ] as JSON],
]]
check(Parser.watchQueue(queue).map(\.videoId) == ["omv", "atv"] && Parser.watchQueue(queue).map(\.isVideo) == [true, false], "watch queue reads both halves")
check(Parser.watchQueue(queue, preferAudio: true).map(\.videoId) == ["atv"] && Parser.watchQueue(queue, preferAudio: true).first?.isVideo == false, "watch queue prefers audio")

// AutoPlay (QueueBuilder.kt)
check(QueueBuilder.normalisedTitle("Kesariya (From \"Brahmastra\") | Official Video") == "kesariya", "normalised title: \(QueueBuilder.normalisedTitle("Kesariya (From \"Brahmastra\") | Official Video"))")
check(QueueBuilder.normalisedTitle("Song [Official Music Video] (Remix)") == "song remix", "noise vs remix")
check(QueueBuilder.artistSet("Pritam, Arijit Singh & Shilpa Rao") == ["pritam", "arijit singh", "shilpa rao"], "artist set")
check(QueueBuilder.artistSet("Drake feat. Rihanna") == ["drake", "rihanna"] && QueueBuilder.artistSet("Adele - Topic") == ["adele"], "artist set feat/topic: \(QueueBuilder.artistSet("Drake feat. Rihanna"))")
check(QueueBuilder.isSameRecording(Song(videoId: "1", title: "Hello (Official Video)", artist: "Adele"),
                                   Song(videoId: "2", title: "Hello", artist: "Adele - Topic")), "same recording")
let seed = Song(videoId: "s", title: "Seed", artist: "A")
let candidates = (1...6).map { Song(videoId: "a\($0)", title: "A\($0)", artist: "A") }
    + (1...3).map { Song(videoId: "b\($0)", title: "B\($0)", artist: "B") }
    + [Song(videoId: "v", title: "V", artist: "C", isVideo: true), Song(videoId: "dup", title: "Seed", artist: "A")]
let batch = QueueBuilder.extend([seed], candidates, limit: 10)
check(batch.map(\.videoId) == ["a1", "a2", "a3", "a4", "b1", "b2"], "extend caps artists, drops videos and repeats: \(batch.map(\.videoId))")

// Search (InnertubeParser.parseSearchPage)
let artistRun = #"{"text":"Daft Punk","navigationEndpoint":{"browseEndpoint":{"browseId":"UCdp"}}}"#
let sep = #"{"text":" • "}"#
func thumbText(_ w: Int, _ h: Int) -> String {
    #"{"musicThumbnailRenderer":{"thumbnail":{"thumbnails":[{"url":"https://i.example/x","width":\#(w),"height":\#(h)}]}}}"#
}
func pageTypeText(_ id: String, _ type: String) -> String {
    #"{"browseEndpoint":{"browseId":"\#(id)","browseEndpointContextSupportedConfigs":{"browseEndpointContextMusicConfig":{"pageType":"\#(type)"}}}}"#
}
var searchText = ""
searchText += #"{"contents":{"tabbedSearchResultsRenderer":{"tabs":[{"tabRenderer":{"content":{"sectionListRenderer":{"contents":["#
searchText += #"{"musicCardShelfRenderer":{"title":{"runs":[{"text":"Get Lucky"}]},"subtitle":{"runs":[{"text":"Titre"},\#(sep),\#(artistRun),\#(sep),{"text":"6:09"}]},"onTap":{"watchEndpoint":{"videoId":"top"}},"thumbnail":\#(thumbText(120, 120))}},"#
searchText += #"{"musicCardShelfRenderer":{"title":{"runs":[{"text":"MC Stan"}]},"subtitle":{"runs":[{"text":"Artiste"}]},"onTap":\#(pageTypeText("UCmc", "MUSIC_PAGE_TYPE_ARTIST")),"thumbnail":\#(thumbText(120, 120))"#
searchText += #","contents":[{"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"card1"},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Khuja Mat"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Titre"},\#(sep),{"text":"3:16"}]}}}],"thumbnail":\#(thumbText(60, 60))}}]}},"#
searchText += #"{"musicShelfRenderer":{"contents":["#
searchText += #"{"musicResponsiveListItemRenderer":{"navigationEndpoint":\#(pageTypeText("MPREalbum", "MUSIC_PAGE_TYPE_ALBUM"))"#
searchText += #","overlay":{"musicItemThumbnailOverlayRenderer":{"content":{"musicPlayButtonRenderer":{"playNavigationEndpoint":{"watchEndpoint":{"videoId":"albumplay"}}}}}},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Random Access Memories"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Album"},\#(sep),\#(artistRun)]}}}],"thumbnail":\#(thumbText(60, 60))}},"#
searchText += #"{"musicResponsiveListItemRenderer":{"navigationEndpoint":\#(pageTypeText("VLvid", "MUSIC_PAGE_TYPE_PLAYLIST")),"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Daily Top Music Videos"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Playlist"}]}}}]}},"#
searchText += #"{"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"top"},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Get Lucky"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Titre"},\#(sep),\#(artistRun)]}}}],"thumbnail":\#(thumbText(60, 60))}},"#
searchText += #"{"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"song2"},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"One More Time"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Titre"},\#(sep),\#(artistRun),\#(sep),{"text":"5:20"}]}}}],"thumbnail":\#(thumbText(60, 60))}},"#
searchText += #"{"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"video1"},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Around the World"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Vidéo"},\#(sep),\#(artistRun),\#(sep),{"text":"12 M vues"}]}}}],"thumbnail":\#(thumbText(400, 225))}}"#
searchText += #"],"continuations":[{"nextContinuationData":{"continuation":"NEXT"}}]}}"#
searchText += #"]}}}}]}}}"#
let searchResponse = json(searchText)
let searchResult = Parser.searchPage(searchResponse)
check(searchResult.rows.map(\.key) == ["v:top", "b:UCmc", "v:card1", "b:MPREalbum", "v:song2"], "search page rows: \(searchResult.rows.map(\.key))")
if case .topTrack(let top)? = searchResult.rows.first {
    check(top.artist == "Daft Punk" && top.artistId == "UCdp" && top.durationText == "6:09" && !top.isVideo, "top result read off the card")
} else { check(false, "top result is first") }
check(searchResult.rows.compactMap(\.song).first { $0.videoId == "card1" }?.artist == "MC Stan", "artist card lends its rows its name")
if case .browse(let album)? = searchResult.rows.first(where: { $0.key == "b:MPREalbum" }) {
    check(album.type == .album, "album row read as a page, not its play button")
} else { check(false, "album row kept") }
check(searchResult.continuation == "NEXT", "search continuation token")
let videosPage = Parser.searchPage(searchResponse, includeVideos: true)
check(videosPage.rows.map(\.key) == ["b:MPREalbum", "v:video1"], "videos tab keeps only videos: \(videosPage.rows.map(\.key))")
let continuationJSON = json(#"{"continuationContents":{"x":{"contents":[{"continuationItemRenderer":{"continuationEndpoint":{"commandExecutorCommand":{"commands":[{"other":1},{"continuationCommand":{"token":"EXEC"}}]}}}}]}}}"#)
check(Parser.continuationToken(continuationJSON) == "EXEC", "continuation through a command executor")
let suggestionJSON = json(#"{"contents":[{"searchSuggestionsSectionRenderer":{"contents":[{"searchSuggestionRenderer":{"suggestion":{"runs":[{"text":"daft"},{"text":" punk"}]},"navigationEndpoint":{"searchEndpoint":{"query":"daft punk"}}}},{"searchSuggestionRenderer":{"suggestion":{"runs":[{"text":"daft punk get lucky"}]}}},{"searchSuggestionRenderer":{"navigationEndpoint":{"searchEndpoint":{"query":"daft punk"}}}}]}}]}"#)
check(Parser.searchSuggestions(suggestionJSON) == ["daft punk", "daft punk get lucky"], "search suggestions")
var recents: [SearchHistoryEntry] = []
for i in 0..<25 { recents = SearchHistoryList.recording(SearchHistoryEntry(id: "id\(i)", title: "t", subtitle: "", artworkURL: nil, entityType: .track), in: recents) }
recents = SearchHistoryList.recording(SearchHistoryEntry(id: "ID10", title: "t", subtitle: "", artworkURL: nil, entityType: .track), in: recents)
check(recents.count == 20 && recents.first?.id == "ID10" && recents.filter { $0.id.lowercased() == "id10" }.count == 1, "recents: newest first, one per id, twenty at most")
check(SearchHistoryEntry(id: "MPSPPshow", title: "t", subtitle: "", artworkURL: nil, entityType: .track).corrected.entityType == .other
      && SearchHistoryEntry(id: "q:abc", title: "abc", subtitle: "", artworkURL: nil, entityType: .track).song == nil, "recents: shows and raw queries")

// Motion artwork
check(CanvasRules.fold("Beyoncé - CRAZY IN LOVE (feat. JAY-Z)") == "beyonce crazy in love feat jay z", "canvas: titles folded")
check(CanvasRules.splitArtists("Daft Punk feat. Pharrell Williams & Nile Rodgers") == ["daft punk", "pharrell williams", "nile rodgers"],
      "canvas: credits split: \(CanvasRules.splitArtists("Daft Punk feat. Pharrell Williams & Nile Rodgers"))")
check(CanvasRules.cleaned("Get Lucky (Official Video) | Daft Punk") == "Get Lucky", "canvas: YouTube packaging dropped")
let clip = CanvasArtwork(url: URL(string: "https://a/c.mp4")!, title: "Get Lucky", artist: "Daft Punk, Pharrell Williams", album: "Random Access Memories")
check(clip.matches(title: "GET LUCKY", artist: "Daft Punk", album: nil)
      && !clip.matches(title: "Get Lucky", artist: "Justice", album: nil)
      && !clip.matches(title: "Get Lucky", artist: "Daft Punk", album: "Discovery")
      && !clip.matches(title: "Lose Yourself to Dance", artist: "Daft Punk", album: nil), "canvas: a clip is re-checked against the track")
let exactHit = json(#"{"attributes":{"name":"Get Lucky","artistName":"Daft Punk & Pharrell Williams","albumName":"Random Access Memories"}}"#)
let remixHit = json(#"{"attributes":{"name":"Get Lucky (Remix)","artistName":"Daft Punk","albumName":"Random Access Memories"}}"#)
let otherArtistHit = json(#"{"attributes":{"name":"Get Lucky","artistName":"Justice","albumName":"Random Access Memories"}}"#)
let playlistHit = json(#"{"attributes":{"name":"Get Lucky","artistName":"Daft Punk","albumName":"Daft Punk Essentials"}}"#)
check(AppleMusicCanvas.score(exactHit, title: "Get Lucky", artist: "Daft Punk", album: nil) == 25
      && AppleMusicCanvas.score(exactHit, title: "Get Lucky", artist: "Daft Punk", album: "Random Access Memories") == 45
      && AppleMusicCanvas.score(remixHit, title: "Get Lucky", artist: "Daft Punk", album: "Random Access Memories") == 31,
      "canvas: Apple hits scored: \(String(describing: AppleMusicCanvas.score(remixHit, title: "Get Lucky", artist: "Daft Punk", album: "Random Access Memories")))")
check(AppleMusicCanvas.score(otherArtistHit, title: "Get Lucky", artist: "Daft Punk", album: nil) == nil
      && AppleMusicCanvas.score(playlistHit, title: "Get Lucky", artist: "Daft Punk", album: nil) == nil, "canvas: wrong artist and compilations refused")
let motion = json(#"{"motionDetailSquare":{"video":"https://a/sq.m3u8"},"motionDetailTall":{"video":"https://a/tall.m3u8"}}"#)
let urls = AppleMusicCanvas.motionURLs(motion)
check(urls?.0.absoluteString == "https://a/sq.m3u8" && urls?.1?.absoluteString == "https://a/tall.m3u8"
      && AppleMusicCanvas.tallURL(motion)?.absoluteString == "https://a/tall.m3u8", "canvas: square first, tall behind it")
check(AppleMusicCanvas.albumId(json(#"{"relationships":{"albums":{"data":[{"id":"617154241"}]}}}"#)) == "617154241"
      && AppleMusicCanvas.albumId(json(#"{"relationships":{"albums":{"data":[{"id":"pl.abc"}]}}}"#)) == nil
      && AppleMusicCanvas.albumId(json(#"{"attributes":{"url":"https://music.apple.com/us/album/get-lucky/617154241?i=617154366"}}"#)) == "617154241",
      "canvas: the song's album id")
let webToken = "eyJhbGciOiJFUzI1NiIsImtpZCI6IldlYlBsYXlLaWQifQ.eyJpc3MiOiJBTVBXZWJQbGF5IiwiZXhwIjoyMDAwMDAwMDAwfQ.sig"
let otherToken = "eyJhbGciOiJFUzI1NiIsImtpZCI6Ik90aGVyIn0.eyJpc3MiOiJ4IiwiZXhwIjoxNzAwMDAwMDAwfQ.sig"
check(AppleMusicCanvas.isWebPlayerToken(webToken) && !AppleMusicCanvas.isWebPlayerToken(otherToken)
      && AppleMusicCanvas.expiry(webToken) == Date(timeIntervalSince1970: 2_000_000_000), "canvas: the web player's token and its expiry")
check(AppleMusicCanvas.matches(#"ey[A-Za-z0-9_-]+\.ey[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#, in: "x=\"\(webToken)\";") == [webToken], "canvas: token picked out of a script")
check(TidalCanvas.coverURL("1a2b-3c4d-5e6f-7a8b-9c0d")?.absoluteString == "https://resources.tidal.com/videos/1a2b/3c4d/5e6f/7a8b/9c0d/1280x1280.mp4"
      && TidalCanvas.coverURL("1a2b-3c4d") == nil, "canvas: Tidal video cover path")
check(TidalCanvas.isMatch("Get Lucky", ["Daft Punk", "Pharrell Williams"], want: "get lucky", wantArtist: "Daft Punk")
      && !TidalCanvas.isMatch("Get Lucky (Remix)", ["Daft Punk"], want: "Get Lucky", wantArtist: "Daft Punk"), "canvas: Tidal match")
let community = CommunityCanvas.parse(json(#"{"items":[{"song":"Blinding Lights","artist":"The Weeknd","album":"After Hours","url":"https://c/1.mp4"},{"song":"Nope","artist":"X"}]}"#)["items"] as! [JSON])
check(community.count == 1, "canvas: community entries without a clip skipped")
check(CommunityCanvas.find(in: community, title: "Blinding Lights (Official Audio)", artist: "The Weeknd", album: nil)?.url.absoluteString == "https://c/1.mp4"
      && CommunityCanvas.find(in: community, title: "Blinding Lights", artist: "The Weeknd", album: "Dawn FM") == nil, "canvas: community index matched")

// Apple artist header
let artistHTML = #"<html><script type="application/json" id="serialized-server-data">[{"data":{"sections":[{"items":[{"artistLogo":{"dictionary":{"url":"https://is1/logo/{w}x{h}bb.{f}","width":2000,"height":500}},"artwork":{"dictionary":{"url":"https://is1/hero/{w}x{h}{c}.{f}","width":3000,"height":2000,"bgColor":"1a2b3c","textColor1":"f0e0d0"}},"videoArtwork":{"dictionary":{"motionArtistSquare1x1":{"video":"https://mvod/artist.m3u8","previewFrame":{"bgColor":"102030","textColor1":"ffffff"}}}},"keyColor":"fa2d48"}]}]}}]</script></html>"#
let artistArt = AppleArtistArtRepository.parse(artistHTML)
check(artistArt?.heroURL.absoluteString == "https://is1/hero/1200x800bb.jpg" && artistArt?.logoURL?.absoluteString == "https://is1/logo/1000x250bb.png"
      && artistArt?.logoAspect == 4 && artistArt?.videoURL?.absoluteString == "https://mvod/artist.m3u8",
      "apple artist: hero, logo and clip: \(String(describing: artistArt))")
check(artistArt?.background == 0x102030 && artistArt?.accent == 0xFFFFFF && artistArt?.keyColor == 0xFA2D48, "apple artist: the clip's own colours")
let plainArtistHTML = #"<script id="serialized-server-data">{"artistLogo":null,"artwork":null,"colorBackdropArtwork":{"dictionary":{"url":"https://is1/bd/{w}x{h}.{f}","width":100,"height":100,"bgColor":"000000"}}}</script>"#
let plainArt = AppleArtistArtRepository.parse(plainArtistHTML)
check(plainArt?.logoURL == nil && plainArt?.videoURL == nil && plainArt?.heroURL.absoluteString == "https://is1/bd/1200x1200.jpg"
      && plainArt?.accent == 0, "apple artist: no logo, backdrop artwork")
check(AppleArtistArtRepository.parse("<html></html>") == nil, "apple artist: a page without the data")

// Radio: mixes sorted by their English titles
func mix(_ shown: String, _ english: String, _ id: String) -> KeyedMix {
    KeyedMix(item: ShelfItem(title: shown, subtitle: "", browseId: id), englishTitle: english)
}
let mixSections = MixSections.group([
    mix("Mix Découverte", "Discover Mix", "VL2"),
    mix("Supermix Détente", "Chill Supermix", "VL3"),
    mix("Mix Détente 2", "Chill Mix 2", "VL4"),
    mix("Mon Supermix", "My Supermix", "VL1"),
    mix("Modern Punjabi Beats", "Modern Punjabi Beats", "VL5"),
    mix("Mix Détente 1", "Chill Mix 1", "VL6"),
    mix("Mon mix 1", "My Mix 1", "VL7"),
    mix("Mix Découverte", "Discover Mix", "VL2"),
])
check(mixSections.stations.map(\.title) == ["Mon Supermix", "Mix Découverte"], "mixes: named mixes as tiles in order: \(mixSections.stations.map(\.title))")
check(mixSections.yours.map(\.title) == ["Modern Punjabi Beats", "Mon mix 1"], "mixes: the listener's own")
check(mixSections.moods.count == 1 && mixSections.moods[0].name == "Mix Détente"
      && mixSections.moods[0].items.map(\.title) == ["Supermix Détente", "Mix Détente 1", "Mix Détente 2"],
      "mixes: a mood's Supermix then its numbered mixes: \(mixSections.moods.map { ($0.name, $0.items.map(\.title)) })")
let englishMoods = MixSections.group([mix("Feel Good Mix 1", "Feel Good Mix 1", "a"), mix("Feel Good Supermix", "Feel Good Supermix", "b")])
check(englishMoods.moods.first?.name == "Feel Good" && englishMoods.moods.first?.items.map(\.title) == ["Feel Good Supermix", "Feel Good Mix 1"],
      "mixes: an English mood keeps its name")

// Pasted links
check(MusicLink.parse("https://www.youtube.com/watch?v=col4Krj-05Y") == .track("col4Krj-05Y")
      && MusicLink.parse("Écoute ça https://youtu.be/col4Krj-05Y?si=abc") == .track("col4Krj-05Y")
      && MusicLink.parse("music.youtube.com/watch?v=abc&list=RDAMVMabc") == .track("abc")
      && MusicLink.parse("https://music.youtube.com/playlist?list=OLAK5uy_x") == .page("VLOLAK5uy_x")
      && MusicLink.parse("https://youtube.com/shorts/xyz") == .track("xyz")
      && MusicLink.parse("https://music.youtube.com/channel/UCabc") == .page("UCabc")
      && MusicLink.parse("https://music.youtube.com/search?q=daft+punk") != nil
      && MusicLink.parse("daft punk") == nil && MusicLink.parse("https://example.com/watch?v=x") == nil,
      "links: YouTube and YouTube Music links read")

// Plain YouTube search (WEB client)
let webSearch = Parser.youtubeSearch(json("""
{"contents":{"twoColumnSearchResultsRenderer":{"primaryContents":{"sectionListRenderer":{"contents":[
 {"itemSectionRenderer":{"contents":[
  {"videoRenderer":{"videoId":"col4Krj-05Y","title":{"runs":[{"text":"Un son"}]},
    "ownerText":{"runs":[{"text":"Artiste - Topic","navigationEndpoint":{"browseEndpoint":{"browseId":"UCx"}}}]},
    "lengthText":{"simpleText":"3:12"},
    "thumbnail":{"thumbnails":[{"url":"https://i.ytimg.com/vi/col4Krj-05Y/a.jpg?sqp=1","width":360},{"url":"https://i.ytimg.com/vi/col4Krj-05Y/b.jpg","width":720}]}}},
  {"videoRenderer":{"videoId":"live1","title":{"runs":[{"text":"En direct"}]},"ownerText":{"runs":[{"text":"Chaîne"}]}}},
  {"reelShelfRenderer":{"items":[{"videoRenderer":{"videoId":"short1","title":{"runs":[{"text":"Short"}]},"lengthText":{"simpleText":"0:30"}}}]}},
  {"lockupViewModel":{"contentId":"lock1","contentType":"LOCKUP_CONTENT_TYPE_VIDEO",
    "contentImage":{"thumbnailViewModel":{"image":{"sources":[{"url":"https://i.ytimg.com/vi/lock1/c.jpg","width":480}]},
      "overlays":[{"thumbnailOverlayBadgeViewModel":{"thumbnailBadges":[{"thumbnailBadgeViewModel":{"text":"4:05"}}]}}]}},
    "metadata":{"lockupMetadataViewModel":{"title":{"content":"Autre son"},
      "metadata":{"contentMetadataViewModel":{"metadataRows":[{"metadataParts":[{"text":{"content":"Une chaîne"}}]}]}}}}}}
 ]}},
 {"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"NEXT"}}}}
]}}}}}
"""))
let webSongs = webSearch.rows.compactMap { row -> Song? in if case .track(let song) = row { return song } else { return nil } }
check(webSongs.map(\.videoId) == ["col4Krj-05Y", "lock1"], "youtube search: videos in order, no live or Shorts: \(webSongs.map(\.videoId))")
check(webSongs.first?.artist == "Artiste" && webSongs.first?.artistId == "UCx" && webSongs.first?.durationText == "3:12"
      && webSongs.first?.thumbnailURL?.absoluteString == "https://i.ytimg.com/vi/col4Krj-05Y/b.jpg" && webSongs.first?.isVideo == true,
      "youtube search: a video row reads: \(String(describing: webSongs.first))")
check(webSongs.last?.title == "Autre son" && webSongs.last?.artist == "Une chaîne" && webSongs.last?.durationText == "4:05",
      "youtube search: a lockup row reads")
check(webSearch.continuation == "NEXT" && SearchFilter.youtube.params == "EgIQAQ==", "youtube search: next page and video filter")

// Playlist shelf: own rows, suggestions apart, continuation
func plRow(_ id: String, _ title: String) -> String {
    #"{"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"\#(id)","playlistSetVideoId":"s\#(id)"},"flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"\#(title)"}]}}},{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"Artiste"}]}}}]}}"#
}
let playlistPage = Parser.page(json(#"{"contents":{"twoColumnBrowseResultsRenderer":{"secondaryContents":{"sectionListRenderer":{"contents":[{"musicPlaylistShelfRenderer":{"contents":[\#(plRow("a1", "Un")),\#(plRow("a2", "Deux")),{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"PL2"}}}}]}},{"musicShelfRenderer":{"title":{"runs":[{"text":"Suggestions"}]},"contents":[\#(plRow("s1", "Sugg")),\#(plRow("a1", "Un"))]}}]}}}}}"#), fallbackTitle: "P")
check(playlistPage.songs.map(\.videoId) == ["a1", "a2"] && playlistPage.suggested.map(\.videoId) == ["s1"] && playlistPage.continuation == "PL2",
      "playlist: own rows, suggestions apart, next page: \(playlistPage.songs.map(\.videoId)) \(playlistPage.suggested.map(\.videoId)) \(String(describing: playlistPage.continuation))")
let playlistMore = Parser.playlistShelf(json(#"{"onResponseReceivedActions":[{"appendContinuationItemsAction":{"continuationItems":[\#(plRow("a3", "Trois")),{"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"PL3"}}}}]}}]}"#))
check(playlistMore?.songs.map(\.videoId) == ["a3"] && playlistMore?.continuation == "PL3", "playlist: an appended page reads as more rows")
let albumLike = Parser.playlistShelf(json(#"{"contents":{"twoColumnBrowseResultsRenderer":{"secondaryContents":{"sectionListRenderer":{"contents":[{"musicShelfRenderer":{"contents":[\#(plRow("t1", "Piste"))]}}]}}}}}"#))
check(albumLike == nil, "playlist: an album's track shelf is not a playlist")

// Song info
let watchHTML = #"<script>var ytInitialPlayerResponse = {"videoDetails":{"videoId":"abcdefghijk","viewCount":"2345678","shortDescription":"Provided to YouTube\nReleased on: 2020-05-17\nAuto-generated"}};var x = "}";</script><script>var ytInitialData = {"contents":{"videoPrimaryInfoRenderer":{"likeButtonViewModel":{"buttonViewModel":{"title":"12 k"}}},"x":{"title":"a } brace"}},"engagementPanels":[{"engagementPanelSectionListRenderer":{"targetId":"engagement-panel-comments-section","header":{"engagementPanelTitleHeaderRenderer":{"contextualInfo":{"runs":[{"text":"345"}]}}}}}],"music":{"videoDescriptionMusicSectionRenderer":{"rows":[{"infoRowRenderer":{"title":{"simpleText":"Composer"},"defaultMetadata":{"simpleText":"Ann Lee, Bob Ray"}}}]}}};</script>"#
let info = SongInfoRepository.parse(watchHTML, videoId: "abcdefghijk")
check(info?.views == "2\(Locale.current.decimalSeparator ?? ".")3M" && info?.likes == "12 k" && info?.comments == "345" && info?.releaseDate != nil
      && info?.credits.first?.names == ["Ann Lee", "Bob Ray"] && info?.failed == false,
      "song info: counts, date and credits off the watch page: \(String(describing: info))")
check(SongInfoRepository.parse(watchHTML, videoId: "zzzzzzzzzzz") == nil, "song info: another video's page is refused")
check(SongInfoRepository.compactCount(950) == "950" && SongInfoRepository.compactCount(100_000) == "100K", "song info: compact counts")
let creditsPage = SongInfoRepository.parseCreditsPage(json(#"{"x":[{"dismissableDialogContentSectionRenderer":{"title":{"runs":[{"text":"Interprètes"}]},"subtitle":{"runs":[{"text":"Daft Punk"}]}}},{"dismissableDialogContentSectionRenderer":{"title":{"runs":[{"text":"Auteurs"}]},"subtitle":{"runs":[{"text":"Thomas Bangalter\nGuy-Manuel de Homem-Christo"}]}}}]}"#))
check(creditsPage.map(\.role) == ["Interprètes", "Auteurs"] && creditsPage.last?.names.count == 2, "song info: the credits page")

// Music video renditions and the audio ceiling
let videoResponse = json(#"""
{"playabilityStatus":{"status":"OK"},"playerConfig":{"audioConfig":{"loudnessDb":4.5}},"streamingData":{"adaptiveFormats":[
 {"itag":137,"mimeType":"video/mp4; codecs=\"avc1.640028\"","width":1920,"height":1080,"bitrate":4000000,"url":"https://v/1080"},
 {"itag":248,"mimeType":"video/webm; codecs=\"vp9\"","width":1920,"height":1080,"bitrate":3000000,"url":"https://v/vp9"},
 {"itag":134,"mimeType":"video/mp4; codecs=\"avc1.4d401e\"","width":640,"height":360,"bitrate":600000,"url":"https://v/360"},
 {"itag":136,"mimeType":"video/mp4; codecs=\"avc1.4d401f\"","width":1280,"height":720,"bitrate":1500000,"url":"https://v/720"},
 {"itag":140,"mimeType":"audio/mp4; codecs=\"mp4a.40.2\"","bitrate":130000,"url":"https://a/140"},
 {"itag":139,"mimeType":"audio/mp4; codecs=\"mp4a.40.5\"","bitrate":49000,"url":"https://a/139"}]}}
"""#)
let renditions = StreamResolver.videoRenditions(from: videoResponse, client: .ios)
check(renditions.map(\.height) == [360, 720, 1080], "video: H.264 heights, lowest first, no VP9: \(renditions.map(\.height))")
check(StreamResolver.pick(renditions, maxHeight: 480)?.height == 360 && StreamResolver.pick(renditions, maxHeight: 144)?.height == 360,
      "video: the tallest under the ceiling, else the lowest")
let medium = StreamResolver.stream(from: videoResponse, client: .ios)
let low = StreamResolver.stream(from: videoResponse, client: .ios, maxKbps: 64)
check(medium?.url.absoluteString == "https://a/140" && low?.url.absoluteString == "https://a/139" && medium?.loudnessDb == 4.5,
      "quality: Medium takes 128 kbps, Low the 48 kbps rung, loudness read: \(String(describing: low?.url))")

// Listening stats and the recorder
let statsDir = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("listen-\(UUID().uuidString)")
let stats = ListeningStats(directory: statsDir)
var utc = Calendar(identifier: .gregorian)
utc.timeZone = TimeZone(identifier: "UTC")!
stats.calendar = utc
let recorder = ListeningRecorder(stats: stats)
let day1 = Date(timeIntervalSince1970: 1_780_000_000) // a Thursday
let trackA = Song(videoId: "aaaaaaaaaaa", title: "A", artist: "Artiste, Invité", album: "Disque", durationText: "1:00", albumId: "MPREa")
let trackB = Song(videoId: "bbbbbbbbbbb", title: "B", artist: "Autre", durationText: "4:00")
for second in stride(from: 0, through: 40, by: 2) { recorder.onSample(trackA, durationMs: 60_000, now: day1.addingTimeInterval(Double(second))) }
recorder.onStopped()
// An hour paused is not an hour of listening.
recorder.onSample(trackB, durationMs: 240_000, now: day1.addingTimeInterval(100))
recorder.onSample(trackB, durationMs: 240_000, now: day1.addingTimeInterval(3_700))
recorder.onStopped()
let lifetime = stats.summary(.allTime, today: day1)
check(lifetime.songs.first?.song.videoId == "aaaaaaaaaaa" && lifetime.songs.first?.ms == 40_000 && lifetime.songs.first?.plays == 1,
      "stats: 40 s of A, one play at the 30 s floor: \(String(describing: lifetime.songs.first))")
check(lifetime.songs.last?.ms == 5_000 && lifetime.songs.last?.plays == 0, "stats: a gap is capped at 5 s and is no play")
check(lifetime.artists.first?.title == "Artiste" && lifetime.albums.first?.browseId == "MPREa" && lifetime.distinctArtists == 2,
      "stats: the lead artist and the album are charted: \(lifetime.artists.map(\.title))")
check(lifetime.totalMs == 45_000 && lifetime.busiestDay != nil && stats.memberSince() != nil, "stats: totals, biggest day, member since")
let nextYear = stats.summary(.thisWeek, today: day1.addingTimeInterval(400 * 86_400))
check(nextYear.isEmpty, "stats: another week has nothing")
let reopened = ListeningStats(directory: statsDir)
check(reopened.summary(.allTime, today: day1).totalMs == 45_000, "stats: what was flushed reads back from disk")
// Backup: settings and history out and back
let suite = UserDefaults(suiteName: "backup-check-\(UUID().uuidString)")!
suite.set(true, forKey: "content.hideRecents")
suite.set(480, forKey: "video.height")
suite.set("low", forKey: "audio.qualityWifi")
suite.set("x", forKey: "unrelated.key")
let exported = Backup.export(defaults: suite, stats: stats)
let restoreSuite = UserDefaults(suiteName: "backup-restore-\(UUID().uuidString)")!
let restoreStats = ListeningStats(directory: statsDir.appendingPathComponent("restore"))
let restored = try? Backup.restore(exported, defaults: restoreSuite, stats: restoreStats)
check(restored?.settings == 3 && restoreSuite.bool(forKey: "content.hideRecents") && restoreSuite.integer(forKey: "video.height") == 480
      && restoreSuite.string(forKey: "audio.qualityWifi") == "low" && restoreSuite.object(forKey: "unrelated.key") == nil,
      "backup: this app's settings travel, typed: \(String(describing: restored))")
check(restoreStats.summary(.allTime, today: day1).totalMs == 45_000, "backup: the history travels")
check((try? Backup.restore(Data(#"{"app":"Autre","version":1}"#.utf8))) == nil, "backup: another app's file is refused")
try? FileManager.default.removeItem(at: statsDir)

// Scrobbling
check(MD5.hex("") == "d41d8cd98f00b204e9800998ecf8427e" && MD5.hex("abc") == "900150983cd24fb0d6963f7d28e17f72"
      && MD5.hex("The quick brown fox jumps over the lazy dog") == "9e107d9d372bb6826bd81d3542a419d6"
      && MD5.hex("12345678901234567890123456789012345678901234567890123456789012345678901234567890") == "57edf4a22be3c955ac49da2e2107b67a", "MD5 vectors")
check(LastFM.signature(["method": "auth.getMobileSession", "api_key": "k", "username": "u"], secret: "s")
      == MD5.hex("api_keykmethodauth.getMobileSessionusernameus"), "last.fm: the signature is the sorted pairs and the secret")
check(String(data: LastFM.formBody(["track": "A & B", "artist": "Été"]), encoding: .utf8) == "artist=%C3%89t%C3%A9&track=A%20%26%20B",
      "last.fm: form body escaped")
check(primaryArtistName("AC/DC, Brian & Co") == "AC/DC" && primaryArtistName("Simon & Garfunkel") == "Simon", "scrobble: the lead artist")
check(Scrobbler.threshold(durationSeconds: 200, minDuration: 30, fraction: 0.5, maxDelay: 180) == 100_000
      && Scrobbler.threshold(durationSeconds: 600, minDuration: 30, fraction: 0.5, maxDelay: 180) == 180_000
      && Scrobbler.threshold(durationSeconds: 25, minDuration: 30, fraction: 0.5, maxDelay: 180) == nil, "scrobble: when a track counts")
let brainz = String(data: ListenBrainz.body(PendingScrobble(artist: "A", track: "T", album: nil, duration: 200, timestamp: 1_700_000_000, targets: []), playingNow: false), encoding: .utf8) ?? ""
check(brainz.contains(#""listen_type":"single""#) && brainz.contains(#""listened_at":1700000000"#) && brainz.contains(#""duration_ms":200000"#),
      "listenbrainz: a single listen: \(brainz)")

// Listen Together
check(PartyCode.normalize("ab c1o2") == "ABC102" && PartyCode.normalize("abcdl1") == "ABCD11" && PartyCode.normalize("abc") == nil,
      "party: codes normalise like the server's")
var partyClock = PartyClock()
partyClock.sample(sentMs: 1_000, serverMs: 5_100, receivedMs: 1_200)
partyClock.sample(sentMs: 2_000, serverMs: 9_999, receivedMs: 2_900)
check(partyClock.synced && partyClock.offsetMs == 4_000 && partyClock.serverNow(10_000) == 14_000,
      "party: the shortest round trip sets the offset: \(partyClock.offsetMs)")
let statePlaying = PartyPlayback(json: json(#"{"seq":4,"isPlaying":true,"positionMs":42000,"anchorMs":100000,"track":{"videoId":"abcdefghijk","title":"T","durationMs":200000}}"#))
check(PartyClock.playhead(statePlaying, serverNow: 103_500) == 45_500 && PartyClock.playhead(statePlaying, serverNow: 99_000) == 42_000,
      "party: the playhead runs from the anchor, held before it")
let welcome = PartyFrame.parse(#"{"type":"welcome","serverMs":5,"you":{"memberId":"m1","displayName":"Moi","isHost":true},"party":{"code":"ABC123","maxMembers":5,"members":[{"memberId":"m1","connected":true}],"queue":{"seq":2,"index":0,"items":[{"videoId":"abcdefghijk"}]},"playback":{"seq":3}}}"#)
if case .welcome(let you, let party, _)? = welcome {
    check(you?.isHost == true && party.code == "ABC123" && party.queue.items.first?.videoId == "abcdefghijk" && party.playback.seq == 3,
          "party: a welcome frame reads")
} else {
    check(false, "party: a welcome frame reads")
}
check(PartyFrame.control("seek", ["positionMs": 9]) == #"{"action":"seek","positionMs":9,"type":"control"}"#, "party: a control frame")
check(JamInviteLink.parse("https://bitchord.kushagrasingh.in/invite/abc123")?.code == "ABC123"
      && JamInviteLink.parse("bitchord://party/XYZ789?server=https%3A%2F%2Fmy.host")?.server == "https://my.host"
      && JamInviteLink.url("abc123") == "https://bitchord.kushagrasingh.in/invite/ABC123", "party: invite links")

if case .activity(let entry)? = PartyFrame.parse(#"{"type":"activity","action":"pause","by":"Léa","atMs":77}"#) {
    check(entry.by == "Léa" && entry.atMs == 77 && entry.action == "pause", "party: an activity frame reads")
} else {
    check(false, "party: an activity frame reads")
}
let preview = PartyPreview(json: json(#"{"code":"ABC123","hostName":"Sam","memberCount":2,"maxMembers":4,"isFull":false,"members":[{"displayName":"Sam","isHost":true},{"displayName":"Léa"}]}"#))
check(preview.hostName == "Sam" && preview.memberCount == 2 && preview.members.count == 2 && preview.members[0].isHost,
      "party: a preview reads")

// Local music
check(LocalLibrary.isAudio("a.FLAC") && LocalLibrary.isAudio("x.m4a") && !LocalLibrary.isAudio("cover.jpg") && !LocalLibrary.isAudio("noext"),
      "local: audio files by extension")
let guessed = LocalLibrary.guess(fileName: "01 - Daft Punk - One More Time.mp3")
check(guessed.track == 1 && guessed.artist == "Daft Punk" && guessed.title == "One More Time",
      "local: a file name read as track, artist and title: \(guessed)")
let plain = LocalLibrary.guess(fileName: "2049.flac")
check(plain.track == nil && plain.artist == nil && plain.title == "2049", "local: a number alone is a title: \(plain)")
func localTrack(_ path: String, _ title: String, artist: String = "A", album: String? = nil, number: Int? = nil,
                seconds: Double = 200, added: Double = 0) -> LocalTrack {
    LocalTrack(path: path, title: title, artist: artist, album: album, durationSeconds: seconds, trackNumber: number,
               artworkFile: nil, added: Date(timeIntervalSince1970: added), modified: Date(timeIntervalSince1970: added), size: 1)
}
let localSet = [
    localTrack("Rock/b.mp3", "Beta", artist: "X & Y", album: "Al", number: 2, added: 2),
    localTrack("Rock/a.mp3", "alpha", artist: "X", album: "Al", number: 1, added: 1),
    localTrack("memo.m4a", "Memo", seconds: 12, added: 3),
]
check(LocalLibrary.sorted(localSet, by: .titleAscending).map(\.title) == ["alpha", "Beta", "Memo"]
      && LocalLibrary.sorted(localSet, by: .dateAdded).first?.title == "Memo", "local: sorts")
check(LocalLibrary.isNonMusic(localSet[2]) && !LocalLibrary.isNonMusic(localSet[0]), "local: short clips are not music")
let albums = LocalLibrary.groups(localSet, by: .albums)
check(albums.count == 1 && albums[0].tracks.map(\.title) == ["alpha", "Beta"], "local: an album in track order")
check(LocalLibrary.groups(localSet, by: .artists).map(\.title) == ["A", "X"], "local: artists by their first name credited")
check(LocalLibrary.groups(localSet, by: .folders).map(\.title) == ["/", "Rock"], "local: folders")
check(localSet[0].videoId == "local:Rock/b.mp3" && LocalLibrary.path(of: localSet[0].videoId) == "Rock/b.mp3"
      && LocalLibrary.durationText(3725) == "1:02:05", "local: ids and durations")

// Spotify import
check(SpotifyImport.playlistId("https://open.spotify.com/playlist/37i9dQZF1DXcBWIGoYBM5M?si=abc") == "37i9dQZF1DXcBWIGoYBM5M"
      && SpotifyImport.playlistId("spotify:playlist:37i9dQZF1DXcBWIGoYBM5M") == "37i9dQZF1DXcBWIGoYBM5M"
      && SpotifyImport.playlistId("https://example.com/playlist/37i9dQZF1DXcBWIGoYBM5M") == nil
      && SpotifyImport.playlistId("https://open.spotify.com/album/37i9dQZF1DXcBWIGoYBM5M") == nil, "spotify: playlist links")
let embedHTML = #"<html><script id="__NEXT_DATA__" type="application/json">{"props":{"pageProps":{"state":{"data":{"entity":{"name":"Mix","trackList":[{"title":"One More Time","subtitle":"Daft Punk"},{"title":" "}]}},"settings":{"session":{"accessToken":"tok"}}}}}}</script></html>"#
if let embed = try? SpotifyImport.parseEmbed(embedHTML) {
    check(embed.title == "Mix" && embed.tracks == [SpotifyImportTrack(title: "One More Time", artist: "Daft Punk")] && embed.token == "tok",
          "spotify: the embed page reads")
} else {
    check(false, "spotify: the embed page reads")
}
let pathfinderPage = SpotifyImport.parsePathfinder(json(#"{"data":{"playlistV2":{"content":{"totalCount":150,"items":[{"itemV2":{"data":{"name":"Song","artists":{"items":[{"profile":{"name":"A"}},{"profile":{"name":"B"}}]}}}}]}}}}"#))
check(pathfinderPage?.tracks == [SpotifyImportTrack(title: "Song", artist: "A, B")] && pathfinderPage?.total == 150, "spotify: a pathfinder page reads")
let spotifyCandidates = [
    Song(videoId: "v1", title: "One More Time (Official Video)", artist: "Daft Punk", isVideo: true),
    Song(videoId: "s1", title: "One More Time", artist: "Someone Else"),
    Song(videoId: "s2", title: "One More Time", artist: "Daft Punk"),
]
check(SpotifyImport.best(spotifyCandidates, for: SpotifyImportTrack(title: "One More Time", artist: "Daft Punk"))?.videoId == "s2",
      "spotify: the song by the same artist wins")

// Equaliser
check(EqPreset.matching(EqPreset.rock.bands) == .rock && EqPreset.matching([1, 0, 0, 0, 0, 0, 0]) == .custom, "eq: presets by their bands")
let boosted = EqCurve.manual([0, 0, 0, 6, 0, 0, 0])
check(boosted.preampDb < -2.9 && boosted.preampDb > -3.1 && abs(boosted.responseDb(at: 1_000) - 6) < 0.1,
      "eq: a 6 dB bell peaks at 6 dB and half of it is taken back: \(boosted.preampDb)")
check(EqCurve.tone(x: 5, y: 0, focused: false).gainsDb[EqLayout.toneHigh] == 6 && EqLayout.label(14_000) == "14k" && EqLayout.label(60) == "60",
      "eq: the tone pad and band labels")
func sinePeak(_ dsp: EqualizerDSP, hz: Double, channels: Int = 1) -> [Float] {
    let rate = 48_000.0, frames = 9_600
    let buffers = (0..<channels).map { _ in (0..<frames).map { Float(0.25 * sin(2 * Double.pi * hz * Double($0) / rate)) } }
    var peaks = [Float](repeating: 0, count: channels)
    let pointers = (0..<channels).map { _ in UnsafeMutablePointer<Float>.allocate(capacity: frames) }
    for channel in 0..<channels { pointers[channel].initialize(from: buffers[channel], count: frames) }
    dsp.process(pointers, frames: frames)
    for channel in 0..<channels {
        for frame in (frames / 2)..<frames { peaks[channel] = max(peaks[channel], abs(pointers[channel][frame])) }
        pointers[channel].deallocate()
    }
    return peaks
}
let flatDSP = EqualizerDSP()
flatDSP.configure(sampleRate: 48_000, channels: 1)
check(abs(sinePeak(flatDSP, hz: 1_000)[0] - 0.25) < 0.001, "eq: flat leaves the audio alone")
let bellDSP = EqualizerDSP()
bellDSP.setTarget(EqCurve.manual([0, 0, 0, 6, 0, 0, 0]), balance: 0)
bellDSP.configure(sampleRate: 48_000, channels: 1)
let bellPeak = sinePeak(bellDSP, hz: 1_000)[0]
check(abs(bellPeak - Float(0.25 * pow(10, 3.0 / 20))) < 0.01, "eq: +6 dB at 1 kHz less 3 dB make-up is +3 dB: \(bellPeak)")
let balanceDSP = EqualizerDSP()
balanceDSP.setTarget(.flat, balance: -1)
balanceDSP.configure(sampleRate: 48_000, channels: 2)
let balanced = sinePeak(balanceDSP, hz: 440, channels: 2)
check(balanced[0] > 0.24 && balanced[1] < 0.001, "eq: balance all the way left silences the right: \(balanced)")

// Artist signatures
check(ArtistSignatures.normalizeBase("  https://sig.example.com/// ") == "https://sig.example.com"
      && ArtistSignatures.isValidBase("https://a.b") && !ArtistSignatures.isValidBase("ftp://a.b") && !ArtistSignatures.isValidBase(""),
      "signatures: base urls")
check(ArtistSignatures.effectiveBase(enabled: false, base: "https://a.b") == nil
      && ArtistSignatures.effectiveBase(enabled: true, base: "https://a.b/") == "https://a.b",
      "signatures: the base is asked only when on")
check(ArtistSignatures.key("Beyoncé!", base: "https://a.b") == ArtistSignatures.key("beyonce", base: "https://a.b/"),
      "signatures: names fold")
let signatureAnswer = #"""
{"signatures":[
 {"asset":{"url":"https://cdn.example.com/a.png","width":400,"height":400},"license":{"status":"known"},"verification":"verified"},
 {"asset":{"url":"https://cdn.example.com/b.svg?v=2","width":900,"height":300},"license":{"status":"known"},"verification":"unverified"},
 {"original_url":"https://cdn.example.com/c.svg","license":{"status":"unknown"},"verification":"artist_verified"}
]}
"""#
let signaturePick = ArtistSignatures.parse(Data(signatureAnswer.utf8))
check(signaturePick?.imageURL.absoluteString == "https://cdn.example.com/b.svg?v=2" && signaturePick?.isVector == true
      && signaturePick.map { abs($0.aspect - 3) < 0.001 } == true,
      "signatures: a known licence and a vector win: \(String(describing: signaturePick))")
check(ArtistSignatures.parse(Data(#"{"matches":[{"name":"A"},{"name":"B"}]}"#.utf8)) == nil,
      "signatures: an ambiguous name gives nothing")

// Versions
let pairAnswer = #"""
{"contents":{"playlistPanelVideoWrapperRenderer":{
 "primaryRenderer":{"playlistPanelVideoRenderer":{"videoId":"VID","title":{"runs":[{"text":"Song (Official Video)"}]},
   "longBylineText":{"runs":[{"text":"Artist"},{"text":" • "},{"text":"1M views"}]},
   "navigationEndpoint":{"watchEndpoint":{"watchEndpointMusicSupportedConfigs":{"watchEndpointMusicConfig":{"musicVideoType":"MUSIC_VIDEO_TYPE_OMV"}}}}}},
 "counterpart":[{"counterpartRenderer":{"playlistPanelVideoRenderer":{"videoId":"AUD","title":{"runs":[{"text":"Song"}]},
   "longBylineText":{"runs":[{"text":"Artist"},{"text":" • "},{"text":"Album"}]},
   "navigationEndpoint":{"watchEndpoint":{"watchEndpointMusicSupportedConfigs":{"watchEndpointMusicConfig":{"musicVideoType":"MUSIC_VIDEO_TYPE_ATV"}}}}}},
  "segmentMap":{"segment":[{"primaryVideoStartTimeMilliseconds":"20000","counterpartVideoStartTimeMilliseconds":"0","durationMilliseconds":"180000"}]}}]
}}}
"""#
let pairRoot = (try? JSONSerialization.jsonObject(with: Data(pairAnswer.utf8))) as? JSON ?? [:]
let audioPair = Parser.versionPair(pairRoot, videoId: "VID", wantAudio: true)
check(audioPair?.song.videoId == "AUD" && audioPair?.song.isVideo == false && audioPair?.timeMap?.map(30_000) == 10_000
      && audioPair?.timeMap?.map(5_000) == 0,
      "versions: a video's paired song and where its moments fall")
let videoPair = Parser.versionPair(pairRoot, videoId: "AUD", wantAudio: false)
check(videoPair?.song.videoId == "VID" && videoPair?.song.isVideo == true && videoPair?.timeMap?.map(10_000) == 30_000
      && videoPair?.timeMap?.map(500_000) == 200_000,
      "versions: a song's paired video, its map read the other way")
check(Parser.versionPair(pairRoot, videoId: "VID", wantAudio: false) == nil, "versions: a video has no video to pair with")
let videoSong = Song(videoId: "v1", title: "Song (Official Video)", artist: "Artist", durationText: "3:40", isVideo: true)
let versionCandidates = [
    Song(videoId: "c1", title: "Song (Cover)", artist: "Someone", durationText: "3:20"),
    Song(videoId: "c2", title: "Song", artist: "Other Band", durationText: "3:20"),
    Song(videoId: "c3", title: "Song", artist: "Artist", durationText: "3:20"),
]
check(Versions.official(versionCandidates, for: videoSong, wantAudio: true)?.videoId == "c3"
      && Versions.official(Array(versionCandidates.prefix(2)), for: videoSong, wantAudio: true) == nil,
      "versions: the official song, never a cover or another artist's")
check(Versions.queries(for: videoSong) == ["Song Artist", "Song"], "versions: queries")

// Artist facts
check(ArtistFacts.canonical("Hip-Hop") == "Hip-Hop" && ArtistFacts.canonical("rnb") == "R&B" && ArtistFacts.canonical("seen live") == nil
      && ArtistFacts.canonical("  Indie Rock ") == "Indie Rock" && ArtistFacts.canonical("K-pop") == "K-Pop",
      "facts: tags as genres")
let topTags = #"{"toptags":{"tag":[{"name":"seen live"},{"name":"electronica"},{"name":"Electronic"},{"name":"french"},{"name":"house"},{"name":"disco"}]}}"#
check(ArtistFacts.genres(fromTopTags: Data(topTags.utf8)) == ["Electronic", "House"], "facts: the first two genres, once each")
let staleEntry = ArtistFacts.Stored(key: "a", genres: [], genresAt: 0, image: nil, browseId: "UC1", cardAt: 0)
check(!ArtistFacts.wants(staleEntry, genres: false, now: Date()) && ArtistFacts.wants(staleEntry, genres: true, now: Date()),
      "facts: only what is missing is asked")

// Best part
var heatMarkers: [String] = []
for i in 0..<100 {
    // A falling curve with a bump from 40 % to 50 % of a 200 s track.
    let heat = 0.6 - Double(i) * 0.004 + ((40..<50).contains(i) ? 0.35 : 0)
    heatMarkers.append(#"{"startMillis":"\#(i * 2_000)","durationMillis":"2000","intensityScoreNormalized":"\#(heat)"}"#)
}
let heatAnswer = #"{"frameworkUpdates":{"entityBatchUpdate":{"mutations":[{"payload":{"macroMarkersListEntity":{"markersList":{"markerType":"MARKER_TYPE_HEATMAP","markers":["#
    + heatMarkers.joined(separator: ",") + "]}}}}]}}}"
let heatRoot = (try? JSONSerialization.jsonObject(with: Data(heatAnswer.utf8))) as? JSON ?? [:]
let heat = BestPart.parseHeatmap(heatRoot)
check(heat?.segmentMs == 2_000 && heat?.intensity.count == 100, "best part: the heat markers")
let peak = heat.flatMap { BestPart.peakMs($0, durationMs: 200_000) }
check(peak.map { $0 >= 76_000 && $0 <= 82_000 } == true, "best part: the bump above the trend: \(String(describing: peak))")
let chorusLines = [
    LyricLine(timeMs: 10_000, text: "Verse one line"), LyricLine(timeMs: 20_000, text: "Here comes the hook"),
    LyricLine(timeMs: 25_000, text: "Sing it again"), LyricLine(timeMs: 40_000, text: "Verse two line"),
    LyricLine(timeMs: 60_000, text: "Here comes the hook"), LyricLine(timeMs: 65_000, text: "Sing it again"),
]
check(BestPart.chorusMs(chorusLines, durationMs: 180_000) == 20_000
      && BestPart.pick(nil, lines: chorusLines, durationMs: 180_000) == BestPartStart(startMs: 19_750, source: .lyrics),
      "best part: the chorus's first time round, snapped to its line")
check(BestPart.pick(nil, lines: [], durationMs: 200_000) == BestPartStart(startMs: 60_000, source: .fallback)
      && BestPart.isYouTubeId("dQw4w9WgXcQ") && !BestPart.isYouTubeId("local:/a.mp3"),
      "best part: the fallback, and which ids have a curve")

// Replay year
var nightHours = Array(repeating: Int64(0), count: 24)
nightHours[23] = 40; nightHours[1] = 20; nightHours[14] = 40
check(ReplayYear.personality(nightHours) == .nightOwl && ReplayYear.personality(Array(repeating: 0, count: 24)) == nil,
      "replay year: a night owl, and nothing heard is no label")
func yearTrack(_ id: String, _ artist: String, _ date: String, _ ms: Int64) -> ListenTrack {
    ListenTrack(id: id, title: "T" + id, artist: artist, ms: ms, plays: 1, days: [date: DayStats(ms: ms, plays: 1)])
}
var march = ListenBucket(month: "2026-03")
march.tracks = ["a": yearTrack("a", "Alpha", "2026-03-04", 900_000), "b": yearTrack("b", "Beta", "2026-03-04", 300_000)]
march.artists = ["alpha": ListenName(name: "Alpha", ms: 900_000, plays: 1, days: ["2026-03-04": DayStats(ms: 900_000, plays: 1)]),
                 "beta": ListenName(name: "Beta", ms: 300_000, plays: 1, days: ["2026-03-04": DayStats(ms: 300_000, plays: 1)])]
march.days = ["4": 1_200_000]
march.hours[21] = 1_200_000
var june = ListenBucket(month: "2026-06")
june.tracks = ["c": yearTrack("c", "Gamma", "2026-06-10", 600_000)]
june.artists = ["gamma": ListenName(name: "Gamma", ms: 600_000, plays: 1, days: ["2026-06-10": DayStats(ms: 600_000, plays: 1)])]
june.days = ["10": 600_000]
let yearData = ListeningStats.yearData(2026, buckets: [june, march])
check(yearData.monthTops.map(\.month) == ["2026-03", "2026-06"] && yearData.dayMs["2026-03-04"] == 1_200_000
      && yearData.busiestDaySong?.videoId == "a" && yearData.summary.minutes == 30,
      "replay year: months in order, days, the busiest day's song")
let replayYear = ReplayYear(yearData, genresFor: { _ in [] })
check(replayYear.slides.first == .opener && replayYear.slides.contains(.months) && !replayYear.slides.contains(.genres)
      && replayYear.clips[.songReveal]?.videoId == "a" && replayYear.clips[.artistReveal]?.videoId == "a",
      "replay year: the cards told, and the number one kept for its reveal")
check(ReplayYear.yearShown(DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 12, day: 4).date!,
                           calendar: Calendar(identifier: .gregorian)) == 2026
      && ReplayYear.yearShown(DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 11, day: 30).date!,
                              calendar: Calendar(identifier: .gregorian)) == nil,
      "replay year: only offered in December")

// Playlist order
let plBefore = ["a", "b", "c", "d", "e"]
check(PlaylistOrder.moves(current: plBefore, target: plBefore).isEmpty, "playlist order: nothing changed, nothing sent")
let plOneDrag = ["a", "d", "b", "c", "e"]
let plOneMoves = PlaylistOrder.moves(current: plBefore, target: plOneDrag)
check(plOneMoves == [PlaylistMove(setVideoId: "d", before: "b")], "playlist order: one drag is one move")
let plToEnd = ["b", "c", "d", "e", "a"]
check(PlaylistOrder.moves(current: plBefore, target: plToEnd) == [PlaylistMove(setVideoId: "a", before: nil)],
      "playlist order: to the end moves before nothing")
let plReversed = Array(plBefore.reversed())
check(PlaylistOrder.apply(PlaylistOrder.moves(current: plBefore, target: plReversed), to: plBefore) == plReversed
      && PlaylistOrder.apply(PlaylistOrder.moves(current: plBefore, target: plOneDrag), to: plBefore) == plOneDrag,
      "playlist order: the moves land on the target")
check(PlaylistOrder.moves(current: plBefore, target: ["a", "b", "c", "d"]).isEmpty
      && PlaylistOrder.moves(current: ["a", "a"], target: ["a", "a"]).isEmpty,
      "playlist order: a list that changed underneath is left alone")

// Romanization: only lyrics with letters outside Latin are sent
check(LyricsTranslation.hasNonLatinLetters("こんにちは") && LyricsTranslation.hasNonLatinLetters("Привет")
      && LyricsTranslation.hasNonLatinLetters("사랑해 baby"), "romanization: kana, Cyrillic and Hangul are not Latin")
check(!LyricsTranslation.hasNonLatinLetters("Déjà vu, œuvre, Straße — 1, 2, 3 ♪")
      && !LyricsTranslation.hasNonLatinLetters(""), "romanization: accented Latin and punctuation need nothing")

// Artist credits: each linked name opens its own page
let creditRefs = [ArtistRef(name: "Bedoes 2115", browseId: "UC1"), ArtistRef(name: "Lanek", browseId: "UC2")]
let creditSegs = ArtistCredits.segments("Bedoes 2115 & lanek", creditRefs)
check(creditSegs.map(\.text) == ["Bedoes 2115", " & ", "lanek"] && creditSegs[2].credit?.browseId == "UC2"
      && creditSegs[1].credit == nil, "credits: names cut out of the line, its own spelling kept")
let creditSplit = ArtistCredits.credits(artist: "CBW, Monday Waxie & slowez", artists: nil, primaryArtistId: "UC9")
check(creditSplit.map(\.name) == ["CBW", "Monday Waxie", "slowez"] && creditSplit.map(\.browseId) == ["UC9", nil, nil],
      "credits: an unlinked line splits on its joiners, the id kept for the lead only")
check(ArtistCredits.credits(artist: "x", artists: creditRefs, primaryArtistId: nil) == creditRefs,
      "credits: linked artists win over the line")

// Taste profile: signals fade, the station is re-ranked and filtered
var fading = Affinity()
fading.add(4, at: 0, halfLife: 100)
check(abs(fading.value(at: 100, halfLife: 100) - 2) < 0.001 && abs(fading.value(at: 0, halfLife: 100) - 4) < 0.001,
      "taste: a score halves over its half-life")
fading.add(1, at: 100, halfLife: 100)
check(abs(fading.score - 3) < 0.001 && fading.count == 2, "taste: a new signal adds to what is left")

let tasteDay = TasteDecay.day
let tasteNow = Date(timeIntervalSince1970: 1_000 * tasteDay)
let tasteProfile = TasteProfile(file: nil)
let lovedSong = Song(videoId: "love1", title: "Loved", artist: "Loved Band", durationText: "3:00")
let hatedSong = Song(videoId: "hate1", title: "Hated", artist: "Hated Band", durationText: "3:00")
for _ in 0..<4 { tasteProfile.record(.completed, song: lovedSong, now: tasteNow.addingTimeInterval(-5 * tasteDay)) }
tasteProfile.record(.liked, song: lovedSong, now: tasteNow.addingTimeInterval(-5 * tasteDay))
tasteProfile.record(.skippedEarly, song: hatedSong, now: tasteNow)
tasteProfile.record(.notInterested, song: hatedSong, now: tasteNow)
let station = [
    Song(videoId: "s1", title: "Station One", artist: "Stranger", durationText: "3:00"),
    Song(videoId: "s2", title: "Another Hated", artist: "Hated Band", durationText: "3:00"),
    hatedSong,
    Song(videoId: "s3", title: "Deep Cut", artist: "Loved Band", durationText: "3:00"),
]
let familiarRanker = TasteRanker(state: tasteProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0, random: { 1 })
let familiarOrder = familiarRanker.rank(station).map(\.song.videoId)
check(!familiarOrder.contains("hate1"), "taste: a track turned down leaves the station")
check(familiarOrder.first == "s3", "taste: familiar leans on the artists the listener loves")
check(familiarOrder.last == "s2", "taste: a disliked artist sinks")
let discoveryOrder = TasteRanker(state: tasteProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 1, random: { 1 })
    .rank(station).map(\.song.videoId)
check(discoveryOrder.first == "s1", "taste: discovery leans on artists never heard")

let recentProfile = TasteProfile(file: nil)
recentProfile.record(.completed, song: station[0], now: tasteNow.addingTimeInterval(-3600))
let recentOrder = TasteRanker(state: recentProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 1 })
    .rank([station[0], Song(videoId: "n1", title: "New", artist: "Newcomer", durationText: "3:00")]).map(\.song.videoId)
check(recentOrder.first == "n1", "taste: a track heard an hour ago waits")

let spread = TasteRanker(state: TasteState(), now: 0, context: nil, discovery: 0.3, random: { 1 }).rank([
    Song(videoId: "a1", title: "A1", artist: "Alpha", durationText: "3:00"),
    Song(videoId: "a2", title: "A2", artist: "Alpha", durationText: "3:00"),
    Song(videoId: "b1", title: "B1", artist: "Beta", durationText: "3:00"),
]).map(\.song.videoId)
check(spread == ["a1", "b1", "a2"], "taste: one artist does not play twice running")

var blockState = TasteState()
blockState.blockedArtists["stranger"] = "Stranger"
check(TasteRanker(state: blockState, now: 0, context: nil, discovery: 0.3, random: { 1 }).isFiltered(station[0]),
      "taste: a blocked artist is never offered")

let evening = ListeningContext.at(Date(timeIntervalSince1970: 0), route: .headphones,
                                  calendar: { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "UTC")!; return c }())
check(evening.slot == "night" && evening.key == "night|week|headphones" && evening.label == "la nuit, au casque",
      "taste: the listening moment from the hour, the day and the output")
let contextProfile = TasteProfile(file: nil)
contextProfile.record(.completed, song: lovedSong, context: evening, now: tasteNow)
check(contextProfile.snapshot().contextArtists["night|week|headphones#loved band"] != nil,
      "taste: listening learns the artist for the moment too")
contextProfile.record(.liked, song: hatedSong, context: evening, now: tasteNow)
check(contextProfile.snapshot().contextArtists["night|week|headphones#hated band"] == nil,
      "taste: a star is not about the moment")
contextProfile.reset()
check(contextProfile.snapshot().isEmpty, "taste: the profile resets")

// Taste profile: started from the stars and Replay, favourites slipped in
let seedProfile = TasteProfile(file: nil)
let starred = Song(videoId: "star1", title: "Starred", artist: "Fav Artist", durationText: "3:00")
let mostPlayed = Song(videoId: "top1", title: "Most Played", artist: "Fav Artist", durationText: "3:00")
check(seedProfile.seedIfNeeded(liked: [starred], played: [(song: mostPlayed, plays: 12)], genres: { _ in [] }, now: tasteNow),
      "taste seed: runs the first time")
let seeded = seedProfile.snapshot()
check(seeded.seeded == true && seeded.songs["star1"]?.score == 3 && abs((seeded.songs["top1"]?.score ?? 0) - 4.5) < 0.001
      && seeded.lastPlayed.isEmpty, "taste seed: stars and plays weigh in, nothing counts as just heard")
check(!seedProfile.seedIfNeeded(liked: [starred], played: [], genres: { _ in [] }, now: tasteNow),
      "taste seed: never twice")
seedProfile.reset()
check(seedProfile.snapshot().seeded == true && seedProfile.snapshot().songs.isEmpty
      && !seedProfile.seedIfNeeded(liked: [starred], played: [], genres: { _ in [] }, now: tasteNow),
      "taste seed: a reset starts from zero, not from the stars again")

let favProfile = TasteProfile(file: nil)
favProfile.seedIfNeeded(liked: [starred], played: [(song: mostPlayed, plays: 12)], genres: { _ in [] }, now: tasteNow)
let favRanker = TasteRanker(state: favProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 1 })
let favStation = [Song(videoId: "r1", title: "Radio Track", artist: "Fav Artist", durationText: "3:00")]
let favPicks = favRanker.favourites([starred, mostPlayed, lovedSong], near: favStation, excluding: [])
check(favPicks.map(\.videoId) == ["top1", "star1"], "taste favourites: by the station's artists, best loved first")
check(favRanker.favourites([starred], near: [station[0]], excluding: []).isEmpty,
      "taste favourites: none that does not fit what is playing")
check(favRanker.favourites([starred, mostPlayed], near: favStation, excluding: [mostPlayed]).map(\.videoId) == ["star1"],
      "taste favourites: never one already queued")
favProfile.record(.completed, song: starred, now: tasteNow.addingTimeInterval(-3600))
let favAfter = TasteRanker(state: favProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 1 })
check(!favAfter.favourites([starred], near: favStation, excluding: []).contains { $0.videoId == "star1" },
      "taste favourites: not one heard an hour ago")
check(TasteRanker.favouriteInterval(discovery: 0) == 4 && TasteRanker.favouriteInterval(discovery: 0.3) == 6
      && TasteRanker.favouriteInterval(discovery: 0.95) == nil, "taste favourites: the slider sets how often")

// Taste profile: artists picked by hand, and neighbours learned without genres
let pickProfile = TasteProfile(file: nil)
pickProfile.choose(ChosenArtist(name: "Picked Star", browseId: "UCp", thumbnailURL: nil), true)
let pickStation = [
    Song(videoId: "u1", title: "Unknown One", artist: "Somebody", durationText: "3:00"),
    Song(videoId: "u2", title: "Unknown Two", artist: "Someone Else", durationText: "3:00"),
    Song(videoId: "p1", title: "Picked Song", artist: "Picked Star", durationText: "3:00"),
]
let pickOrder = TasteRanker(state: pickProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 1 })
    .rank(pickStation).map(\.song.videoId)
check(pickOrder.first == "p1", "taste picks: an artist picked by hand leads the station")
check(pickProfile.chosenArtists.map(\.name) == ["Picked Star"], "taste picks: kept by name")
pickProfile.choose(ChosenArtist(name: "Picked Star", browseId: "UCp", thumbnailURL: nil), false)
check(pickProfile.chosenArtists.isEmpty, "taste picks: let go")

let nearProfile = TasteProfile(file: nil)
nearProfile.choose(ChosenArtist(name: "Picked Star", browseId: nil, thumbnailURL: nil), true)
nearProfile.linkArtists("Picked Star", to: ["Someone Else"], now: tasteNow)
let nearRanker = TasteRanker(state: nearProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 1 })
let nearStation = [pickStation[0], pickStation[1]] + (3...6).map {
    Song(videoId: "f\($0)", title: "Filler \($0)", artist: "Filler \($0)", durationText: "3:00")
}
let nearOrder = nearRanker.rank(nearStation).map(\.song.videoId)
check(nearOrder.first == "u2", "taste neighbours: a neighbour of a loved artist moves up, genres or not")
check(nearRanker.score(pickStation[1], position: 0, count: 1).reason == "Proche de Picked Star, que vous aimez",
      "taste neighbours: why, by the loved artist's name")
check(nearProfile.snapshot().links?[TasteProfile.linkKey("picked star", "someone else")] != nil
      && TasteProfile.linkKey("b", "a") == TasteProfile.linkKey("a", "b"), "taste neighbours: one link both ways")

let stationProfile = TasteProfile(file: nil)
let seedTrack = Song(videoId: "seed", title: "Seed", artist: "Seed Artist", durationText: "3:00")
_ = stationProfile.rerank(pickStation, TasteRequest(seedTitle: "Seed", seedArtist: seedTrack.artist), now: tasteNow)
let weakLink = stationProfile.snapshot().links?[TasteProfile.linkKey("seed artist", "somebody")]?.score ?? 0
stationProfile.record(.completed, song: pickStation[0], now: tasteNow)
let strongLink = stationProfile.snapshot().links?[TasteProfile.linkKey("seed artist", "somebody")]?.score ?? 0
check(weakLink > 0 && strongLink > weakLink + 0.5, "taste neighbours: a station links a little, a full listen confirms it")

// Taste, further: no artist twice running, the moment, the weekly figure,
// heard-together likeness, learned exploration, fresh and ignored tracks,
// Home's order, the daily mixes and a change of direction
let alphaSong = Song(videoId: "al1", title: "Alpha One", artist: "Alpha", durationText: "3:00")
let tailOrder = TasteRanker(state: TasteState(), now: 0, context: nil, discovery: 0.3, recent: [alphaSong], random: { 1 })
    .rank([Song(videoId: "al2", title: "Alpha Two", artist: "Alpha", durationText: "3:00"),
           Song(videoId: "be1", title: "Beta One", artist: "Beta", durationText: "3:00")]).map(\.song.videoId)
check(tailOrder == ["be1", "al2"], "taste more: a batch does not open on the artist the queue ends with")

let carMoment = ListeningContext(hour: 15, weekend: true, route: .car)
let lateMoment = ListeningContext(hour: 23, weekend: false, route: .speaker)
check(MomentMood.of(carMoment) == .lively && MomentMood.of(lateMoment) == .calm
      && MomentMood.of(ListeningContext(hour: 15, weekend: true, route: .speaker)) == .neutral,
      "taste more: the road is lively, late at night calm")
check(MomentMood.energy(title: "Piano Ballad (Acoustic)", genres: []) < 0
      && MomentMood.energy(title: "Club Remix", genres: ["house"]) > 0
      && MomentMood.energy(title: "Song", genres: []) == 0, "taste more: energy guessed from genres and title")
let calmTrack = Song(videoId: "calm", title: "Night Piano", artist: "Quiet One", durationText: "3:00")
let loudTrack = Song(videoId: "loud", title: "Club Remix", artist: "Loud One", durationText: "3:00")
let plainTrack = Song(videoId: "plain", title: "Song", artist: "Plain One", durationText: "3:00")
let lateOrder = TasteRanker(state: TasteState(), now: 0, context: lateMoment, discovery: 0, random: { 1 })
    .rank([loudTrack, calmTrack, plainTrack]).map(\.song.videoId)
let roadOrder = TasteRanker(state: TasteState(), now: 0, context: carMoment, discovery: 0, random: { 1 })
    .rank([calmTrack, loudTrack, plainTrack]).map(\.song.videoId)
check(lateOrder.first == "calm" && roadOrder.first == "loud", "taste more: the station leans with the moment")

let weekProfile = TasteProfile(file: nil)
let weekStation = [Song(videoId: "w1", title: "W1", artist: "Wa", durationText: "3:00"),
                   Song(videoId: "w2", title: "W2", artist: "Wb", durationText: "3:00")]
_ = weekProfile.rerank(weekStation, TasteRequest(), now: tasteNow)
weekProfile.record(.completed, song: weekStation[0], now: tasteNow)
weekProfile.record(.skippedEarly, song: weekStation[1], now: tasteNow)
weekProfile.record(.completed, song: lovedSong, now: tasteNow)
let thisWeek = weekProfile.weeklyStats(4, now: tasteNow)
check(thisWeek.count == 4 && thisWeek.last?.stat == WeekStat(completed: 1, skipped: 1)
      && thisWeek.last?.week == TasteProfile.weekKey(tasteNow), "taste more: only the algorithm's picks count in the week")
check(WeekStat(completed: 3, skipped: 1).rate == nil && WeekStat(completed: 4, skipped: 1).rate == 0.8,
      "taste more: a week says something from five tracks")

let coProfile = TasteProfile(file: nil)
func coSong(_ artist: String, _ n: Int) -> Song { Song(videoId: "\(artist)\(n)", title: "T\(n)", artist: artist, durationText: "3:00") }
coProfile.recordSequence([coSong("Ana", 1), coSong("Bo", 1), coSong("Ana", 2), coSong("Bo", 2), coSong("Cy", 1)])
coProfile.recordSequence([coSong("Dee", 1), coSong("Eli", 1)])
let coRanker = TasteRanker(state: coProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 1 })
check(coRanker.likeness("ana", "bo") > 0.5 && coRanker.likeness("ana", "bo") > coRanker.likeness("ana", "eli")
      && abs(coRanker.likeness("ana", "bo") - coRanker.likeness("bo", "ana")) < 1e-9,
      "taste more: artists heard together are alike, both ways")

var betaStat = BetaStat()
for _ in 0..<200 { betaStat.record(true) }
check(betaStat.a + betaStat.b <= 60.001 && betaStat.mean > 0.9, "taste more: a success rate kept to recent trials")
var exploreState = TasteState()
exploreState.artists["known star"] = { var a = Affinity(); a.add(5, at: 0, halfLife: TasteDecay.artist); return a }()
let explored = TasteRanker(state: exploreState, now: 0, context: nil, discovery: 1, random: { 0 })
    .rank([Song(videoId: "k1", title: "K", artist: "Known Star", durationText: "3:00"),
           Song(videoId: "n9", title: "N", artist: "Nobody Yet", durationText: "3:00")])
check(explored.first?.song.videoId == "n9" && explored.first?.reason.hasPrefix(TasteRanker.discoveryReason) == true,
      "taste more: an exploring slot goes to an artist never heard")
check(TasteRanker(state: exploreState, now: 0, context: nil, discovery: 0, random: { 0 }).exploreRate == 0,
      "taste more: no exploring at the familiar end")
var goodLuck = TasteState(); goodLuck.exploration = BetaStat(a: 40, b: 5)
var badLuck = TasteState(); badLuck.exploration = BetaStat(a: 5, b: 40)
check(TasteRanker(state: goodLuck, now: 0, context: nil, discovery: 0.5, random: { 0.5 }).exploreRate
      > TasteRanker(state: badLuck, now: 0, context: nil, discovery: 0.5, random: { 0.5 }).exploreRate,
      "taste more: discoveries that land make it explore more")

let freshScore = TasteRanker(state: exploreState, now: 0, context: nil, discovery: 0.3, random: { 1 })
    .score(Song(videoId: "new", title: "New One", artist: "Known Star", durationText: "3:00"), position: 0, count: 1)
check(freshScore.reason == "Du nouveau de Known Star, que vous aimez", "taste more: something new from a loved artist")

let ignoredProfile = TasteProfile(file: nil)
let ignoredTrack = Song(videoId: "ig", title: "Ignored", artist: "Somebody Else", durationText: "3:00")
for day in 0..<4 { _ = ignoredProfile.rerank([ignoredTrack], TasteRequest(), now: tasteNow.addingTimeInterval(Double(day) * tasteDay)) }
let ignoredRanker = TasteRanker(state: ignoredProfile.snapshot(), now: tasteNow.timeIntervalSince1970 + 4 * tasteDay,
                                context: nil, discovery: 0.3, random: { 1 })
check(ignoredRanker.score(ignoredTrack, position: 0, count: 1).score
      < ignoredRanker.score(Song(videoId: "other", title: "Other", artist: "Somebody Else", durationText: "3:00"), position: 0, count: 1).score,
      "taste more: offered time and again and never played, it sinks")

let shelfOrder = TasteRanker(state: exploreState, now: 0, context: nil, discovery: 0.3, random: { 1 }).ordered([
    HomeShelf(title: "Lead", strapline: nil, items: [ShelfItem(title: "x", subtitle: "Nobody")], isList: false),
    HomeShelf(title: "Plain", strapline: nil, items: [ShelfItem(title: "y", subtitle: "Nobody")], isList: false),
    HomeShelf(title: "Loved", strapline: nil, items: [ShelfItem(title: "z", subtitle: "Album • Known Star • 2020")], isList: false),
], keepFirst: true).map(\.title)
check(shelfOrder == ["Lead", "Loved", "Plain"], "taste more: Home's shelves in the listener's order, the lead kept")

let mixProfile = TasteProfile(file: nil)
let groupA = (1...3).map { Song(videoId: "ma\($0)", title: "A\($0)", artist: "Rock Hero", durationText: "3:00") }
let groupB = (1...3).map { Song(videoId: "mb\($0)", title: "B\($0)", artist: "Jazz Queen", durationText: "3:00") }
_ = mixProfile.seedIfNeeded(liked: groupA + groupB, played: [], genres: { _ in [] }, now: tasteNow)
let mixRanker = TasteRanker(state: mixProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 0.9 })
let twoMixes = mixRanker.dailyMixes(pool: groupA + groupB)
check(twoMixes.count == 2 && twoMixes.allSatisfy { $0.familiar.count == 3 }, "taste mixes: one mix per taste group")
mixProfile.linkArtists("Rock Hero", to: ["Jazz Queen"], amount: 3, now: tasteNow)
let joined = TasteRanker(state: mixProfile.snapshot(), now: tasteNow.timeIntervalSince1970, context: nil, discovery: 0.3, random: { 1 })
    .dailyMixes(pool: groupA + groupB)
check(joined.count == 1 && joined[0].keys.count == 2, "taste mixes: related artists share a mix")
let mixRadio = (1...6).map { Song(videoId: "mr\($0)", title: "R\($0)", artist: "Other \($0)", durationText: "3:00") }
let rockMix = twoMixes.first(where: { $0.keys.contains("rock hero") })
    ?? DailyMix(number: 0, artists: [], keys: [], familiar: [], artworkURLs: [])
let mixList = mixRanker.mixTracks(rockMix, radio: mixRadio, day: 3)
let backToBack = zip(mixList, mixList.dropFirst()).contains { a, b in
    !Set(TasteProfile.artistKeys(a)).isDisjoint(with: TasteProfile.artistKeys(b))
}
check(mixList.count >= 6 && !backToBack, "taste mixes: spread out, never one artist twice running while others are left")
check(mixList == mixRanker.mixTracks(rockMix, radio: mixRadio, day: 3), "taste mixes: the same all day")

let turn = mixRanker.newDirection(pool: groupA + groupB, skipped: [groupA[0], groupA[1], groupA[2]])
check(turn.map { TasteProfile.artistKeys($0.seed) } == ["jazz queen"] && turn?.avoid.contains("rock hero") == true,
      "taste mixes: three skips turn the station to another taste group")

// Player links: the album and the artist's channel, filled in from the watch queue
let bare = Song(videoId: "vid1", title: "Blinding Lights", artist: "The Weeknd", durationText: "3:20")
let ownRow = Song(videoId: "vid1", title: "Blinding Lights", artist: "The Weeknd", album: "After Hours",
                  durationText: "3:20", artistId: "UCweeknd", albumId: "MPREb_after")
let filled = TrackLinks.merge(bare, from: [ownRow])
check(filled.albumId == "MPREb_after" && filled.album == "After Hours" && filled.artistId == "UCweeknd",
      "links: the track's own row gives its album and artist")
let videoCut = Song(videoId: "vid2", title: "Blinding Lights (Official Video)", artist: "The Weeknd", durationText: "4:20", isVideo: true)
let audioTwin = Song(videoId: "vid3", title: "Blinding Lights", artist: "The Weeknd", album: "After Hours",
                     durationText: "3:20", artistId: "UCweeknd", albumId: "MPREb_after")
check(TrackLinks.merge(videoCut, from: [videoCut, audioTwin]).albumId == "MPREb_after",
      "links: a music video takes its song's album")
check(TrackLinks.merge(bare, from: [Song(videoId: "x", title: "Other", artist: "Someone", durationText: "3:00", albumId: "MPREb_x")]).albumId == nil,
      "links: never another track's album")

// Lock screen motion artwork: an HLS clip into one file
let hlsBase = URL(string: "https://example.com/clip/master.m3u8")!
let hlsMaster = """
#EXTM3U
#EXT-X-STREAM-INF:BANDWIDTH=900000,RESOLUTION=540x720,CODECS="avc1.640020"
v540/prog.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=4000000,RESOLUTION=1080x1440,CODECS="avc1.640028"
v1080/prog.m3u8
#EXT-X-STREAM-INF:BANDWIDTH=9000000,RESOLUTION=2048x2732
v2048/prog.m3u8
"""
let hlsVariants = MotionClipFile.variants(hlsMaster, base: hlsBase) ?? []
check(hlsVariants.count == 3 && hlsVariants[0].width == 540 && hlsVariants[1].url.absoluteString == "https://example.com/clip/v1080/prog.m3u8",
      "motion clip: the master playlist's renditions")
check(MotionClipFile.pick(hlsVariants)?.width == 1080, "motion clip: the widest rendition up to 1080")
let hlsMediaBase = URL(string: "https://example.com/clip/v1080/prog.m3u8")!
let hlsMedia = """
#EXTM3U
#EXT-X-MAP:URI="init.mp4"
#EXTINF:4.0,
seg0.m4s
#EXTINF:4.0,
seg1.m4s
#EXT-X-ENDLIST
"""
let hlsPieces = MotionClipFile.pieces(hlsMedia, base: hlsMediaBase) ?? []
check(hlsPieces.map { $0.url.lastPathComponent } == ["init.mp4", "seg0.m4s", "seg1.m4s"],
      "motion clip: the init segment, then every fragment")
let hlsRanged = """
#EXTM3U
#EXT-X-MAP:URI="clip.mp4",BYTERANGE="800@0"
#EXT-X-BYTERANGE:1000@800
clip.mp4
#EXT-X-BYTERANGE:500
clip.mp4
"""
let rangedPieces = MotionClipFile.pieces(hlsRanged, base: hlsMediaBase) ?? []
check(rangedPieces.map(\.range) == [0...799, 800...1799, 1800...2299], "motion clip: byte ranges, carried on")
check(MotionClipFile.pieces("#EXTM3U\n#EXTINF:4,\na.ts\n#EXTINF:4,\nb.ts\n", base: hlsMediaBase) == nil,
      "motion clip: MPEG-TS fragments are not a file")
check(MotionClipFile.pieces("#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI=\"k\"\n#EXT-X-MAP:URI=\"i.mp4\"\n#EXTINF:4,\na.m4s\n", base: hlsMediaBase) == nil,
      "motion clip: an encrypted clip is left alone")
check(MotionClipFile.attributeList(#"BANDWIDTH=1,CODECS="avc1,mp4a",RESOLUTION=2x3"#)["CODECS"] == "avc1,mp4a",
      "motion clip: quoted attributes keep their commas")

print(failed == 0 ? "All checks passed." : "\(failed) check(s) failed.")
exit(failed == 0 ? 0 : 1)
