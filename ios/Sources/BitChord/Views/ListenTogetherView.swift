import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// A party invite opened from a link (bitchord://party/CODE or /invite/CODE).
struct PartyInvite: Identifiable, Equatable {
    let code: String
    let server: String?
    var id: String { code + (server ?? "") }
}

/// Which of the party sheets is up (PartySheet).
private enum PartySheet: Identifiable {
    case create, joinCode, confirm(PartyPreview, server: String?), invite

    var id: String {
        switch self {
        case .create: return "create"
        case .joinCode: return "join"
        case .confirm(let preview, let server): return "confirm-\(preview.code)-\(server ?? "")"
        case .invite: return "invite"
        }
    }
}

/// "Écouter ensemble" (ListenTogetherScreen): one party, one code, a few
/// signed-in devices playing the same thing at the same instant.
struct ListenTogetherView: View {
    var invite: PartyInvite?

    @EnvironmentObject private var account: AccountStore
    @ObservedObject private var party = ListenTogether.shared
    @State private var sheet: PartySheet?
    @State private var codeInput = ""
    @State private var nickname = ListenTogether.shared.nickname
    @State private var maxMembers = 5
    @State private var failure: String?
    @State private var showLogin = false
    @State private var editingServer = false
    @State private var serverInput = ""
    @State private var pendingSwitch: PartyInvite?
    @State private var inviteHandled = false

    private var signedIn: Bool { account.session != nil }
    private var myAvatar: URL? { account.session?.photoURL }

    var body: some View {
        List {
            if !signedIn {
                Section {
                    Button { showLogin = true } label: {
                        SettingsLabel(icon: "person.crop.circle.badge.plus", title: "Se connecter", subtitle: "Non connecté")
                    }
                    .buttonStyle(.plain)
                } footer: {
                    Text("L'écoute commune nécessite un compte, pour que chacun puisse voir qui d'autre participe.")
                }
            }
            if !party.inParty {
                PartyLanding(avatar: myAvatar, enabled: signedIn && !party.busy) {
                    failure = nil
                    sheet = .create
                } onJoin: {
                    failure = nil
                    sheet = .joinCode
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
            } else {
                inAParty
            }
            if sheet == nil, let message = failure ?? party.error {
                Text(message)
                    .font(Theme.bodyMedium)
                    .foregroundStyle(Theme.accentRed)
                    .listRowBackground(Color.clear)
            }
            Section {
                Button {
                    serverInput = party.customServer
                    editingServer = true
                } label: {
                    SettingsLabel(icon: "server.rack", title: "Utiliser votre propre serveur",
                                  subtitle: party.customServer.isEmpty ? "Serveur intégré utilisé" : party.customServer)
                }
                .buttonStyle(.plain)
                .disabled(party.inParty || party.busy)
            } header: {
                Text("Utiliser votre propre serveur")
            } footer: {
                Text("Laissez ce champ vide pour utiliser le serveur intégré. Si vous hébergez votre propre copie, tout le monde dans la session doit pointer vers le même.")
            }
        }
        .navigationTitle("Écouter ensemble")
        .navigationBarTitleDisplayMode(.large)
        .sheet(isPresented: $showLogin) { LoginView().environmentObject(account) }
        .sheet(item: $sheet) { open in
            sheetContent(open)
                .presentationDetents([.medium, .large])
                .presentationBackground(Theme.background)
        }
        .alert("Utiliser votre propre serveur", isPresented: $editingServer) {
            TextField("https://your-server.com", text: $serverInput)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button("Enregistrer") { saveServer(serverInput) }
            if !party.customServer.isEmpty {
                Button("Supprimer le serveur", role: .destructive) {
                    party.customServer = ""
                    Navigator.shared.show("Passé au serveur par défaut")
                }
            }
            Button("Annuler", role: .cancel) {}
        } message: {
            Text("Laissez ce champ vide pour utiliser le serveur intégré.")
        }
        .alert(switchTitle, isPresented: Binding(get: { pendingSwitch != nil }, set: { if !$0 { pendingSwitch = nil } })) {
            Button("Changer et rejoindre") {
                if let target = pendingSwitch { openPreview(target.code, server: target.server ?? ListenTogether.defaultServer) }
                pendingSwitch = nil
            }
            Button("Annuler", role: .cancel) { pendingSwitch = nil }
        } message: {
            Text(switchMessage)
        }
        .task(id: invite) { handleInvite() }
    }

    // MARK: Invites

    private var switchTitle: String {
        pendingSwitch?.server == nil ? "Passer au serveur officiel ?" : "Rejoindre une session sur un serveur personnalisé ?"
    }

    private var switchMessage: String {
        guard let pendingSwitch else { return "" }
        if let server = pendingSwitch.server {
            return "Cette session est hébergée sur un serveur externe :\n\n\(server)\n\nVoulez-vous changer de serveur de session et rejoindre la session \(pendingSwitch.code) ?"
        }
        return "Cette session est hébergée sur le serveur officiel de BitChord.\n\nVoulez-vous revenir au serveur officiel et rejoindre la session \(pendingSwitch.code) ?"
    }

    private func handleInvite() {
        guard let invite, !inviteHandled, signedIn else { return }
        inviteHandled = true
        let active = party.serverBase.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if let target = invite.server?.trimmingCharacters(in: CharacterSet(charactersIn: " /")), !target.isEmpty {
            if target.caseInsensitiveCompare(active) != .orderedSame {
                pendingSwitch = PartyInvite(code: invite.code, server: target)
                return
            }
        } else if !party.customServer.isEmpty {
            pendingSwitch = PartyInvite(code: invite.code, server: nil)
            return
        }
        if party.code?.caseInsensitiveCompare(invite.code) == .orderedSame { return }
        openPreview(invite.code, server: invite.server)
    }

    private func openPreview(_ code: String, server: String?) {
        failure = nil
        Task {
            if let preview = await party.preview(code, server: server) {
                sheet = .confirm(preview, server: server)
            } else {
                failure = party.error
            }
        }
    }

    private func saveServer(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.contains(" ") {
            failure = "L'URL du serveur ne peut pas contenir d'espaces"
            return
        }
        if !value.isEmpty {
            let full = value.hasPrefix("http://") || value.hasPrefix("https://") ? value : "https://" + value
            guard let components = URLComponents(string: full), components.host?.isEmpty == false else {
                failure = "URL de serveur invalide. Saisissez une adresse valide (ex. https://your-server.com)"
                return
            }
            if components.query != nil {
                failure = "L'URL du serveur ne doit pas contenir de paramètres de requête"
                return
            }
            if components.fragment != nil {
                failure = "L'URL du serveur ne doit pas contenir de fragment"
                return
            }
        }
        failure = nil
        party.customServer = value
        Navigator.shared.show(value.isEmpty ? "Passé au serveur par défaut" : "Serveur personnalisé enregistré")
    }

    // MARK: In a party

    @ViewBuilder private var inAParty: some View {
        let code = party.code ?? ""
        Section {
            Text(code)
                .font(.system(size: 36, weight: .regular))
                .kerning(8)
                .foregroundStyle(Theme.onBackground)
                .frame(maxWidth: .infinity)
                .padding(.top, 18)
                .padding(.bottom, 14)
            Button {
                UIPasteboard.general.string = code
                Navigator.shared.show("Copier le code")
            } label: {
                SettingsLabel(icon: "doc.on.doc", title: "Copier le code")
            }
            .buttonStyle(.plain)
            Button { sheet = .invite } label: {
                SettingsLabel(icon: "square.and.arrow.up", title: "Partager")
            }
            .buttonStyle(.plain)
        } header: {
            Text("Code de session")
        } footer: {
            Text("Lisez-le à voix haute ou envoyez-le. Les lettres O et I ne sont pas utilisées, un « o » est donc toujours un zéro.")
        }

        PartyNowPlaying()

        Section {
            if party.isHost {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Taille de la session").font(Theme.bodyLarge)
                        Text("Vous seul pouvez modifier la capacité ou retirer des auditeurs")
                            .font(Theme.bodyMedium)
                            .foregroundStyle(Theme.onSurfaceVariant)
                    }
                    Spacer()
                    PartyStepper(value: party.maxMembers, lower: max(2, party.members.count), upper: 10) {
                        party.setMaxMembers($0)
                    }
                }
                HStack {
                    SettingsLabel(icon: "lock", title: "Vous seul contrôlez la musique",
                                  subtitle: "Les autres écoutent avec vous et peuvent mettre en pause sur leur propre appareil")
                    Toggle("", isOn: Binding(get: { party.hostOnlyControl }, set: { party.setHostOnlyControl($0) }))
                        .labelsHidden()
                }
            }
            ForEach(party.members) { member in
                PartyMemberRow(member: member, isYou: member.memberId == party.you?.memberId,
                               canKick: party.isHost && !member.isHost) {
                    party.kick(member.memberId)
                }
            }
        } header: {
            Text("À l'écoute · \(party.members.count) sur \(party.maxMembers)")
        } footer: {
            Text("Une session accueille \(party.maxMembers) appareils. Tous ceux qui y sont peuvent contrôler la musique.")
        }

        Section {
            Button {
                Task { await party.leave() }
            } label: {
                SettingsLabel(icon: "rectangle.portrait.and.arrow.right", title: "Quitter la session",
                              subtitle: "Les autres continuent d'écouter")
            }
            .buttonStyle(.plain)
        }

        if !party.activity.isEmpty {
            Section {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(party.activity) { entry in
                            Text("[\(Self.clock(entry.atMs))] \(entry.by): \(entry.detail.isEmpty ? Self.describe(entry.action) : entry.detail)")
                                .font(.system(size: 12))
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .padding(.vertical, 8)
                }
                .frame(height: 156)
            } header: {
                Text("Activité récente")
            } footer: {
                Text("Cette session uniquement · plus récentes d'abord · jusqu'à 100 actions")
            }
        }
    }

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    private static func clock(_ ms: Int64) -> String {
        timeFormatter.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
    }

    /// The server's action names, as the activity strings read them.
    private static func describe(_ action: String) -> String {
        switch action {
        case "play": return "A lancé la lecture"
        case "pause": return "A mis en pause"
        case "seek": return "S'est déplacé dans le titre"
        case "next", "skip": return "A passé au suivant"
        case "previous": return "Est revenu en arrière"
        case "queueAdd", "add": return "A ajouté à la file"
        case "queueRemove": return "A retiré un titre de la file"
        case "queueClear", "clear": return "A vidé les titres à venir"
        case "queueMove", "setQueue": return "A réorganisé la file"
        case "kick": return "A retiré un auditeur"
        case "setMaxMembers": return "A modifié la taille de la session"
        default: return "A mis à jour la session"
        }
    }

    // MARK: Sheets

    @ViewBuilder private func sheetContent(_ open: PartySheet) -> some View {
        switch open {
        case .create:
            CreatePartySheet(avatar: myAvatar, nickname: nicknameBinding, maxMembers: $maxMembers,
                             busy: party.busy, enabled: signedIn, error: failure) {
                failure = nil
                Task {
                    party.nickname = nickname
                    await party.create(maxMembers: maxMembers)
                    failure = party.inParty ? nil : party.error
                    guard party.inParty else { return }
                    // The create sheet goes down, the page shows the party, then the invite rises.
                    sheet = nil
                    try? await Task.sleep(for: .seconds(1))
                    if sheet == nil { sheet = .invite }
                }
            }
        case .joinCode:
            JoinPartySheet(code: $codeInput, busy: party.busy, enabled: signedIn, error: failure) {
                openPreview(codeInput, server: nil)
            }
        case .confirm(let preview, let server):
            JoinConfirmSheet(preview: preview, avatar: myAvatar, nickname: nicknameBinding,
                             busy: party.busy, error: failure) {
                failure = nil
                Task {
                    party.nickname = nickname
                    await party.join(code: preview.code, server: server)
                    if party.inParty && party.code == preview.code {
                        codeInput = ""
                        sheet = nil
                    } else {
                        failure = party.error
                    }
                }
            } onDismiss: {
                sheet = nil
                failure = nil
            }
        case .invite:
            InviteSheet(code: party.code ?? "", link: party.inviteLink(party.code ?? ""))
        }
    }

    private var nicknameBinding: Binding<String> {
        Binding(get: { nickname }, set: {
            nickname = String($0.prefix(80))
            party.nickname = nickname
        })
    }
}

// MARK: - Pieces

/// "Lecture en cours" of the party: what it plays and where, ticking, so two
/// phones side by side show the same number.
private struct PartyNowPlaying: View {
    @ObservedObject private var party = ListenTogether.shared

    var body: some View {
        Section("Lecture en cours") {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let track = party.playback.track
                SettingsLabel(icon: "music.note",
                              title: track.flatMap { $0.title.isEmpty ? nil : $0.title } ?? "Rien en lecture pour l'instant",
                              subtitle: subtitle(track))
            }
        }
    }

    private func subtitle(_ track: PartyTrack?) -> String {
        guard let track else { return connectionLine }
        var line = track.artist.isEmpty ? "" : track.artist + " · "
        line += Self.elapsed(party.partyPositionMs() ?? 0)
        if let duration = track.durationMs { line += " / " + Self.elapsed(duration) }
        return line + "\n" + connectionLine
    }

    private var connectionLine: String {
        if party.connection != .live { return "Reconnexion…" }
        if !party.clock.synced { return "Mesure de l'horloge…" }
        return "Synchronisé · \(party.roundTripMs) ms aller-retour"
    }

    static func elapsed(_ ms: Int64) -> String {
        let total = max(ms / 1000, 0)
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// "−  5  +", for a party's size.
private struct PartyStepper: View {
    let value: Int
    let lower: Int
    let upper: Int
    let set: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            Button("−") { set(value - 1) }
                .disabled(value <= lower)
                .frame(width: 36)
            Text("\(value)")
                .font(Theme.titleMedium)
                .monospacedDigit()
                .frame(width: 28)
            Button("+") { set(value + 1) }
                .disabled(value >= upper)
                .frame(width: 36)
        }
        .font(.system(size: 20))
        .buttonStyle(.borderless)
        .foregroundStyle(Theme.onBackground)
    }
}

/// A round face, or the name's first letter when there is no photo.
private struct PartyFace: View {
    let name: String
    let url: String?
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            Circle().fill(Theme.surface)
            if let url, let parsed = URL(string: url) {
                AsyncImage(url: parsed) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    initial
                }
            } else {
                initial
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }

    private var initial: some View {
        Text(name.prefix(1).uppercased())
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(Theme.onSurfaceVariant)
    }
}

private struct PartyBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.labelMedium)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Theme.surfaceVariant, in: Capsule())
            .foregroundStyle(Theme.onSurfaceVariant)
    }
}

struct PartyMemberRow: View {
    let member: PartyMember
    let isYou: Bool
    var canKick = false
    var onKick: () -> Void = {}

    var body: some View {
        HStack(spacing: 14) {
            PartyFace(name: member.displayName, url: member.avatarUrl)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 8) {
                    Text(member.displayName)
                        .font(Theme.bodyLarge)
                        .foregroundStyle(Theme.onBackground)
                        .lineLimit(1)
                    if isYou { PartyBadge(text: "Vous") }
                }
                if !member.connected {
                    Text("Absent — sa place est gardée")
                        .font(Theme.bodyMedium)
                        .foregroundStyle(Theme.onSurfaceVariant)
                }
            }
            Spacer(minLength: 8)
            if member.isHost {
                PartyBadge(text: "Hôte")
            } else if canKick {
                Button("Retirer", action: onKick).buttonStyle(.borderless)
            }
        }
        .frame(minHeight: 52)
    }
}

/// The face, breathing a soft glow behind it (GlowingAvatar).
private struct GlowingAvatar: View {
    let url: URL?
    var size: CGFloat = 104
    @State private var breathing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Theme.primary.opacity(breathing ? 0.6 : 0.35),
                                              Theme.primary.opacity((breathing ? 0.6 : 0.35) * 0.35), .clear],
                                     center: .center, startRadius: 0, endRadius: size))
                .frame(width: size * 2, height: size * 2)
                .scaleEffect(breathing ? 1.14 : 0.92)
            ZStack {
                Circle().fill(Theme.surfaceVariant)
                if let url {
                    AsyncImage(url: url) { $0.resizable().scaledToFill() } placeholder: { Color.clear }
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: size * 0.42))
                        .foregroundStyle(Theme.onSurfaceVariant)
                }
            }
            .frame(width: size, height: size)
            .clipShape(Circle())
        }
        .frame(height: size * 1.7)
        .onAppear {
            withAnimation(.easeInOut(duration: 3).repeatForever(autoreverses: true)) { breathing = true }
        }
    }
}

/// The page before a party: a face, why, and the two ways in (PartyLanding).
private struct PartyLanding: View {
    let avatar: URL?
    let enabled: Bool
    let onCreate: () -> Void
    let onJoin: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            GlowingAvatar(url: avatar)
                .padding(.top, 8)
            Text("Lancer une session")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Theme.onBackground)
                .multilineTextAlignment(.center)
                .padding(.top, 12)
            Text("Parce que la musique sonne mieux à plusieurs. Invitez vos amis à écouter et à ajouter des titres en temps réel, où qu'ils soient.")
                .font(Theme.bodyLarge)
                .foregroundStyle(Theme.onSurfaceVariant)
                .multilineTextAlignment(.center)
                .padding(.top, 10)
                .padding(.horizontal, 24)
            PartyPrimaryButton(title: "Créer une session", enabled: enabled, action: onCreate)
                .padding(.top, 28)
                .padding(.horizontal, 24)
            Button(action: onJoin) {
                Text("Rejoindre une session existante")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(Theme.onBackground)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderless)
            .disabled(!enabled)
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 12)
    }
}

/// A white (or black) capsule, the sheets' one action.
private struct PartyPrimaryButton: View {
    let title: String
    var enabled = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.onPrimary)
                .frame(maxWidth: .infinity)
                .frame(height: 52)
                .background(Theme.primary.opacity(enabled ? 1 : 0.35), in: Capsule())
        }
        .buttonStyle(.borderless)
        .disabled(!enabled)
    }
}

private struct SheetHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.onBackground)
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(Theme.bodyMedium)
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
            }
        }
    }
}

private struct SheetError: View {
    let message: String?

    var body: some View {
        if let message, !message.isEmpty {
            Text(message)
                .font(Theme.bodyMedium)
                .foregroundStyle(Theme.accentRed)
                .multilineTextAlignment(.center)
        }
    }
}

/// The face and the party nickname, side by side.
private struct NicknameRow: View {
    let avatar: URL?
    @Binding var nickname: String
    var enabled = true

    var body: some View {
        HStack(spacing: 12) {
            PartyFace(name: nickname, url: avatar?.absoluteString, size: 40)
            TextField("Pseudo pour cette session", text: $nickname)
                .font(Theme.bodyLarge)
                .padding(.horizontal, 18)
                .frame(height: 48)
                .background(Theme.surfaceVariant, in: Capsule())
                .disabled(!enabled)
                .submitLabel(.done)
        }
    }
}

private struct CreatePartySheet: View {
    let avatar: URL?
    @Binding var nickname: String
    @Binding var maxMembers: Int
    let busy: Bool
    let enabled: Bool
    let error: String?
    let onCreate: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                SheetHeader(title: "Créer une session",
                            subtitle: "Choisissez comment vous apparaissez et combien de personnes peuvent rejoindre.")
                NicknameRow(avatar: avatar, nickname: $nickname, enabled: enabled)
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Taille de la session").font(Theme.bodyLarge)
                        Text("Choisissez de 2 à 10 auditeurs")
                            .font(Theme.bodyMedium)
                            .foregroundStyle(Theme.onSurfaceVariant)
                    }
                    Spacer()
                    PartyStepper(value: maxMembers, lower: 2, upper: 10) { maxMembers = min(max($0, 2), 10) }
                        .disabled(!enabled)
                }
                PartyPrimaryButton(title: busy ? "Création…" : "Créer une session", enabled: enabled && !busy, action: onCreate)
                SheetError(message: error)
            }
            .padding(24)
        }
    }
}

/// Six cells over a hidden field (PartyCodeField).
private struct PartyCodeField: View {
    @Binding var code: String
    let enabled: Bool
    let onSubmit: () -> Void
    @FocusState private var focused: Bool
    @State private var caret = false

    var body: some View {
        ZStack {
            HStack(spacing: 8) {
                ForEach(0..<PartyCode.length, id: \.self) { index in
                    cell(index)
                }
            }
            TextField("", text: Binding(get: { code }, set: { typed in
                code = String(typed.uppercased().filter { $0.isLetter || $0.isNumber }.prefix(PartyCode.length))
            }))
            .focused($focused)
            .textInputAutocapitalization(.characters)
            .autocorrectionDisabled()
            .foregroundStyle(.clear)
            .tint(.clear)
            .submitLabel(.done)
            .onSubmit { if code.count == PartyCode.length { onSubmit() } }
            .disabled(!enabled)
        }
        .onAppear {
            focused = true
            withAnimation(.linear(duration: 0.6).repeatForever(autoreverses: true)) { caret = true }
        }
    }

    private func cell(_ index: Int) -> some View {
        let characters = Array(code)
        let active = focused && index == min(code.count, PartyCode.length - 1)
        return ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surfaceVariant)
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(active && enabled ? Theme.primary : Theme.outline, lineWidth: 1.5)
            if index < characters.count {
                Text(String(characters[index]))
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(enabled ? Theme.onBackground : Theme.onSurfaceVariant)
            } else if active {
                RoundedRectangle(cornerRadius: 1)
                    .fill(Theme.primary.opacity(caret ? 0 : 1))
                    .frame(width: 2, height: 22)
            }
        }
        .frame(height: 52)
        .animation(.easeOut(duration: 0.15), value: active)
    }
}

private struct JoinPartySheet: View {
    @Binding var code: String
    let busy: Bool
    let enabled: Bool
    let error: String?
    let onSubmit: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                SheetHeader(title: "Rejoindre une session", subtitle: "Six lettres ou chiffres")
                PartyCodeField(code: $code, enabled: enabled && !busy, onSubmit: onSubmit)
                PartyPrimaryButton(title: busy ? "Connexion…" : "Rejoindre",
                                   enabled: enabled && !busy && code.count == PartyCode.length, action: onSubmit)
                SheetError(message: error)
            }
            .padding(24)
        }
    }
}

/// Overlapping faces, then "+n" (MemberAvatarStack).
private struct MemberAvatarStack: View {
    let members: [PartyPreview.Member]
    let total: Int
    var faceSize: CGFloat = 52
    var shown = 3

    var body: some View {
        let faces = Array(members.prefix(shown))
        let extra = max(total - faces.count, 0)
        HStack(spacing: -12) {
            ForEach(Array(faces.enumerated()), id: \.offset) { _, member in
                PartyFace(name: member.displayName, url: member.avatarUrl, size: faceSize)
                    .overlay(Circle().stroke(Theme.background, lineWidth: 3))
            }
            if extra > 0 {
                Text("+\(extra)")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.onBackground)
                    .frame(width: faceSize, height: faceSize)
                    .background(Theme.surfaceVariant, in: Circle())
                    .overlay(Circle().stroke(Theme.background, lineWidth: 3))
            }
        }
    }
}

private struct JoinConfirmSheet: View {
    let preview: PartyPreview
    let avatar: URL?
    @Binding var nickname: String
    let busy: Bool
    let error: String?
    let onJoin: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 18) {
                MemberAvatarStack(members: preview.members, total: preview.memberCount)
                Text(preview.hostName.isEmpty ? "Rejoindre cette session ?" : "Rejoindre la session de \(preview.hostName) ?")
                    .font(.system(size: 22, weight: .bold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                if preview.memberCount > 0 {
                    HStack(spacing: 6) {
                        Image(systemName: "person.fill").foregroundStyle(Theme.primary)
                        Text("À l'écoute · \(preview.memberCount) sur \(preview.maxMembers)")
                            .font(Theme.bodyMedium)
                            .foregroundStyle(Theme.onSurfaceVariant)
                    }
                }
                NicknameRow(avatar: avatar, nickname: $nickname, enabled: !busy)
                PartyPrimaryButton(title: joinTitle, enabled: !busy && !preview.isFull, action: onJoin)
                SheetError(message: error)
                Button("Pas maintenant", action: onDismiss)
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.onBackground)
                Text("Les membres de la session verront votre nom et votre photo de profil.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.onSurfaceVariant)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
        }
    }

    private var joinTitle: String {
        if preview.isFull { return "Cette session est complète" }
        return busy ? "Connexion…" : "Rejoindre"
    }
}

/// "Invitez des amis à votre session": the link to share, or a QR code to scan.
private struct InviteSheet: View {
    let code: String
    let link: String

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                SheetHeader(title: "Invitez des amis à votre session")
                ShareLink(item: link, message: Text("Écoutez avec moi sur BitChord — code de session \(code)")) {
                    Text("Partager le lien")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(Theme.onPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(Theme.primary, in: Capsule())
                }
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Scanner le code QR")
                            .font(.system(size: 17, weight: .semibold))
                        Text("Vos amis peuvent le scanner pour rejoindre.")
                            .font(Theme.bodyMedium)
                            .foregroundStyle(Theme.onSurfaceVariant)
                        Button {
                            UIPasteboard.general.string = code
                            Navigator.shared.show("Copier le code")
                        } label: {
                            Label {
                                Text(code).font(.system(size: 17, weight: .bold)).kerning(3)
                            } icon: {
                                Image(systemName: "doc.on.doc")
                            }
                        }
                        .buttonStyle(.borderless)
                        .foregroundStyle(Theme.onBackground)
                    }
                    Spacer(minLength: 0)
                    QRCodeImage(content: link)
                        .frame(width: 132, height: 132)
                }
                .padding(16)
                .background(Theme.surfaceVariant, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .padding(24)
        }
    }
}

/// The invite link as a QR code, black on white.
private struct QRCodeImage: View {
    let content: String

    var body: some View {
        if let image = Self.render(content) {
            Image(uiImage: image)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .padding(8)
                .background(.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        } else {
            RoundedRectangle(cornerRadius: 12).fill(.white)
        }
    }

    static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}

/// From the player: who's in the party, then "Gérer" (ListenTogetherMembersSheet).
struct ListenTogetherMembersSheet: View {
    @ObservedObject private var party = ListenTogether.shared
    @State private var manage = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(party.members) { member in
                        PartyMemberRow(member: member, isYou: member.memberId == party.you?.memberId)
                    }
                }
                Section {
                    Button { manage = true } label: {
                        SettingsLabel(icon: "person.3", title: "Gérer",
                                      subtitle: party.code.map { "Dans une session · \($0)" })
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Écouter ensemble")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(isPresented: $manage) { ListenTogetherView() }
        }
    }
}
