from pathlib import Path
import shutil
root=Path('Source')
def edit(name,old,new,count=1):
    f=root/name
    s=f.read_text()
    if old not in s and new and new in s:return
    assert s.count(old)==count, (name,old[:45],s.count(old))
    f.write_text(s.replace(old,new))
def cut(name,start,end):
    s=(root/name).read_text()
    if start in s:
        a=s.index(start)
        edit(name,s[a:s.index(end,a)],'')
p='Koda.xcodeproj/project.pbxproj'
if 'libMixer.a' not in (root/p).read_text() and 'libStudio.a' not in (root/p).read_text():
    edit(p,'PRODUCT_BUNDLE_IDENTIFIER = ivors.Koda;\n\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";','''PRODUCT_BUNDLE_IDENTIFIER = io.sosy.acestep;
                SWIFT_OBJC_BRIDGING_HEADER = "$(SRCROOT)/../Mixer.h";
                OTHER_LDFLAGS = ("$(inherited)", "$(SRCROOT)/../libMixer.a", "-lc++", "-framework", "Metal", "-framework", "MetalKit", "-framework", "Accelerate", "-framework", "Foundation", "-framework", "AudioToolbox");
                PRODUCT_NAME = "$(TARGET_NAME)";''',2)
    s=(root/p).read_text().replace('PRODUCT_BUNDLE_IDENTIFIER = ivors.Koda.', 'PRODUCT_BUNDLE_IDENTIFIER = io.sosy.acestep.').replace('INFOPLIST_KEY_CFBundleDisplayName = Koda;', 'INFOPLIST_KEY_CFBundleDisplayName = Mixer;').replace('MARKETING_VERSION = 0.4;', 'MARKETING_VERSION = 1.2;').replace('DEVELOPMENT_TEAM = 8VC8P8Y34N;', 'DEVELOPMENT_TEAM = "";')
    (root/p).write_text(s)
    for n in ['Shared/WidgetShare.swift','Koda-iOS.entitlements']:
        f=root/n;f.write_text(f.read_text().replace('group.ivors.Koda','group.io.sosy.acestep'))
    edit('Koda-Info.plist','<key>CFBundleURLTypes</key>','<key>UIFileSharingEnabled</key><true/>\n    <key>LSSupportsOpeningDocumentsInPlace</key><true/>\n    <key>CFBundleURLTypes</key>')
    edit('Koda/Screens/HomeView.swift','''            if app.settings.videoModeEnabled {
                ToolbarItem(placement: .topBarLeading) { ModeToggle() }
            }''','''            ToolbarItem(placement: .topBarLeading) { MixerButton() }''')
    edit('Koda/Screens/LibraryView.swift','''        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {''','''        .toolbar {
            ToolbarItem(placement: .topBarLeading) { MixerButton(library: true) }
            ToolbarItem(placement: .topBarTrailing) {''')
    cut('Koda/Onboarding/OnboardingView.swift','                // Off unless chosen:','            }\n            .padding(.horizontal, 32)')
    cut('Koda/Screens/SettingsView.swift','                Section {\n                    Toggle(isOn: $settings.videoModeEnabled)','                Section {\n                    NavigationLink {\n                        LyricsSettingsView()')
    edit('Koda/Screens/SettingsView.swift','                    UpdateCheckRow()\n','')
    edit('Koda/App/AppModel.swift','        updates.start()','        // Mixer uses its own release channel.')
    cut('Koda/App/AppSettings.swift','        let savedMode = d.string(forKey: Keys.mode)','        videoQuality = d.object')
    edit('Koda/App/AppSettings.swift','        videoQuality = d.object','        mode = .music\n        videoModeEnabled = false\n        videoQuality = d.object')
    edit('KodaCore/Sources/KodaCore/Playback/Player.swift','        if let file = audioStore?.completeStream(song.id) { return file }','''        if song.id.hasPrefix("mixer-") {
            let name = String(song.id.dropFirst(6))
            let base = (name as NSString).deletingPathExtension
            guard UUID(uuidString: base) != nil, ["mp3","wav"].contains((name as NSString).pathExtension) else { throw URLError(.badURL) }
            let url = URL.documentsDirectory.appending(path: "Music").appending(path: name)
            guard FileManager.default.fileExists(atPath: url.path) else { throw URLError(.fileDoesNotExist) }
            return ResolvedStream(videoId: song.id, url: url, userAgent: "", itag: 0, contentLength: nil,
                                  duration: song.duration, loudnessDb: nil, expiresAt: nil)
        }
        if let file = audioStore?.completeStream(song.id) { return file }''')
shutil.copyfile('MixerStudio.swift',root/'Koda/Screens/MixerStudio.swift')
lyrics='KodaCore/Sources/KodaCore/Lyrics/LyricsClient.swift'
if 'mixer-' not in (root/lyrics).read_text():
    edit(lyrics,'        guard !sources.isEmpty else { return nil }','''        if song.id.hasPrefix("mixer-") {
            let base = (String(song.id.dropFirst(6)) as NSString).deletingPathExtension
            guard UUID(uuidString: base) != nil,
                  let text = try? String(contentsOf: URL.applicationSupportDirectory.appending(path: "MixerLyrics/\\(base).txt"), encoding: .utf8),
                  !text.isEmpty else { return nil }
            return .plain(text)
        }
        guard !sources.isEmpty else { return nil }''')
image='Koda/Images/ImagePipeline.swift'
if 'mixer-art' not in (root/image).read_text():
    edit(image,'            guard let (data, response) = try? await session.data(from: url),','''            if url.scheme == "mixer-art", UUID(uuidString:url.lastPathComponent) != nil {
                let cover = URL.applicationSupportDirectory.appending(path:"MixerCovers").appending(path:url.lastPathComponent + ".jpg")
                guard let data = try? Data(contentsOf:cover) else { return nil }
                return Self.downsample(data,pixels:pixels)
            }
            guard let (data, response) = try? await session.data(from: url),''')
    actions='Koda/Components/SongActions.swift'
    f=root/actions
    s=f.read_text()
    for fragment in ['Button("Start Radio",','DownloadMenuItem(song: song)','NotInterestedMenu(song: song)']:
        line=next(l for l in s.splitlines() if l.strip().startswith(fragment))
        s=s.replace(line,'            if !song.id.hasPrefix("mixer-") { '+line.strip()+' }',1)
    s=s.replace('            ShareLink(item: URL(string: "https://music.youtube.com/watch?v=', '''            if song.id.hasPrefix("mixer-") {
                ShareLink(item:URL.documentsDirectory.appending(path:"Music").appending(path:String(song.id.dropFirst(6))))
            } else {
            ShareLink(item: URL(string: "https://music.youtube.com/watch?v=''').replace('Label("Share", systemImage: "square.and.arrow.up")','Label("Share", systemImage: "square.and.arrow.up")\n            }',1)
    f.write_text(s)
for f in Path('iOS').glob('*.swift'):
    shutil.copyfile(f,root/'Koda/Screens'/f.name)
info=root/'Koda-Info.plist'
if 'CADisableMinimumFrameDurationOnPhone' not in info.read_text():
    info.write_text(info.read_text().replace('<dict>','<dict>\n    <key>CADisableMinimumFrameDurationOnPhone</key><true/>',1).replace('Koda listens only while you search by voice.','Mixer uses the microphone for voice search and recording melody or rhythm guides.'))
