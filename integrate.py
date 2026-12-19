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
    s=(root/p).read_text().replace('PRODUCT_BUNDLE_IDENTIFIER = ivors.Koda.', 'PRODUCT_BUNDLE_IDENTIFIER = io.sosy.acestep.').replace('INFOPLIST_KEY_CFBundleDisplayName = Koda;', 'INFOPLIST_KEY_CFBundleDisplayName = Mixer;').replace('MARKETING_VERSION = 0.4;', 'MARKETING_VERSION = 1.3;').replace('DEVELOPMENT_TEAM = 8VC8P8Y34N;', 'DEVELOPMENT_TEAM = "";')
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

# Keep the iOS playback theme outside the shared macOS layouts.
phone='Koda/App/RootView.swift'
now='Koda/Player/NowPlayingView.swift'
if 'MixerRootLook(' not in (root/phone).read_text():
    edit(phone, '        phone\n        #else',
         '        phone.modifier(MixerRootLook(suspended: showsNowPlaying))\n        #else')
if 'MixerMeshVisibility(' not in (root/now).read_text():
    mesh='            MeshBackground(palette: app.nowPlayingPalette.palette, isAnimating: player.wantsToPlay && app.settings.animatesPlayerBackground)'
    edit(now,mesh,mesh+'\n            #if os(iOS)\n                .modifier(MixerMeshVisibility())\n            #endif')
if 'MixerPlayerAtmosphere(' not in (root/now).read_text():
    layout='            if isWide { wideLayout } else { tallLayout }'
    edit(now,layout,'''            #if os(iOS)
            MixerPlayerAtmosphere(overlay: showsMotionArt)
            #endif
'''+layout)
if 'MixerCoverLook(' not in (root/now).read_text():
    cover='            .matchedGeometryEffect(id: "artwork", in: artworkSpace, isSource: false)'
    edit(now,cover,'''            #if os(iOS)
            .modifier(MixerCoverLook(expanded: big && !showsMotionArt))
            #endif
'''+cover)

# Live player spectrum: reuse the existing AVPlayer processing tap.
player='KodaCore/Sources/KodaCore/Playback/Player.swift'
if 'public var mixerSpectrum' not in (root/player).read_text():
    edit(player,'private var usesChannels: Bool { autoMix || equalizer != .off }','private var usesChannels: Bool { true }')
    edit(player,'    private func giveLoadedSongsChannels() {','''    public var mixerSpectrum: SIMD3<Float> {
        guard wantsToPlay, !isBuffering, let item = avPlayer.currentItem,
              let channel = TransitionDSP.of(item) else { return .zero }
        return channel.meter.spectrum
    }
    private func giveLoadedSongsChannels() {''')
dsp='KodaCore/Sources/KodaCore/Playback/AutoMix/TransitionDSP.swift'
if 'var spectrum = SIMD3' not in (root/dsp).read_text():
    edit(dsp,'        var peak: Float = 0\n        var rms: Float = 0','        var spectrum = SIMD3<Float>.zero\n        var peak: Float = 0\n        var rms: Float = 0')
    edit(dsp,'    private var equalizerVersion = -1','    private var visualLow: Float = 0\n    private var visualMid: Float = 0\n    private var equalizerVersion = -1')
    edit(dsp,'        let meter = Meter(peak: peak,','''        var energy = SIMD3<Float>.zero
        var count = 0
        let low = Float(1 - exp(-2 * Double.pi * 120 / sampleRate))
        let mid = Float(1 - exp(-2 * Double.pi * 2500 / sampleRate))
        if let buffer = buffers.first, let data = buffer.mData?.assumingMemoryBound(to: Float.self) {
            let stride = max(1, Int(buffer.mNumberChannels))
            let n = min(frames, Int(buffer.mDataByteSize) / (4 * stride))
            for j in 0..<n {
                let x = data[j * stride]
                visualLow += low * (x - visualLow)
                visualMid += mid * (x - visualMid)
                let v = SIMD3(visualLow, visualMid - visualLow, x - visualMid)
                energy += v * v
                count += 1
            }
        }
        let spectrum = SIMD3<Float>(sqrt(energy.x / Float(max(1,count))), sqrt(energy.y / Float(max(1,count))), sqrt(energy.z / Float(max(1,count))))
        let meter = Meter(spectrum: spectrum, peak: peak,''')
if 'private var showsMotionArt: Bool { false }' not in (root/now).read_text():
    edit(now,'private var showsMotionArt: Bool { hasTallArt && (isWide || panel == .artwork) }','private var showsMotionArt: Bool { false }')

# Original Metal visualizer playback input.
if 'public var mixerVisualPCM' not in (root/player).read_text():
    edit(player,'    public var mixerSpectrum: SIMD3<Float> {','''    public var mixerVisualPCM: [Float] {
        guard wantsToPlay, !isBuffering, let item = avPlayer.currentItem,
              let channel = TransitionDSP.of(item) else { return [] }
        return channel.visualSnapshot()
    }
    public var mixerSpectrum: SIMD3<Float> {''')
if 'func visualSnapshot()' not in (root/dsp).read_text():
    edit(dsp,'import AudioToolbox','import AudioToolbox\nimport Accelerate')
    edit(dsp,'    private var visualLow: Float = 0','''    private let visualBuffer = OSAllocatedUnfairLock(initialState: [Float](repeating:0,count:2048))
    private let visualFFT = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
    deinit { if let visualFFT { vDSP_destroy_fftsetup(visualFFT) } }
    func visualSnapshot() -> [Float] {
        let pcm = visualBuffer.withLock { $0.map { $0 } }
        guard let fft = visualFFT else { return [] }
        var window = [Float](repeating:0,count:2048)
        vDSP_hann_window(&window,2048,Int32(vDSP_HANN_NORM))
        var real = [Float](repeating:0,count:1024)
        var imag = real
        for j in 0..<1024 {
            real[j] = pcm[2*j]*window[2*j]
            imag[j] = pcm[2*j+1]*window[2*j+1]
        }
        var result = [Float](repeating:0,count:3073)
        real.withUnsafeMutableBufferPointer { r in
            imag.withUnsafeMutableBufferPointer { q in
                var split = DSPSplitComplex(realp:r.baseAddress!,imagp:q.baseAddress!)
                vDSP_fft_zrip(fft,&split,1,11,FFTDirection(FFT_FORWARD))
                result[0] = abs(r[0])/2048
                result[1024] = abs(q[0])/2048
                for j in 1..<1024 { result[j] = hypot(r[j],q[j])/2048 }
            }
        }
        for j in 0..<2048 { result[1025+j] = pcm[j] }
        return result
    }
    private var visualLow: Float = 0''')
    edit(dsp,'            for j in 0..<n {','''            _ = visualBuffer.withLockIfAvailableUnchecked { ring in
                let k = min(n,2048)
                if k > 0 {
                    for j in 0..<(2048-k) { ring[j] = ring[j+k] }
                    for j in 0..<k { ring[2048-k+j] = data[(n-k+j)*stride] }
                }
            }
            for j in 0..<n {''')

# Persist the player Morph EQ independently of the selected preset.
if 'func setMixerMorphEQ' not in (root/player).read_text():
    edit(player,'    public var mixerSpectrum: SIMD3<Float> {','''    public func setMixerMorphEQ(x: Double, y: Double, z: Double, width: Double) {
        let bass = Float((y - 0.5) * 16)
        let treble = Float((x - 0.5) * 16)
        let presence = Float(z * 3)
        let spread = Float((width - 0.5) * 4)
        let gains: [Float] = [bass,bass,bass*0.7,bass*0.3,presence,presence+spread,treble*0.4,treble*0.7,treble,treble]
        UserDefaults.standard.set(gains.map(Double.init), forKey:"mixer.eq.gains")
        TransitionDSP.setEqualizer(gains)
    }
    public var mixerSpectrum: SIMD3<Float> {''')
    edit(player,'        let item = AVPlayerItem(asset: asset)','''        if let saved = UserDefaults.standard.array(forKey:"mixer.eq.gains") as? [Double], saved.count == 10 {
            TransitionDSP.setEqualizer(saved.map(Float.init))
        }
        let item = AVPlayerItem(asset: asset)''')

# MAX requests the highest available stream quality regardless of network class.
if 'mixer.rage.max' not in (root/player).read_text():
    s=(root/player).read_text()
    s=s.replace('quality: streamQuality)', 'quality: UserDefaults.standard.bool(forKey:"mixer.rage.max") ? .high : streamQuality)')
    (root/player).write_text(s)
