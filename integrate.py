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
if 'MixerPlainPlayer()' not in (root/now).read_text():
    source=(root/now).read_text()
    start=source.index('            MeshBackground(')
    end=source.index('            if isWide { wideLayout',start)
    edit(now,source[start:end],'''            #if os(iOS)
            MixerPlainPlayer()
            #else
'''+source[start:end]+'''            #endif
''')
    edit(now,r'''        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)''',r'''        #if os(iOS)
        .foregroundStyle(Color.primary)
        .tint(Color.primary)
        #else
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        #endif''')
    for file in (now,'Koda/Player/Scrubber.swift'):
        f=root/file
        f.write_text(f.read_text().replace('.white.opacity(', 'Color.primary.opacity(')
                     .replace('liked ? Color.pink : .white','liked ? Color.pink : Color.primary')
                     .replace('view.tintColor = .white','view.tintColor = .label')
                     .replace('.shadow(color: .black.opacity(big ? (isLoadingSong ? 0.2 : 0.35) : 0.25), radius: big ? 30 : 8, y: big ? 18 : 4)', '.shadow(color: .clear, radius: 0)'))
if 'MixerCoverLook(' not in (root/now).read_text():
    cover='            .matchedGeometryEffect(id: "artwork", in: artworkSpace, isSource: false)'
    edit(now,cover,'''            #if os(iOS)
            .modifier(MixerCoverLook(expanded: big && !showsMotionArt))
            #endif
'''+cover)

# Only the full-screen player should change the active heart to white in dark mode.
if 'var neutralHeart:' not in (root/now).read_text():
    edit(now,'    @State private var panel: Panel = .artwork',r"""    @State private var panel: Panel = .artwork
    @Environment(\.colorScheme) private var mixerScheme""")
    edit(now,'struct LikeButton: View {\n    let song: Song',"""struct LikeButton: View {
    let song: Song
    var neutralHeart: Bool = false""")
    edit(now,'LikeButton(song: song)', 'LikeButton(song: song, neutralHeart: mixerScheme == .dark && !Platform.isMac)')
    edit(now,'liked ? Color.pink : Color.primary','liked && !neutralHeart ? Color.pink : Color.primary')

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
    edit(dsp,'import AudioToolbox','import AudioToolbox\nimport Accelerate\nimport Dispatch')
    edit(dsp,'    private var visualLow: Float = 0','''    private let visualBuffer = OSAllocatedUnfairLock(initialState: [Float](repeating:0,count:2048))
    private let visualFFT = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2))
    deinit { if let visualFFT { vDSP_destroy_fftsetup(visualFFT) } }
    private let visualMailbox = OSAllocatedUnfairLock(initialState: (running: false, result: [Float]()))
    private let visualQueue = DispatchQueue(label: "com.mixer.player.fft", qos: .userInitiated)
    func visualSnapshot() -> [Float] {
        let state = visualMailbox.withLock { box -> (Bool, [Float]) in
            let launch = !box.running
            if launch { box.running = true }
            return (launch,box.result)
        }
        if state.0 {
            visualQueue.async { [weak self] in
                guard let self else { return }
                let fresh = self.computeVisualSnapshot()
                self.visualMailbox.withLock { box in
                    box.result = fresh
                    box.running = false
                }
            }
        }
        return state.1
    }
    private func computeVisualSnapshot() -> [Float] {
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


# Rage MAX entry points are additive; existing Home/Library/Radio backgrounds stay plain.
for screen, anchor, section in [
    ('HomeView.swift', 'ToolbarItem(placement: .topBarLeading) { MixerButton() }', 'Assistant'),
    ('LibraryView.swift', 'ToolbarItem(placement: .topBarLeading) { MixerButton(library: true) }', 'Library'),
    ('RadioView.swift', 'ProfileToolbarButton { app.isProfilePresented = true }', 'Radio'),
    ('SearchView.swift', 'Button("Search by Voice", systemImage: "mic") {', 'Search'),
]:
    name='Koda/Screens/'+screen
    if 'RageMaxButton(section:' not in (root/name).read_text():
        if section in ['Radio','Search']:
            edit(name,anchor,'RageMaxButton(section: "'+section+'")\n                '+anchor)
        else:
            edit(name,anchor,anchor+'\n            ToolbarItem(placement: .topBarTrailing) { RageMaxButton(section: "'+section+'") }')

# Third-octave filters use actual 31 individual biquad bands, keeping legacy presets intact.
eq='KodaCore/Sources/KodaCore/Playback/Equalizer.swift'
if not (root/eq).exists():
    eq='KodaCore/Sources/KodaCore/Playback/Equalizer/Equalizer.swift'
if 'thirdOctave' not in (root/eq).read_text():
    edit(eq,'        var sections: [Biquad.Coefficients] = []\n        for (index, gain) in gains.prefix(frequencies.count).enumerated() where abs(gain) >= 0.05 {\n            let frequency = frequencies[index]','''        let thirdOctave: [Float] = [20,25,31.5,40,50,63,80,100,125,160,200,250,315,400,500,630,800,1000,1250,1600,2000,2500,3150,4000,5000,6300,8000,10000,12500,16000,20000]
        let graphic = gains.count == 31
        let centers = graphic ? thirdOctave : frequencies
        var sections: [Biquad.Coefficients] = []
        for (index, raw) in gains.prefix(centers.count).enumerated() where raw.isFinite && abs(raw) >= 0.05 {
            let gain = min(12,max(-12,raw))
            let frequency = centers[index]
            if graphic {
                if Double(frequency) < sampleRate * 0.45 {
                    sections.append(.peak(frequency, gain: gain, sampleRate: sampleRate, q: 4.318))
                }
                continue
            }''')
    edit(eq,'static func peak(_ frequency: Float, gain: Float, sampleRate: Double) -> Self','static func peak(_ frequency: Float, gain: Float, sampleRate: Double, q: Float = 1.41) -> Self')
    edit(eq,'let alpha = sinw / (2 * 1.41)','let alpha = sinw / (2 * q)')
if 'func setMixerGraphicEQ' not in (root/player).read_text():
    edit(player,'    public func setMixerMorphEQ(x: Double, y: Double, z: Double, width: Double) {','''    public func setMixerGraphicEQ(_ values: [Double]) {
        guard values.count == 31, values.allSatisfy({ $0.isFinite }) else { return }
        let gains = values.map { min(12,max(-12,$0)) }
        UserDefaults.standard.set(true,forKey:"mixer.max.graphic")
        UserDefaults.standard.set(gains,forKey:"mixer.eq.gains")
        TransitionDSP.setEqualizer(gains.map(Float.init))
    }
    public func setMixerMastering(_ enabled: Bool) {
        TransitionDSP.setMastering(enabled && UserDefaults.standard.bool(forKey:"mixer.rage.max"))
    }
    public func setMixerMorphEQ(x: Double, y: Double, z: Double, width: Double, persist: Bool = true) {
        guard [x,y,z,width].allSatisfy({ $0.isFinite }) else { return }
        if persist { UserDefaults.standard.set(false,forKey:"mixer.max.graphic") }
''')
    edit(player,'        UserDefaults.standard.set(gains.map(Double.init), forKey:"mixer.eq.gains")','        if persist { UserDefaults.standard.set(gains.map(Double.init), forKey:"mixer.eq.gains") }')
    edit(player,'saved.count == 10 {','[10,31].contains(saved.count) {')
    edit(player,'        let item = AVPlayerItem(asset: asset)','''        let defaults = UserDefaults.standard
        TransitionDSP.setMastering(defaults.bool(forKey:"mixer.rage.max") && (defaults.object(forKey:"mixer.max.master") == nil || defaults.bool(forKey:"mixer.max.master")))
        let item = AVPlayerItem(asset: asset)''')
if 'static func setMastering' not in (root/dsp).read_text():
    edit(dsp,'    static func setEqualizer(_ gains: [Float]) {','''    private static let mastering = OSAllocatedUnfairLock(initialState: false)
    private var masterActive = false
    static func setMastering(_ enabled: Bool) { mastering.withLock { $0 = enabled } }

    static func setEqualizer(_ gains: [Float]) {''')
    edit(dsp,'        var samples = 0','''        if let enabled = Self.mastering.withLockIfAvailable({ $0 }) { masterActive = enabled }
        if masterActive {
            peak = 0
            sumSquares = 0
            for buffer in buffers {
                guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let n = min(Int(buffer.mDataByteSize) / 4, frames * Int(buffer.mNumberChannels))
                for i in 0..<n {
                    let input = data[i]
                    let x = input.isFinite ? input : 0
                    let magnitude = abs(x)
                    let limited = magnitude <= 0.8 ? magnitude : 0.8 + 0.18 * (1 - exp(-(magnitude - 0.8) / 0.18))
                    let value = x < 0 ? -limited : limited
                    data[i] = value
                    peak = max(peak,abs(value))
                    sumSquares += value * value
                }
            }
        }
        var samples = 0''')

# Adaptive processing also runs while the player cover is closed.
if 'func updateMixerAdaptive' not in (root/player).read_text():
    edit(player,'    private func periodicTick() {','''    private var mixerAdaptiveActive = false
    private var mixerAdaptiveSpectrum = SIMD3<Double>.zero
    private func updateMixerAdaptive() {
        let d = UserDefaults.standard
        let enabled = d.bool(forKey:"mixer.rage.max")
        setMixerMastering(d.object(forKey:"mixer.max.master") == nil || d.bool(forKey:"mixer.max.master"))
        guard !d.bool(forKey:"mixer.max.graphic") else { mixerAdaptiveActive = false; return }
        let auto = enabled && d.bool(forKey:"mixer.max.autoMorph")
        let bass = enabled && d.bool(forKey:"mixer.max.bass")
        func coordinate(_ key: String, _ fallback: Double) -> Double {
            guard d.object(forKey:key) != nil else { return fallback }
            let v = d.double(forKey:key)
            return v.isFinite ? min(1,max(0,v)) : fallback
        }
        let x = coordinate("mixer.x",0.5), y = coordinate("mixer.y",0.5)
        let z = coordinate("mixer.z",0), width = coordinate("mixer.width",0.5)
        if auto || bass {
            let v = mixerSpectrum
            let sum = Double(v.x+v.y+v.z)
            guard sum > 0.0001 else { return }
            let fresh = SIMD3(Double(v.x),Double(v.y),Double(v.z)) / sum
            mixerAdaptiveSpectrum = mixerAdaptiveActive ? mixerAdaptiveSpectrum * 0.7 + fresh * 0.3 : fresh
            mixerAdaptiveActive = true
            let low = bass ? min(0.2,max(-0.1,0.35-mixerAdaptiveSpectrum.x)) : 0
            let high = auto ? min(0.15,max(-0.15,0.25-mixerAdaptiveSpectrum.z)) : 0
            setMixerMorphEQ(x:min(1,max(0,x+high)),y:min(1,max(0,y+low)),z:z,width:width,persist:false)
        } else if mixerAdaptiveActive {
            mixerAdaptiveActive = false
            setMixerMorphEQ(x:x,y:y,z:z,width:width,persist:false)
        }
    }
    private func periodicTick() {
        updateMixerAdaptive()''')


# Keep downloaded artwork on disk. Release only decoded thumbnails before synthesis.
if 'func releaseDecodedArtForRender()' not in (root/image).read_text():
    edit(image,'    func clear() {','''    func releaseDecodedArtForRender() { memory.removeAllObjects() }

    func clear() {''')

# Keep Radio and Search plain. Apply mist only to the Home and Library roots.
for screen in ['HomeView().id(model.roster.activeID)', 'RadioView()', 'LibraryView()', 'SearchView()']:
    anchor='                        '+screen+'.routeDestinations()'
    surface='MixerMist().ignoresSafeArea()' if screen.startswith(('HomeView(', 'LibraryView(')) else 'MixerSurface()'
    edit(phone,anchor,'                        '+screen+'.frame(maxWidth: .infinity, maxHeight: .infinity).background { '+surface+' }.routeDestinations()')

# Clear a stale cover when playback moves to a track without usable artwork.
paletteFile='Koda/Images/Palette.swift'
edit(paletteFile, '        guard let url = artwork?.url(pixels: 200), url != loadedFor else { return }', '''        guard !Task.isCancelled else { return }
        guard let url = artwork?.url(pixels: 200) else {
            loadedFor = nil
            palette = .fallback
            return
        }
        guard url != loadedFor else { return }''')
edit(paletteFile, '''        loadedFor = url
        guard let image = await ImagePipeline.shared.image(url, pixels: 200) else { return }
        let next = PaletteExtractor.palette(for: image)
        guard loadedFor == url else { return }''', '''        let result = await ImagePipeline.shared.image(url, pixels: 200)
        guard !Task.isCancelled else { return }
        guard let image = result else {
            loadedFor = nil
            palette = .fallback
            return
        }
        loadedFor = url
        let next = PaletteExtractor.palette(for: image)''')

# The pushed Liked Songs list has its own system canvas above the Library tab.
browse='Koda/Screens/BrowseViews.swift'
source=(root/browse).read_text()
start=source.index('    private var phoneBody:',source.index('struct SavedSongsView: View {'))
end=source.index('        .searchable(',start)
block=source[start:end]
if 'MixerFrost()' not in block:
    row='                    .allowsHitTesting(!selecting)'
    style='        .listStyle(.plain)\n        #if os(iOS)'
    assert block.count(row)==block.count(style)==1
    updated=block.replace(row,row+'''
                    .listRowBackground(source == .liked ? Color.clear : nil)''')
    updated=updated.replace(style,style+'''
        .scrollContentBackground(source == .liked ? .hidden : .automatic)
        .background {
            if source == .liked { MixerFrost().ignoresSafeArea() }
        }''')
    edit(browse,block,updated)
