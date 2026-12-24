"""Apply Mixer UI, playback and chat to the pinned iOS target."""
from pathlib import Path
import plistlib
import shutil
root=Path('Source')
def edit(name,old,new,count=1):
    f=root/name
    s=f.read_text()
    if old not in s and new and new in s:return
    if s.count(old)!=count:
        raise ValueError(f"{name}: expected {count} occurrence(s) of {old[:60]!r}, found {s.count(old)}")
    f.write_text(s.replace(old,new))
def cut(name,start,end):
    s=(root/name).read_text()
    if start in s:
        a=s.index(start)
        edit(name,s[a:s.index(end,a)],'')
p = 'Koda.xcodeproj/project.pbxproj'
project = (root/p).read_text()
if 'SWIFT_OBJC_BRIDGING_HEADER' in project:
    raise SystemExit("Use a clean copy of the pinned iKoda source in Source/. The previous project has a native bridging header.")
if 'PRODUCT_BUNDLE_IDENTIFIER = io.sosy.acestep;' not in project:
    # Keep the installed app's identity and shared storage.
    edit(p, 'PRODUCT_BUNDLE_IDENTIFIER = ivors.Koda;\n\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";',
         'PRODUCT_BUNDLE_IDENTIFIER = io.sosy.acestep;\n\t\t\t\tPRODUCT_NAME = "$(TARGET_NAME)";', 2)
    s=(root/p).read_text().replace('PRODUCT_BUNDLE_IDENTIFIER = ivors.Koda.', 'PRODUCT_BUNDLE_IDENTIFIER = io.sosy.acestep.')
    s=s.replace('INFOPLIST_KEY_CFBundleDisplayName = Koda;', 'INFOPLIST_KEY_CFBundleDisplayName = Mixer;')
    s=s.replace('MARKETING_VERSION = 0.4;', 'MARKETING_VERSION = 1.4;').replace('CURRENT_PROJECT_VERSION = 4;', 'CURRENT_PROJECT_VERSION = 5;')
    (root/p).write_text(s.replace('DEVELOPMENT_TEAM = 8VC8P8Y34N;', 'DEVELOPMENT_TEAM = "";'))
    for n in ['Shared/WidgetShare.swift','Koda-iOS.entitlements']:
        f=root/n
        f.write_text(f.read_text().replace('group.ivors.Koda','group.io.sosy.acestep'))
    edit('Koda/Screens/HomeView.swift','''            if app.settings.videoModeEnabled {
                ToolbarItem(placement: .topBarLeading) { ModeToggle() }
            }''','''            ToolbarItem(placement: .topBarLeading) { MixerAIButton(section: "Home") }''')
    edit('Koda/Screens/LibraryView.swift','''        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {''','''        .toolbar {
            ToolbarItem(placement: .topBarLeading) { MixerAIButton(section: "Library") }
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
                let file = String(song.id.dropFirst(6)) as NSString
                if UUID(uuidString: file.deletingPathExtension) != nil, ["mp3", "wav"].contains(file.pathExtension) {
                    ShareLink(item: URL.documentsDirectory.appending(path: "Music").appending(path: file as String))
                }
            } else {
            ShareLink(item: URL(string: "https://music.youtube.com/watch?v=''').replace('Label("Share", systemImage: "square.and.arrow.up")','Label("Share", systemImage: "square.and.arrow.up")\n            }',1)
    f.write_text(s)
for f in sorted(Path('iOS').glob('*.swift')):
    target = root/'Koda/Screens'/f.name
    if not target.is_file() or target.read_bytes() != f.read_bytes():
        shutil.copyfile(f, target)
info = root/'Koda-Info.plist'
settings = plistlib.loads(info.read_bytes())
settings.update(UIFileSharingEnabled=True, LSSupportsOpeningDocumentsInPlace=True,
                CADisableMinimumFrameDurationOnPhone=True,
                NSLocalNetworkUsageDescription="Mixer connects to the local chat server you choose to answer your questions.",
                NSAppTransportSecurity={"NSAllowsLocalNetworking": True})
for key in settings:
    if key.endswith('UsageDescription') and isinstance(settings[key], str):
        settings[key] = settings[key].replace('Koda ', 'Mixer ')
info.write_bytes(plistlib.dumps(settings, sort_keys=False))

# Keep the iOS playback theme outside the shared macOS layouts.
phone='Koda/App/RootView.swift'
now='Koda/Player/NowPlayingView.swift'
if 'MixerRootLook(' not in (root/phone).read_text():
    edit(phone, '        phone\n        #else',
         '        phone.modifier(MixerRootLook(suspended: showsNowPlaying))\n        #else')
if '.mixerResetTabPaths' not in (root/phone).read_text():
    edit(phone, 'import KodaCore', 'import Combine\nimport Foundation\nimport KodaCore')
    edit(phone, '        .tabBarMinimizeBehavior(.onScrollDown)', '''        .onReceive(NotificationCenter.default.publisher(for: .mixerResetTabPaths)) { note in
            guard let tab = note.object as? AppTab else { return }
            switch tab {
            case .home: homePath = []
            case .radio: radioPath = []
            case .library: libraryPath = []
            case .search: searchPath = []
            default: break
            }
        }
        .tabBarMinimizeBehavior(.onScrollDown)''')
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
                     .replace('view.tintColor = .white','view.tintColor = .label'))
# Keep iKoda's native artwork and crossfade. Do not load looping covers on iPhone.
if 'animated: nil, isPlaying: false' not in (root/now).read_text():
    edit(now, 'animated: big && !showsMotionArt ? player.current : nil, isPlaying: player.wantsToPlay)',
         'animated: nil, isPlaying: false)')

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
    edit(player,'        let item = AVPlayerItem(asset: asset)','''        let songGains = current.flatMap { UserDefaults.standard.array(forKey: "mx.eq." + $0.id) as? [Double] }
        if let saved = songGains ?? (UserDefaults.standard.array(forKey:"mixer.eq.gains") as? [Double]), saved.count == 10 {
            TransitionDSP.setEqualizer(saved.map(Float.init))
        }
        let item = AVPlayerItem(asset: asset)''')

# Pro requests the highest available stream quality regardless of network class.
if 'mixer.pro' not in (root/player).read_text():
    s=(root/player).read_text()
    s=s.replace('quality: streamQuality)', 'quality: UserDefaults.standard.bool(forKey:"mixer.pro") ? .high : streamQuality)')
    (root/player).write_text(s)


for section, indent in [('Radio',16), ('Search',12)]:
    name = f'Koda/Screens/{section}View.swift'
    if 'MixerAIButton(section:' not in (root/name).read_text():
        anchor = ' '*indent+'ToolbarItem(placement: .topBarTrailing) {'
        button = ' '*indent+'ToolbarItem(placement: .topBarLeading) { MixerAIButton(section: "'+section+'") }'
        edit(name, anchor, button+'\n'+anchor)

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
        TransitionDSP.setMastering(enabled && UserDefaults.standard.bool(forKey:"mixer.pro"))
    }
    public func setMixerMorphEQ(x: Double, y: Double, z: Double, width: Double, persist: Bool = true) {
        guard [x,y,z,width].allSatisfy({ $0.isFinite }) else { return }
        if persist { UserDefaults.standard.set(false,forKey:"mixer.max.graphic") }
''')
    edit(player,'        UserDefaults.standard.set(gains.map(Double.init), forKey:"mixer.eq.gains")','        if persist { UserDefaults.standard.set(gains.map(Double.init), forKey:"mixer.eq.gains") }')
    edit(player,'saved.count == 10 {','[10,31].contains(saved.count) {')
    edit(player,'        let item = AVPlayerItem(asset: asset)','''        let defaults = UserDefaults.standard
        TransitionDSP.setMastering(defaults.bool(forKey:"mixer.pro") && (defaults.object(forKey:"mixer.max.master") == nil || defaults.bool(forKey:"mixer.max.master")))
        let item = AVPlayerItem(asset: asset)''')
if 'static func setMastering' not in (root/dsp).read_text():
    edit(dsp, '        applyEqualizer(buffers, frames: frames)', '        applyEqualizer(buffers, frames: frames)\n        shapeMixer(buffers, frames)')
    edit(dsp,'    static func setEqualizer(_ gains: [Float]) {','''    private static let effects = OSAllocatedUnfairLock(initialState: SIMD4<Float>.zero)
    static func setMixerEffects(_ values: SIMD4<Float>) { effects.withLock { $0 = values } }
    private var shape = SIMD4<Float>.zero
    private var lows = SIMD2<Float>.zero
    private var mids = SIMD2<Float>.zero
    private var highs = SIMD2<Float>.zero
    private var nightGain: Float = 1
    private func shapeMixer(_ buffers: UnsafeMutableBufferPointer<AudioBuffer>, _ frames: Int) {
        if let next = Self.effects.withLockIfAvailable({ $0 }) { shape = next }
        guard shape != .zero, !buffers.isEmpty, frames > 0 else { return }
        let split = buffers.count == 2
        let channels = Int(buffers[0].mNumberChannels)
        guard (split && channels == 1 && buffers[1].mNumberChannels == 1) ||
              (buffers.count == 1 && (channels == 1 || channels == 2)),
              let a = buffers[0].mData?.assumingMemoryBound(to: Float.self) else { return }
        let b = split ? buffers[1].mData?.assumingMemoryBound(to: Float.self) : nil
        if split && b == nil { return }
        var n = min(frames, Int(buffers[0].mDataByteSize) / (4 * channels))
        if split { n = min(n, Int(buffers[1].mDataByteSize) / 4) }
        let rate = Float(sampleRate)
        let lo: Float = 1 - exp(-754 / rate)
        let mid: Float = 1 - exp(-2513 / rate)
        let hi: Float = 1 - exp(-21991 / rate)
        let release: Float = 1 - exp(-7 / rate)
        for i in 0..<n {
            let j = i * channels
            let l = a[j], r = b?[i] ?? a[j + channels - 1]
            let pair = SIMD2<Float>(l.isFinite ? l : 0, r.isFinite ? r : 0)
            lows += (pair - lows) * lo
            mids += (pair - mids) * mid
            highs += (pair - highs) * hi
            let voice = ((highs.x - mids.x) + (highs.y - mids.y)) * (0.27 * shape.y)
            let side = (pair.x - pair.y) * (0.16 * shape.z)
            var out = pair + lows * (0.65 * shape.x)
            out += SIMD2<Float>(voice + side, voice - side)
            if shape.w > 0 {
                let level = max(abs(out.x), abs(out.y))
                let target = level > 0.18 ? pow(0.18 / level, Float(0.72)) : 1
                nightGain += (target - nightGain) * (target < nightGain ? lo : release)
                out *= nightGain
            }
            a[j] = min(1, max(-1, out.x))
            if let b { b[i] = min(1, max(-1, out.y)) }
            else if channels == 2 { a[j + 1] = min(1, max(-1, out.y)) }
        }
    }
    private static let mastering = OSAllocatedUnfairLock(initialState: false)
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
        updateMixerEffects()
        let d = UserDefaults.standard
        if let id = current?.id, d.object(forKey: "mx.eq." + id) != nil { return }
        let enabled = d.bool(forKey:"mixer.pro")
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


# Keep Radio and Search plain. Apply mist only to the Home and Library roots.
for screen in ['HomeView().id(model.roster.activeID)', 'RadioView()', 'LibraryView()', 'SearchView()']:
    if 'MainTabView(' in (root/phone).read_text(): break
    anchor='                        '+screen+'.routeDestinations()'
    surface='MixerMist().ignoresSafeArea()' if screen.startswith(('HomeView(', 'LibraryView(')) else 'MixerSurface()'
    edit(phone,anchor,'                        '+screen+'.frame(maxWidth: .infinity, maxHeight: .infinity).background { '+surface+' }.routeDestinations()')

# Artwork downloads are shared. A cancelled view task can still get the old result.
artworkView = 'Koda/Images/ArtworkView.swift'
if 'struct ArtworkRequest: Equatable' not in (root/artworkView).read_text():
    edit(artworkView, '''        .task(id: url) {
            guard let url else {''', '''        .task(id: url) {
            guard !Task.isCancelled else { return }
            guard let url else {''')
    edit(artworkView, '''            let loaded = await ImagePipeline.shared.image(url, pixels: pixels)
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }''', '''            image = nil
            let loaded = await ImagePipeline.shared.image(url, pixels: pixels)
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) { image = loaded }''')
    edit(artworkView, '        .task(id: url) {', '        .task(id: ArtworkRequest(url: url, pixels: pixels)) {')
    edit(artworkView, '    private var pixels: Int {', '''    private nonisolated struct ArtworkRequest: Equatable {
        let url: URL?
        let pixels: Int
    }

    private var pixels: Int {''')

# Clear a stale palette when playback moves to a track without usable artwork.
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
    if block.count(row)!=1 or block.count(style)!=1:
        raise ValueError("Missing Liked Songs appearance anchors")
    updated=block.replace(row,row+'''
                    .listRowBackground(source == .liked ? Color.clear : nil)''')
    updated=updated.replace(style,style+'''
        .scrollContentBackground(source == .liked ? .hidden : .automatic)
        .background {
            if source == .liked { MixerFrost().ignoresSafeArea() }
        }''')
    edit(browse,block,updated)

# Loop detection belongs to KodaCore. Keep transport hooks in Player.swift for private state.
analysis = 'KodaCore/Sources/KodaCore/Playback/AutoMix/AutoMixAnalyzer.swift'
part = root/'KodaCore/Sources/KodaCore/Playback/BestPart.swift'
part.write_bytes(Path('Loop/BestPart.swift').read_bytes())
if 'func decode(_ url: URL, limit: TimeInterval?, from start:' not in (root/analysis).read_text():
    edit(analysis, 'func decode(_ url: URL, limit: TimeInterval?)',
         'func decode(_ url: URL, limit: TimeInterval?, from start: TimeInterval = 0)')
    edit(analysis, 'reader.timeRange = CMTimeRange(start: .zero, duration:',
         'reader.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 48_000), duration:')
    edit(analysis, '        while let buffer = output.copyNextSampleBuffer() {',
         '''        while let buffer = output.copyNextSampleBuffer() {
            if Task.isCancelled { reader.cancelReading(); throw CancellationError() }''')

if 'var bestPart: BestPart?' not in (root/player).read_text():
    edit(player, '    public private(set) var current: Song?', '''    public private(set) var current: Song?
    @ObservationIgnored private var mixerRepeats = 0
    public private(set) var bestPart: BestPart?
    public private(set) var findingBestPart = false
    public private(set) var bestPartUnavailable = false
    @ObservationIgnored private var loopTask: Task<Void, Never>?
    @ObservationIgnored private var loopRequest: UUID?
    @ObservationIgnored private var loopSeek: UUID?
    @ObservationIgnored private var loopItem: ObjectIdentifier?
    @ObservationIgnored private var loopOriginalEnd = CMTime.invalid''')
    edit(player, '        didSet { avPlayer.actionAtItemEnd = stopsAtEndOfSong ? .pause : .advance }', '''        didSet {
            if stopsAtEndOfSong { resetBestPart(rearm: true) }
            avPlayer.actionAtItemEnd = stopsAtEndOfSong || bestPart != nil ? .pause : .advance
        }''')
    for method in ('public func stop()', 'private func loadCurrent(at position: TimeInterval, fadeIn: TimeInterval = 0)',
                   'private func detach(_ player: AVQueuePlayer)', 'private func recover(_ id: UUID, at seconds: TimeInterval)'):
        anchor = '    ' + method + ' {'
        edit(player, anchor, anchor + '\n        resetBestPart(rearm: false)')
    for method in ('public func next()', 'public func previous()'):
        anchor = '    ' + method + ' {'
        edit(player, anchor, anchor + '\n        stopBestPartLoop()')
    edit(player, '    public func seek(to seconds: TimeInterval) {', '''    public func seek(to seconds: TimeInterval) {
        guard seconds.isFinite else { return }
        if let part = bestPart, seconds >= part.start, seconds < part.end {
            seekBestPart(to: seconds)
            return
        }
        stopBestPartLoop()''')
    edit(player, '    private func currentItemChanged(_ item: ObjectIdentifier?) {', '''    private func currentItemChanged(_ item: ObjectIdentifier?) {
        if let loopItem, avPlayer.currentItem.map(ObjectIdentifier.init) != loopItem {
            resetBestPart(rearm: false)
        }''')
    edit(player, '    private func armCrossfade() {\n        disarmCrossfade()', '''    private func armCrossfade() {
        disarmCrossfade()
        guard bestPart == nil else { return }''')
    for method in ('crossfade(from id: UUID)', 'startAutoMix(from id: UUID)', 'planAutoMix()'):
        anchor = '    private func ' + method + ' {'
        edit(player, anchor, anchor + '\n        guard bestPart == nil else { return }')
    edit(player, '        if stopsAtEndOfSong {\n            // actionAtItemEnd', '''        if restartBestPart(item) { return }
        if stopsAtEndOfSong {
            // actionAtItemEnd''')

for path, extension in ((player, 'PlayerLoop'), (analysis, 'LoopAnalysis')):
    target = root/path
    start = '// MARK: Mixer ' + extension
    original = target.read_text().partition(start)[0].rstrip()
    target.write_text(original + '\n\n' + start + '\n' + Path('Loop', extension + '.swift').read_text())

if 'BestPartLoopControl()' not in (root/now).read_text():
    edit(now, '            AirPlayButton()', '''            #if os(iOS)
            BestPartLoopControl().frame(maxWidth: .infinity)
            #endif
            AirPlayButton()''')
    edit(now,'                    SongMenuItems(song: song)', '''                    #if os(iOS)
                    Menu("Best Part Loop", systemImage: "repeat") { BestPartLoopOptions() }
                    #endif
                    SongMenuItems(song: song)''')

from Luma import merge
merge.apply(root)

# Mixer iPhone options, widgets and audio controls.
shutil.copyfile("Features/MixerStatus.swift", root/"Shared/MixerStatus.swift")
shutil.copyfile("Features/MixerIslandWidget.swift", root/"KodaWidgets/MixerIslandWidget.swift")
widgets = 'KodaWidgets/KodaWidgets.swift'
if 'MixerIslandWidget()' not in (root/widgets).read_text():
    edit(widgets, '        DownloadActivityWidget()', '        MixerIslandWidget()\n        DownloadActivityWidget()')
pref = 'Koda/Screens/SettingsView.swift'
if 'MixerOptions()' not in (root/pref).read_text():
    edit(pref, '                    Toggle(isOn: $player.autoplay) {', '''                    #if os(iOS)
                    NavigationLink { MixerOptions() } label: {
                        SettingLabel("Mixer", systemImage: "slider.horizontal.3", tint: .indigo)
                    }
                    #endif
                    Toggle(isOn: $player.autoplay) {''')
mini = 'Koda/Player/MiniPlayer.swift'
if 'BestPartLoopOptions()' not in (root/mini).read_text():
    edit(mini, '            .gesture(swipe)', '''            .gesture(swipe)
            #if os(iOS)
            .contextMenu {
                Button("Önceki", systemImage: "backward.fill") { player.previous() }
                Button(player.wantsToPlay ? "Duraklat" : "Oynat", systemImage: "playpause.fill") {
                    player.togglePlayPause(from: "Mixer mini player")
                }
                Button("Sonraki", systemImage: "forward.fill") { player.next() }
                Menu("Best Part Loop", systemImage: "repeat") { BestPartLoopOptions() }
            }
            #endif''')

# Generate two opaque, single-size alternate icon sets using only the Python standard library.
import json, struct, zlib
icons = root/"Luma/MixerIcons.xcassets"
icons.mkdir(exist_ok=True)
meta = {"info":{"author":"xcode","version":1}}
(icons/"Contents.json").write_text(json.dumps(meta))
def chunk(tag, data):
    return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data))
for name, base, glow in [('MixerNight',(6,8,22),(32,68,96)),('MixerCoral',(149,19,75),(255,113,65))]:
    folder=icons/(name+".appiconset")
    folder.mkdir(exist_ok=True)
    rows=bytearray()
    for y in range(1024):
        t=(1023-y)/1023
        bg=bytes(round(a+(b-a)*t) for a,b in zip(base,glow))
        line=bytearray(bg*1024)
        for x,h in [(232,102),(372,251),(512,145),(652,251),(792,102)]:
            delta=max(0,abs(y-512)-h)
            if delta<=48:
                r=int((48**2-delta**2)**0.5)
                line[(x-r)*3:(x+r+1)*3]=bytes([248,250,255])*(2*r+1)
        rows.append(0)
        rows.extend(line)
    png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack(">IIBBBBB",1024,1024,8,2,0,0,0))+chunk(b'IDAT',zlib.compress(rows))+chunk(b'IEND',b'')
    (folder/"Icon.png").write_bytes(png)
    (folder/"Contents.json").write_text(json.dumps(dict(meta,images=[dict(filename="Icon.png",idiom="universal",platform="ios",size="1024x1024")])))
projectfile=root/'Luma.xcodeproj/project.pbxproj'
pbx=projectfile.read_text()
if 'ASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES' not in pbx:
    pbx=pbx.replace('ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;', 'ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon;\n\t\t\t\tASSETCATALOG_COMPILER_ALTERNATE_APPICON_NAMES = "MixerNight MixerCoral";')
    projectfile.write_text(pbx)
