import AVFoundation
import CryptoKit
import Foundation
import Security

/// Listen Together (ListenTogether.kt): a six-character code, up to a few
/// signed-in devices on one party server, all playing the same thing at the
/// same instant. The server's state is the truth; this device keeps a clock
/// offset to it and answers "where should I be now" locally.
@MainActor
final class ListenTogether: ObservableObject {
    static let shared = ListenTogether()

    static let defaultServer = "https://bitchord-listen-together.onrender.com"

    enum Connection { case idle, connecting, live, reconnecting }

    @Published private(set) var code: String?
    @Published private(set) var you: PartyMember?
    @Published private(set) var members: [PartyMember] = []
    @Published private(set) var maxMembers = 5
    @Published private(set) var hostOnlyControl = false
    @Published private(set) var playback = PartyPlayback()
    @Published private(set) var queue = PartyQueue()
    @Published private(set) var connection: Connection = .idle
    @Published var error: String?
    @Published private(set) var clock = PartyClock()
    @Published var busy = false
    /// "Activité récente": newest first, this party only, at most 100.
    @Published private(set) var activity: [PartyActivity] = []

    var roundTripMs: Int64 { clock.synced ? clock.bestRoundTripMs : 0 }

    /// The invite for a code, pointing at whichever server holds the party.
    func inviteLink(_ partyCode: String) -> String {
        JamInviteLink.url(partyCode, customServer: customServer.isEmpty ? nil : serverBase)
    }

    var inParty: Bool { code != nil }
    var isHost: Bool { you?.isHost == true }
    /// Host-only control is on and this device is not the host.
    var controlsLocked: Bool { inParty && hostOnlyControl && !isHost }

    /// The one device that tops the party's queue up with AutoPlay
    /// (autoplaySupplierId): the host while connected, otherwise the lowest
    /// connected member id, except in a party locked to its host, which waits.
    var autoplaySupplierId: String? {
        guard inParty else { return nil }
        let host = members.first { $0.isHost && $0.connected }?.memberId
        if hostOnlyControl { return host }
        return host ?? members.filter(\.connected).map(\.memberId).min()
    }

    private let defaults = UserDefaults.standard
    private var token: String?
    private var socket: URLSessionWebSocketTask?
    private var socketTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?

    var customServer: String {
        get { defaults.string(forKey: "party.server") ?? "" }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespaces), forKey: "party.server")
            objectWillChange.send()
        }
    }

    var serverBase: String {
        let custom = customServer.trimmingCharacters(in: CharacterSet(charactersIn: " /"))
        guard !custom.isEmpty else { return Self.defaultServer }
        return custom.hasPrefix("http://") || custom.hasPrefix("https://") ? custom : "https://" + custom
    }

    var nickname: String {
        get { defaults.string(forKey: "party.nickname") ?? "" }
        set { defaults.set(newValue, forKey: "party.nickname"); objectWillChange.send() }
    }

    private init() {
        // A party survives the app going away: rejoin with the slot's token.
        if let saved = defaults.string(forKey: "party.code"), let savedToken = Keychain.read("party.token.\(saved)") {
            code = saved
            token = savedToken
            connection = .connecting
            Task { await refreshSnapshot(); connect(); PartySync.shared.start() }
        }
    }

    // MARK: Identity

    struct Identity {
        let userId: String
        let deviceId: String
        let name: String
        let avatar: String?
    }

    /// Pseudonyms derived per server from a secret kept on this phone, so two
    /// servers cannot link the listener (PartyPseudonyms).
    func identity() -> Identity? {
        guard let session = AccountStore.shared.session else { return nil }
        let name = [nickname, session.name ?? "", session.handle ?? ""]
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
        guard let name, let secret = Self.pseudonymSecret() else { return nil }
        let account = session.dataSyncId ?? session.handle ?? name
        return Identity(
            userId: Self.derive(secret, serverBase, "user:\(account):"),
            deviceId: Self.derive(secret, serverBase, "device:\(Self.deviceId())"),
            name: name,
            avatar: session.photoURL?.absoluteString
        )
    }

    static func derive(_ secret: String, _ server: String, _ subject: String) -> String {
        func field(_ value: String) -> String { "\(value.count):\(value)" }
        let message = field("bit-chord/party-pseudonym/v1") + field(canonicalServer(server)) + field(subject)
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: Data(secret.utf8)))
        return mac.map { String(format: "%02x", $0) }.joined().prefix(32).description
    }

    static func canonicalServer(_ raw: String) -> String {
        let fallback = raw.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        guard let components = URLComponents(string: raw.trimmingCharacters(in: .whitespaces)),
              let scheme = components.scheme?.lowercased(), let host = components.host?.lowercased() else { return fallback }
        var out = "\(scheme)://\(host)"
        if let port = components.port, !((scheme == "https" && port == 443) || (scheme == "http" && port == 80)) { out += ":\(port)" }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        return out + path
    }

    private static func deviceId() -> String {
        if let saved = UserDefaults.standard.string(forKey: "party.deviceId") { return saved }
        let fresh = UUID().uuidString
        UserDefaults.standard.set(fresh, forKey: "party.deviceId")
        return fresh
    }

    private static func pseudonymSecret() -> String? {
        if let saved = Keychain.read("party.pseudonymSecret") { return saved }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return nil }
        let secret = Data(bytes).base64EncodedString()
        return Keychain.write("party.pseudonymSecret", secret) ? secret : nil
    }

    // MARK: Create, join, leave

    func create(maxMembers: Int = 5) async {
        await enter(path: "/api/parties", extra: ["maxMembers": maxMembers, "autoplayEnabled": PlayerModel.shared.autoplay])
    }

    func join(_ raw: String) async {
        guard let parsed = JamInviteLink.parse(raw) else {
            error = "Un code de session fait six lettres ou chiffres."
            return
        }
        await join(code: parsed.code, server: parsed.server)
    }

    /// Joins `code`, on `server` when the invite named one. Leaving the party
    /// this device is in comes first.
    func join(code partyCode: String, server: String?) async {
        if inParty, partyCode != code { await leave() }
        if let server { customServer = server }
        await enter(path: "/api/parties/\(partyCode)/join", extra: [:], code: partyCode)
    }

    /// Who is in a party, before committing a slot to it. Unauthenticated, so
    /// a code read out works as well as a link.
    func preview(_ raw: String, server: String? = nil) async -> PartyPreview? {
        guard let partyCode = PartyCode.normalize(raw) else {
            error = "Un code de session fait six lettres ou chiffres."
            return nil
        }
        busy = true
        error = nil
        defer { busy = false }
        let base = server.map { $0.hasPrefix("http") ? $0 : "https://" + $0 } ?? serverBase
        guard let url = URL(string: "\(base)/api/parties/\(partyCode)/preview") else {
            error = "Adresse de serveur invalide"
            return nil
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 30
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON
            if (200..<300).contains(status), let json { return PartyPreview(json: json) }
            // A server older than previews answers its router's plain-text 404:
            // without a face to show, the confirmation is still a confirmation.
            if status == 404 && json == nil { return PartyPreview(code: partyCode) }
            switch status {
            case 404: error = "Aucune session avec ce code"
            case 409: error = "Cette session est complète"
            case 429: error = "Trop de tentatives, réessayez dans un instant"
            default: error = json?.s("message") ?? "Le serveur de session ne répond pas (\(status))"
            }
        } catch {
            self.error = error.localizedDescription
        }
        return nil
    }

    // MARK: Host controls

    func setMaxMembers(_ value: Int) { control("setMaxMembers", ["maxMembers": min(max(value, 2), 10)]) }
    func kick(_ memberId: String) { control("kick", ["memberId": memberId]) }
    func setHostOnlyControl(_ enabled: Bool) { control("setHostOnlyControl", ["enabled": enabled]) }
    func setAutoplay(_ enabled: Bool) { control("setAutoplay", ["enabled": enabled]) }

    private func enter(path: String, extra: JSON, code knownCode: String? = nil) async {
        guard let who = identity() else {
            error = "Connectez-vous pour écouter ensemble."
            return
        }
        busy = true
        error = nil
        defer { busy = false }
        var body: JSON = ["userId": who.userId, "deviceId": who.deviceId, "displayName": who.name]
        if let avatar = who.avatar { body["avatarUrl"] = avatar }
        for (key, value) in extra { body[key] = value }
        do {
            let json = try await post(path, body: body, token: knownCode.flatMap { Keychain.read("party.token.\($0)") })
            guard let partyCode = json.s("code"), let partyToken = json.s("token") else {
                throw PartyError(message: "Réponse inattendue du serveur de session")
            }
            if !inParty { PartySync.shared.stashPersonalQueue() }
            leaveSocket()
            code = partyCode
            token = partyToken
            you = PartyMember(json: json.o("you"))
            apply(PartySnapshot(json: json.o("party")))
            defaults.set(partyCode, forKey: "party.code")
            _ = Keychain.write("party.token.\(partyCode)", partyToken)
            clock.reset()
            activity = []
            connection = .connecting
            connect()
            PartySync.shared.start()
        } catch {
            self.error = Self.describe(error)
        }
    }

    func leave() async {
        guard let code else { return }
        let held = token
        leaveSocket()
        self.code = nil
        token = nil
        you = nil
        members = []
        playback = PartyPlayback()
        queue = PartyQueue()
        activity = []
        connection = .idle
        defaults.removeObject(forKey: "party.code")
        Keychain.delete("party.token.\(code)")
        PartySync.shared.restorePersonalQueue()
        if let held { _ = try? await post("/api/parties/\(code)/leave", body: [:], token: held) }
    }

    private func refreshSnapshot() async {
        guard let code, let token else { return }
        var request = URLRequest(url: URL(string: "\(serverBase)/api/parties/\(code)")!)
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        guard let (data, response) = try? await URLSession.shared.data(for: request) else { return }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 || status == 404 {
            // The party is gone, or this slot with it.
            await leave()
            return
        }
        if let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON {
            apply(PartySnapshot(json: json.o("party") ?? json))
        }
    }

    struct PartyError: Error { let message: String }

    private static func describe(_ error: Error) -> String {
        if let party = error as? PartyError { return party.message }
        return error.localizedDescription
    }

    private func post(_ path: String, body: JSON, token: String?) async throws -> JSON {
        guard let url = URL(string: serverBase + path) else { throw PartyError(message: "Adresse de serveur invalide") }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        let json = (try? JSONSerialization.jsonObject(with: data)) as? JSON ?? [:]
        guard (200..<300).contains(status) else {
            switch status {
            case 404: throw PartyError(message: "Aucune session avec ce code")
            case 409: throw PartyError(message: "Cette session est complète")
            case 422: throw PartyError(message: "Connectez-vous pour écouter ensemble.")
            case 429: throw PartyError(message: "Trop de tentatives, réessayez dans un instant")
            default: throw PartyError(message: json.s("message") ?? "Le serveur de session ne répond pas (\(status))")
            }
        }
        return json
    }

    // MARK: Socket

    private func connect() {
        guard let code, let token else { return }
        socketTask?.cancel()
        socketTask = Task { [weak self] in
            var attempt = 0
            while !Task.isCancelled {
                guard let self, self.code == code else { return }
                let base = self.serverBase.replacingOccurrences(of: "https://", with: "wss://")
                    .replacingOccurrences(of: "http://", with: "ws://")
                guard let url = URL(string: "\(base)/ws/parties/\(code)") else { return }
                var request = URLRequest(url: url)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let socket = URLSession.shared.webSocketTask(with: request)
                self.socket = socket
                socket.resume()
                self.startPings()
                do {
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        attempt = 0
                        if self.connection != .live { self.connection = .live }
                        if case .string(let text) = message, let frame = PartyFrame.parse(text) {
                            self.handle(frame)
                        }
                    }
                } catch {
                    socket.cancel(with: .goingAway, reason: nil)
                }
                guard !Task.isCancelled, self.code == code else { return }
                self.connection = .reconnecting
                attempt += 1
                try? await Task.sleep(for: .seconds(min(Double(attempt) * 2, 15)))
            }
        }
    }

    private func leaveSocket() {
        socketTask?.cancel()
        socketTask = nil
        pingTask?.cancel()
        pingTask = nil
        socket?.cancel(with: .normalClosure, reason: nil)
        socket = nil
    }

    /// The clock is measured with every ping, the best sample kept.
    private func startPings() {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            var count = 0
            while !Task.isCancelled {
                guard let self else { return }
                self.send(PartyFrame.encode(["type": "ping", "clientMs": Self.nowMs()]))
                if count % 3 == 2, let position = PartySync.shared.reportedPosition() {
                    self.send(PartyFrame.encode(["type": "report", "positionMs": position.ms, "isPlaying": position.playing]))
                }
                count += 1
                // Quick samples first, then a steady beat.
                try? await Task.sleep(for: .seconds(count < 5 ? 0.6 : 5))
            }
        }
    }

    static func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

    private func send(_ text: String) {
        socket?.send(.string(text)) { _ in }
    }

    func control(_ action: String, _ fields: JSON = [:]) {
        send(PartyFrame.control(action, fields))
    }

    private func handle(_ frame: PartyFrame) {
        switch frame {
        case .welcome(let member, let party, _):
            if let member { you = member }
            apply(party)
        case .pong(let sent, let serverMs):
            clock.sample(sentMs: sent, serverMs: serverMs, receivedMs: Self.nowMs())
        case .state(let next):
            // Only newer states: two pauses at once settle instead of oscillating.
            if next.seq > playback.seq || playback.seq == 0 { playback = next }
            if next.queueSeq > queue.seq { send(PartyFrame.encode(["type": "syncQueue"])) }
        case .queue(let next):
            if next.seq >= queue.seq { queue = next }
        case .members(let list, let max, let hostOnly):
            members = list
            if let max { maxMembers = max }
            if let hostOnly { hostOnlyControl = hostOnly }
            if let id = you?.memberId, let me = list.first(where: { $0.memberId == id }) { you = me }
        case .activity(let entry):
            activity = Array(([entry] + activity).prefix(100))
        case .error(let reason, let message):
            error = message.isEmpty ? nil : message
            // The server restarted or forgot this slot: nothing to reconnect to.
            if reason == "bad_token" || reason == "no_such_party" { Task { await leave() } }
        case .bye(let reason):
            Task { await leave() }
            if reason == "kicked" { error = "L'hôte vous a retiré de la session" }
        }
        PartySync.shared.reconcile()
    }

    private func apply(_ snapshot: PartySnapshot) {
        if !snapshot.code.isEmpty { code = snapshot.code }
        members = snapshot.members
        maxMembers = snapshot.maxMembers
        hostOnlyControl = snapshot.hostOnlyControl
        if snapshot.playback.seq >= playback.seq { playback = snapshot.playback }
        if snapshot.queue.seq >= queue.seq { queue = snapshot.queue }
        if let id = you?.memberId, let me = snapshot.members.first(where: { $0.memberId == id }) { you = me }
    }

    /// Where the party is right now, once the clock is known.
    func partyPositionMs() -> Int64? {
        guard clock.synced else { return nil }
        return PartyClock.playhead(playback, serverNow: clock.serverNow(Self.nowMs()))
    }

    /// How long until a scheduled start lands.
    func msUntilStart() -> Int64 {
        guard clock.synced, playback.isPlaying else { return 0 }
        return max(0, playback.anchorMs - clock.serverNow(Self.nowMs()))
    }
}

/// Holds the player to the party and tells the party what this device did
/// (PartySync): a local action publishes, debounced, then the server's echo
/// is what everyone, this device included, aligns to.
@MainActor
final class PartySync {
    static let shared = PartySync()

    static let tick = 0.7
    static let driftLimitMs: Int64 = 1_200
    static let driftStrikes = 2
    static let driftCooldown = 6.0
    static let pausedToleranceMs: Int64 = 400
    static let alignToleranceMs: Int64 = 120
    static let seekReportFloorMs: Int64 = 1_000
    static let publishDebounce = 0.12
    static let intentQuiet = 4.5
    static let maxUpcoming = 25

    private var party: ListenTogether { .shared }
    private var player: PlayerModel { .shared }
    private var quietUntil = Date.distantPast
    private var publishTask: Task<Void, Never>?
    private var timer: Timer?
    private var loadingVideoId: String?
    private var alignedSeq: Int64 = -1
    private var lastAnchor: (Int64, Int64, String?, Bool) = (0, 0, nil, false)
    private var strikes = 0
    private var cooldownUntil = Date.distantPast
    private var stash: (songs: [Song], index: Int, position: Double, playing: Bool)?
    /// A listener in a locked party paused this phone: the party leaves it be.
    var locallyPaused = false

    private init() {}

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: Self.tick, repeats: true) { _ in
            MainActor.assumeIsolated { PartySync.shared.reconcile() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Something the listener did: hold the corrections off, then publish.
    func onLocalIntent() {
        guard party.inParty, !party.controlsLocked else { return }
        quietUntil = Date().addingTimeInterval(Self.intentQuiet)
        publishTask?.cancel()
        publishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.publishDebounce))
            guard !Task.isCancelled else { return }
            self?.publish()
        }
    }

    /// AutoPlay grew the host's queue: the party hears of it, without the
    /// quiet a tap buys.
    func onQueueGrew() {
        guard party.inParty, party.isHost else { return }
        publishTask?.cancel()
        publishTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.publishDebounce))
            guard !Task.isCancelled else { return }
            self?.publish()
        }
    }

    /// Play pressed while the host holds control: this phone rejoins wherever
    /// the party has got to, and nothing goes on the wire.
    func lockedResume() {
        locallyPaused = false
        guard party.playback.isPlaying else {
            Navigator.shared.show("Seul l'hôte peut contrôler la musique")
            return
        }
        apply {
            if let want = party.partyPositionMs() { player.seek(to: Double(want) / 1000) }
            player.resume()
        }
    }

    func reportedPosition() -> (ms: Int64, playing: Bool)? {
        guard player.current != nil else { return nil }
        return (Int64(player.position * 1000), player.isPlaying)
    }

    // MARK: Personal queue

    func stashPersonalQueue() {
        guard !player.queue.isEmpty else { return }
        stash = (player.queue, player.index, player.position, player.isPlaying)
        start()
    }

    func restorePersonalQueue() {
        loadingVideoId = nil
        locallyPaused = false
        guard let stash else { return }
        self.stash = nil
        player.applyingParty = true
        player.partyLoad(stash.songs, index: stash.index, at: stash.position, playing: stash.playing)
        player.applyingParty = false
    }

    // MARK: Publish

    private func publish() {
        guard party.inParty, let song = player.current else { return }
        let duration = player.duration > 0 ? Int64(player.duration * 1000) : nil
        let track = PartyTrack(song: song, durationMs: duration, fromAutoplay: player.tier(of: song) == .autoplay)
        let positionMs = Int64(max(player.position, 0) * 1000)
        let wantsPlaying = player.isPlaying || player.isLoading
        let upcomingEnd = min(player.index + 1 + Self.maxUpcoming, player.queue.count)
        let local = Array(player.queue[player.index..<upcomingEnd])
        let localTracks = local.map { PartyTrack(song: $0, durationMs: nil, fromAutoplay: player.tier(of: $0) == .autoplay) }
        let partyIndex = party.queue.indexOf(party.playback.track?.videoId, playback: party.playback)
        let partyUpcoming = partyIndex >= 0 ? Array(party.queue.items.dropFirst(partyIndex)) : []
        if localTracks.map(\.videoId) != partyUpcoming.map(\.videoId) {
            party.control("setQueue", ["queue": localTracks.map(\.json), "queueIndex": 0])
        }
        if party.playback.track?.videoId != track.videoId {
            party.control("setTrack", ["track": track.json, "positionMs": positionMs, "isPlaying": wantsPlaying])
        } else if party.playback.isPlaying != wantsPlaying {
            party.control(wantsPlaying ? "play" : "pause", ["positionMs": positionMs])
        } else if let partyPosition = party.partyPositionMs(), abs(positionMs - partyPosition) > Self.seekReportFloorMs {
            party.control("seek", ["positionMs": positionMs])
        }
    }

    // MARK: Reconcile

    func reconcile() {
        guard party.inParty else {
            loadingVideoId = nil
            return
        }
        guard Date() >= quietUntil else { return }
        if !party.controlsLocked { locallyPaused = false }
        let target = party.playback
        guard let track = target.track else {
            // A new party takes what its host is already playing.
            if party.connection == .live, party.isHost, player.current != nil { publish() }
            return
        }
        if player.current?.videoId != track.videoId {
            load(track)
            return
        }
        loadingVideoId = nil
        reconcileQueue()
        if locallyPaused { return }
        let localMs = Int64(player.position * 1000)
        if !target.isPlaying {
            apply {
                if player.isPlaying { player.pause() }
                if abs(localMs - target.positionMs) > Self.pausedToleranceMs { player.seek(to: Double(target.positionMs) / 1000) }
            }
            return
        }
        guard party.clock.synced, let want = party.partyPositionMs() else { return }
        if !player.isPlaying && !player.isLoading {
            guard party.msUntilStart() <= 0 else { return }
            apply {
                player.seek(to: Double(want) / 1000)
                player.resume()
            }
            alignedSeq = target.seq
            return
        }
        guard !player.isLoading else { strikes = 0; return }
        let drift = localMs - want
        if target.seq != alignedSeq {
            let anchor = (target.anchorMs, target.positionMs, track.videoId, target.isPlaying)
            let changed = anchor != lastAnchor
            alignedSeq = target.seq
            lastAnchor = anchor
            if changed && abs(drift) > Self.alignToleranceMs {
                apply { player.seek(to: Double(want) / 1000) }
                return
            }
        }
        guard abs(drift) > Self.driftLimitMs else { strikes = 0; return }
        guard Date() >= cooldownUntil else { return }
        strikes += 1
        guard strikes >= Self.driftStrikes else { return }
        strikes = 0
        cooldownUntil = Date().addingTimeInterval(Self.driftCooldown)
        apply { player.seek(to: Double(want) / 1000) }
    }

    private func load(_ track: PartyTrack) {
        guard loadingVideoId != track.videoId else { return }
        loadingVideoId = track.videoId
        let index = party.queue.indexOf(track.videoId, playback: party.playback)
        let songs = index >= 0 ? party.queue.items.map(\.song) : [track.song]
        let at = Double(party.partyPositionMs() ?? party.playback.positionMs) / 1000
        let playing = party.playback.isPlaying && party.clock.synced && party.msUntilStart() <= 0
        apply {
            player.partyLoad(songs, index: max(index, 0), at: at, playing: playing)
            player.playingFrom = party.playback.startedByName.map { "Session · \($0)" } ?? "Session"
        }
    }

    /// What follows the current track, as the party has it.
    private func reconcileQueue() {
        let items = party.queue.items
        guard !items.isEmpty, let current = player.current else { return }
        let partyIndex = party.queue.indexOf(current.videoId, playback: party.playback)
        guard partyIndex >= 0 else { return }
        let desired = Array(items.dropFirst(partyIndex + 1).prefix(Self.maxUpcoming))
        let local = player.queue.dropFirst(player.index + 1).map(\.videoId)
        guard local != desired.map(\.videoId) else { return }
        apply { player.partyReplaceUpcoming(desired.map(\.song), autoplay: Set(desired.filter(\.fromAutoplay).map(\.videoId))) }
    }

    private func apply(_ body: () -> Void) {
        player.applyingParty = true
        body()
        player.applyingParty = false
    }
}

/// The few secrets Listen Together keeps, in the keychain.
enum Keychain {
    private static func query(_ key: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "bitchord.party",
         kSecAttrAccount as String: key]
    }

    static func read(_ key: String) -> String? {
        var q = query(key)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    @discardableResult
    static func write(_ key: String, _ value: String) -> Bool {
        delete(key)
        var q = query(key)
        q[kSecValueData as String] = Data(value.utf8)
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(q as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ key: String) {
        SecItemDelete(query(key) as CFDictionary)
    }
}
