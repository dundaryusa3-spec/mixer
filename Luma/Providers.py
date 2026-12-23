"""Register independent lyric providers in the existing KodaCore resolver."""
from pathlib import Path


def apply(root: Path) -> None:
    providers = Path(__file__).with_name("Providers")
    lyrics = root / "KodaCore/Sources/KodaCore/Lyrics"
    client = lyrics / "LyricsClient.swift"
    settings = root / "Koda/App/AppSettings.swift"
    pending = {}

    def replace(text, old, new):
        if new in text:
            return text
        if text.count(old) != 1:
            raise ValueError(f"Unexpected lyrics integration point: {old[:76]}")
        return text.replace(old, new)

    code = client.read_text()
    if "case .netease: { await netease(query) }" not in code:
        begin = code.index("    private static let betterLyricsEndpoints = [")
        end = code.index("    public init(session:", begin)
        code = code[:begin] + code[end:]
        begin = code.index("    // MARK: BetterLyrics")
        end = code.index("    /// TTML or LRC as the body", begin)
        code = code[:begin] + code[end:]
        code = replace(code, "case .betterLyrics: { await betterLyrics(query) }",
                       """case .betterLyrics: { await catalogue(query, source: .betterLyrics) }
            case .netease: { await netease(query) }
            case .amll: { await amll(query) }
            case .qq: { await catalogue(query, source: .qq) }
            case .kugou: { await catalogue(query, source: .kugou) }""")
        code = replace(code, "    case youLyPlus, betterLyrics, lrclib",
                       "    case youLyPlus, betterLyrics, lrclib, netease, amll, qq, kugou")
        code = replace(code, '        case .lrclib: "LRCLIB"', '''        case .lrclib: "LRCLIB"
        case .netease: "NetEase Cloud Music"
        case .amll: "AMLL DB"
        case .qq: "QQ Music"
        case .kugou: "KuGou Music"''')
        code = replace(code, '        case .betterLyrics: "Word-by-word, from several catalogues"',
                       '''        case .betterLyrics: "Word-by-word from the main BetterLyrics catalogue"
        case .netease: "Timed lyrics matched by recording, artist and duration"
        case .amll: "Community-synced TTML with word timings"
        case .qq: "QQ Music timings via BetterLyrics"
        case .kugou: "KuGou timings via BetterLyrics"''')
        code = replace(code, "    private func fetch(_ url:", "    func fetch(_ url:")
        code = replace(code, "        guard var components = URLComponents(string: url) else",
                       "        guard !Task.isCancelled, var components = URLComponents(string: url) else")
        code = replace(code, "        guard let url = components.url else { return nil }",
                       '''        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = components.url else { return nil }''')
        code = replace(code, "        request.timeoutInterval = 8",
                       '''        request.timeoutInterval = 8
        request.httpShouldHandleCookies = false
        if url.host == "music.163.com" {
            request.setValue("https://music.163.com/", forHTTPHeaderField: "Referer")
        }''')
        code = replace(code, "(200..<300).contains(status), !data.isEmpty else",
                       "(200..<300).contains(status), !Task.isCancelled,\n              !data.isEmpty, data.count <= 4_194_304 else")
        code = replace(code, '''        if body.hasPrefix("<") { return Lyrics.parseAny(body) }''',
                       '''        if body.hasPrefix("<") || body.hasPrefix("[") { return Self.timedText(body) }''')
        pending[client] = code

    # If a listener disabled the former combined source, opening Settings must not silently
    # re-enable its mirrors. Migrate only once, so independent toggles survive every restart.
    old = "        disabledLyricsSources = Set((d.stringArray(forKey: Keys.lyricsDisabled) ?? []).compactMap(LyricsSource.init(rawValue:)))"
    new = r"""        var disabled = Set((d.stringArray(forKey: Keys.lyricsDisabled) ?? []).compactMap(LyricsSource.init(rawValue:)))
        let splitKey = "luma.lyrics.separateCatalogues.v1"
        if !d.bool(forKey: splitKey) {
            if disabled.contains(.betterLyrics), !saved.contains(.qq), !saved.contains(.kugou) {
                disabled.formUnion([.qq, .kugou])
                d.set(disabled.map(\.rawValue), forKey: Keys.lyricsDisabled)
            }
            d.set(true, forKey: splitKey)
        }
        disabledLyricsSources = disabled"""
    pending[settings] = replace(settings.read_text(), old, new)
    for name in ("Koda/Screens/SettingsView.swift", "Koda/Mac/MacSettingsView.swift"):
        path = root / name
        pending[path] = path.read_text().replace(
            "Lyrics come from YouLyPlus, BetterLyrics and LRCLIB.",
            "Lyrics come from YouLyPlus, BetterLyrics, LRCLIB, NetEase, AMLL DB, QQ Music and KuGou.")
    for file in providers.glob("*.swift"):
        pending[lyrics / file.name] = file.read_text()
    for file in (providers / "Tests").glob("*.swift"):
        pending[root / "KodaCore/Tests/KodaCoreTests" / file.name] = file.read_text()
    for path, content in pending.items():
        if not path.is_file() or path.read_text() != content:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content)
