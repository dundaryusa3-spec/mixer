"""Assemble the Luma iPhone target with Mixer stores, widgets, playback and lyrics."""
from pathlib import Path
import shutil
from Luma import Accounts, Navigation

here = Path(__file__).parent
target_id = "DBA4A7502F9BBFCB008BC5A9"
old_id = "1FA79FA3307FF22C0099A7C2"


def project(root):
    template = root / "Koda.xcodeproj/project.pbxproj"
    s = template.read_text()
    group = "DBA4A7532F9BBFCB008BC5A9 /* Luma */"
    koda = "1FA79FA6307FF22C0099A7C2 /* Koda */"
    res = "F011A0000000000000000001 /* FoliaPlayer */"
    asset = "F011A0000000000000000002 /* FoliaPlayer in Resources */"
    if group not in s:
        def insert(section, entry):
            nonlocal s
            anchor = "/* Begin " + section + " section */\n"
            if s.count(anchor) != 1:
                raise ValueError(section)
            s = s.replace(anchor, anchor + "\t\t" + entry + "\n")
        insert("PBXFileSystemSynchronizedRootGroup", group + ' = {isa = PBXFileSystemSynchronizedRootGroup; path = Luma; sourceTree = "<group>"; };')
        insert("PBXFileReference", res + ' = {isa = PBXFileReference; lastKnownFileType = folder; path = FoliaPlayer; sourceTree = "<group>"; };')
        insert("PBXBuildFile", asset + ' = {isa = PBXBuildFile; fileRef = ' + res + '; };')
        a = s.index('files = (\n', s.index('1FA79FA2307FF22C0099A7C2 /* Resources */ = {')) + len('files = (\n')
        s = s[:a] + '\t\t\t\t' + asset + ',\n' + s[a:]
        s = s.replace(koda + ',', group + ',\n\t\t\t\t' + res + ',\n\t\t\t\t' + koda + ',', 1)
        a = s.index(koda + ',', s.index(old_id + " /* Koda */ = {"))
        s = s[:a] + group + ',\n\t\t\t\t' + s[a:]
        template.write_text(s)
    a = s.index('\t\t' + old_id + ' /* Koda */ = {')
    b = s.index('\n\t\t};', a) + 5
    mixer = s[a:b]
    phone = (here / 'Project/PhoneTarget.pbxproj').read_text().rstrip()
    for key in ('buildConfigurationList', 'buildPhases', 'dependencies', 'fileSystemSynchronizedGroups', 'packageProductDependencies'):
        def field(block):
            start = block.index('\t\t\t' + key + ' = ')
            return block[start:block.index(';', start) + 1]
        phone = phone.replace(field(phone), field(mixer))
    s = s[:a] + phone + s[b:]
    s = s.replace(old_id + " /* Koda */", target_id + " /* Luma */").replace(old_id, target_id)
    s = s.replace('1FA79FA4307FF22C0099A7C2 /* Koda.app */', 'DBA4A7512F9BBFCB008BC5A9 /* Luma.app */')
    s = s.replace('path = Koda.app;', 'path = Luma.app;', 1)
    s = s.replace('PBXNativeTarget "Koda"', 'PBXNativeTarget "Luma"').replace('PBXProject "Koda"', 'PBXProject "Luma"')
    out = root / 'Luma.xcodeproj'
    schemes = out / 'xcshareddata/xcschemes'
    schemes.mkdir(exist_ok=True, parents=True)
    shutil.copyfile(here / 'Project/Luma.xcscheme', schemes / 'Luma.xcscheme')
    (out / 'project.pbxproj').write_text(s)


def player(root):
    file = root / "Koda/Player/NowPlayingView.swift"
    source = file.read_text()
    if 'FullPlayerView(panel:' not in source:
        anchor = '            if isWide { wideLayout } else { tallLayout }'
        assert source.count(anchor) == 1
        source = source.replace(anchor, '''            #if os(iOS)
            if isWide { ZStack { FoliaPlayerScene(); wideLayout } } else { FullPlayerView(panel: $panel, close: close) }
            #else
            if isWide { wideLayout } else { tallLayout }
            #endif''')
        for name in ('LyricsTimingMenu', 'FailureBanner', 'SleepTimerPill'):
            source = source.replace('private struct ' + name + ':', 'struct ' + name + ':')
        file.write_text(source)
    file = root / "Koda/Player/KaraokeLyrics.swift"
    source = file.read_text()
    if 'FoliaLyrics(' in source:
        return
    source = source.replace('private struct KaraokeLine:', 'struct KaraokeLine:').replace('private struct InterludeDots:', 'struct InterludeDots:')
    source = source.replace('struct LyricsStyle {', 'struct LyricsStyle {\n    var clockwork = false')
    source = source.replace('fontSize, weight: .bold)', 'fontSize, weight: clockwork ? .light : .bold)')
    a = source.index('    var body: some View {\n        TimelineView(.periodic')
    b = source.index('        .overlay(alignment: .bottomLeading)', a)
    old = source[a:b].replace('    var body:', '    private var scrollingLyrics:', 1)
    source = source[:a] + old + '''    }

    #if os(iOS)
    @AppStorage("mx.karaoke") private var mixerKaraoke = false
    @AppStorage("mx.revision") private var mixerRevision = 0
    @AppStorage("luma.lyrics.animation") private var animation: String = "pendolo"
    #endif

    var body: some View {
        Group {
            #if os(iOS)
            let _ = mixerRevision
            if mixerKaraoke {
                scrollingLyrics
            } else {
            FoliaLyrics(lines: lines, offset: offset, mode: MixerChoice.animation(player.current?.id, animation), extra: extra) { line in
                if let song = player.current { shareFrom = ShareStart(line: line.id, song: song) }
            }
            }
            #else
            scrollingLyrics
            #endif
        }
''' + source[b:]
    source = source.replace('    @State private var language: String?', '''    @AppStorage("mx.tr") private var mixerTurkish = false
    @State private var language: String?''')
    source = source.replace('return code != Locale.current.language.languageCode', 'return code != (mixerTurkish ? Locale.Language(identifier: "tr").languageCode : Locale.current.language.languageCode)')
    source = source.replace('identifier: language), target: nil)', 'identifier: language), target: mixerTurkish ? Locale.Language(identifier: "tr") : nil)')
    source = source.replace('        .onChange(of: app.settings.lyricsExtra)', '''        .onChange(of: mixerTurkish) {
            translations = [:]
            translating = nil
            updateTranslation()
        }
        .onChange(of: app.settings.lyricsExtra)''')
    source = source.replace('private var voice: LyricVoice { style.duetSides && line.voice == .duet ? .duet : .lead }', '''private var voice: LyricVoice {
        switch UserDefaults.standard.integer(forKey: "mx.align") {
        case 1: .lead
        case 2: .together
        case 3: .duet
        default: style.duetSides && line.voice == .duet ? .duet : .lead
        }
    }''')
    source = source.replace('var font: Font { .system(size: fontSize, weight: clockwork ? .light : .bold) }', '''var font: Font {
        if clockwork { return .system(size: fontSize, weight: .light) }
        let face: Font.Design = switch UserDefaults.standard.integer(forKey: "mx.font") {
        case 1: .rounded
        case 2: .serif
        case 3: .monospaced
        default: .default
        }
        let weight: Font.Weight = switch UserDefaults.standard.integer(forKey: "mx.weight") {
        case 1: .regular
        case 2: .medium
        default: .bold
        }
        return .system(size: fontSize, weight: weight, design: face)
    }''')
    file.write_text(source)


def apply(root):
    Accounts.apply(root)
    Navigation.apply(root)
    player(root)
    for folder in ('App', 'Artwork', 'Controls', 'Native', 'Lyrics', 'Notices'):
        shutil.copytree(here / folder, root / 'Luma' / folder, dirs_exist_ok=True,
                        ignore=shutil.ignore_patterns('__pycache__'))
    project(root)
