"""Build the iPhone app with local profiles while keeping existing profile folders intact."""
from pathlib import Path


def apply(root: Path) -> None:
    pending = {}
    marker = "// Luma: local iPhone profiles\n"

    def patch(name, *edits, mac_file=False):
        path = root / name
        text = path.read_text()
        if text.startswith(marker):
            return
        for edit in edits:
            if callable(edit):
                old, new = edit(text)
                count = 1
            else:
                old, new, *counts = edit
                count = counts[0] if counts else 1
            if text.count(old) != count:
                raise ValueError(f"{name}: expected {count} occurrences of {old[:90]!r}")
            text = text.replace(old, new)
        if mac_file:
            text = "#if os(macOS)\n" + text.rstrip() + "\n#endif\n"
        pending[path] = marker + text

    def mac(start, end=None, other=None):
        def region(text):
            begin = text.index(start)
            stop = text.index(end, begin + len(start)) if end else text.index("\n", begin)
            old = text[begin:stop].rstrip("\n")
            indent = start[:len(start) - len(start.lstrip())]
            new = f"{indent}#if os(macOS)\n{old}\n"
            if other is not None:
                new += f"{indent}#else\n{other}\n"
            return old, new + indent + "#endif"
        return region

    # Preserve the decoded kind, UUID, credentials, active selection and library on upgrades.
    patch("KodaCore/Sources/KodaCore/Profiles/ProfileRoster.swift",
          ("    public var isSignedIn: Bool { kind == .youtube }",
           """    public var isSignedIn: Bool {
        #if os(iOS)
        return false
        #else
        return kind == .youtube
        #endif
    }"""))
    patch("KodaCore/Sources/KodaCore/LastFM/LastFM.swift",
          ('keychainService: String = "ivors.Koda.lastfm") {',
           'keychainService: String = "ivors.Koda.lastfm", restoreSession: Bool = true) {'),
          ("        load()\n", "        if restoreSession { load() }\n"))
    patch("Koda/App/AppModel.swift",
          mac("        music = YouTubeMusic(accounts: AccountSessions(store: keychain))",
              other="        music = YouTubeMusic()"),
          ("        let lastFM = LastFM(directory: directory)",
           "        let lastFM = LastFM(directory: directory, restoreSession: Platform.isMac)"),
          mac("        player.onItemStarted = { [lastFM, player] item in",
              "        // Paused listening history keeps the song off Discord"),
          mac("        connectAccounts()"),
          mac("        // Someone upgrading already has a library", "\n    }\n\n    /// Make another profile"))
    patch("Koda/Onboarding/OnboardingView.swift",
          ("        case account, artists, genres, deck, done",
           "        #if os(macOS)\n        case account\n        #endif\n        case artists, genres, deck, done"),
          mac("                case .welcome: WelcomePage { path.append(.account) }",
              other="                case .welcome: WelcomePage { path.append(.artists) }"),
          mac("                case .account:", "                case .artists:"),
          mac('                    WelcomeFeature(systemImage: "person.crop.circle.badge.checkmark"',
              '                    WelcomeFeature(systemImage: "person.2"'),
          mac("// MARK: - Account", "// MARK: - Done"))

    # A previously linked profile can still be renamed, edited or switched offline.
    patch("Koda/Screens/Profile.swift",
          ("extension KodaProfile {\n", """extension KodaProfile {
    var visiblePicture: Picture { !isSignedIn && picture == .account ? .drawn : picture }

"""),
          ("$0.picture = profile.accountPhoto != nil ?", "$0.picture = profile.isSignedIn && profile.accountPhoto != nil ?"),
          ("if showsAlert, profile.isExpired {", "if showsAlert, profile.isSignedIn, profile.isExpired {"),
          ("switch profile.picture {", "switch profile.visiblePicture {"),
          mac('        if isExpired { return "Sign in again" }', "\n    }\n\n    var symbol:",
              other='        return "On this iPhone"'),
          ("var symbol: String { kind == .youtube ?", "var symbol: String { isSignedIn ?"))
    expired = ("foregroundStyle(profile.isExpired ?", "foregroundStyle(profile.isSignedIn && profile.isExpired ?")
    patch("Koda/Screens/ProfileView.swift", expired)
    patch("Koda/Screens/ProfileEditor.swift",
          (*expired, 2),
          ("Binding(get: { profile.picture }", "Binding(get: { profile.visiblePicture }"),
          ("switch profile.picture {", "switch profile.visiblePicture {"),
          ("if profile.accountPhoto != nil {", "if profile.isSignedIn, profile.accountPhoto != nil {"),
          mac("    @State private var confirmSignOut = false"),
          mac("            AccountSection(profile: profile, confirmSignOut: $confirmSignOut)"),
          mac("/// The profile's YouTube Music account:", "// MARK: - Adding a profile"),
          mac("    @State private var makesLocal = false", other="    private let makesLocal = true"),
          mac("                if makesLocal { local } else { choices }", other="                local"),
          mac("    private var choices: some View {", "    private var local: some View {"))
    patch("Koda/Screens/SettingsView.swift",
          mac("                Section {\n                    if Platform.isMac {\n                        Button {\n                            app.isProfilePresented = false",
              "                Section {\n                    Button {\n                        tuningTaste = true"))
    patch("Koda/Mac/MacSettingsView.swift",
          mac("            .sheet(item: Binding(get: { signingIn.map(SignInTarget.init)",
              "            .onChange(of: photo)"),
          mac('        MacSettingsGroup(title: "YouTube Music",', "        if app.roster.profiles.count > 1 {"))
    patch("Koda/Screens/YouTubeSignInView.swift", mac_file=True)
    patch("Koda/Screens/LastFMSettingsView.swift", mac_file=True)
    patch("Koda/Video/VideoWatchView.swift",
          mac('        .alert("Sign In to Rate Videos"', "\n    }\n\n    /// Tapping the rating",
              other="        .disabled(true)"))
    patch("Koda/Components/Loading.swift",
          mac('        case .signedOut: "YouTube signed this account out.',
              other='        case .signedOut: "This content is unavailable for local profiles."'))

    for path, text in pending.items():
        path.write_text(text)
