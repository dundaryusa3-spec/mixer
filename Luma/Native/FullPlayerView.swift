// Luma — portrait player adapted to the Mixer playback session.
// Copyright (C) 2026 Mathieu Dubart. Luma modifications Copyright (C) 2026 Kyumin.
// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// See Luma/Notices/Luma-LICENSE.txt.

import KodaCore
import SwiftUI
import UIKit

struct FullPlayerView: View {
    @Environment(AppModel.self) private var app
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("luma.immersiveArtwork") private var immersive = true
    @AppStorage("luma.lyrics.animation") private var animation = "pendolo"
    private var clockwork: Bool { true }
    @Binding var panel: NowPlayingView.Panel
    let close: () -> Void
    @AppStorage("mx.glass") private var glass = true
    @AppStorage("mx.hide") private var autoHide = false
    @AppStorage("mx.oled") private var oled = false
    @AppStorage("mx.save") private var saving = false
    @AppStorage("mx.length") private var length = 16
    @State private var mirror = false
    @State private var chorusMap = false
    @State private var showingOptions = false
    @State private var lastTouch = Date()
    @State private var hidden = false
    @State private var hasMotion = false
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var showEQ = false
    @State private var focusLyrics = false

    private var surface: PlayerSurface {
        switch panel {
        case .artwork: .player
        case .lyrics: .lyrics
        case .queue: .queue
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let top = proxy.safeAreaInsets.top
            let bottom = proxy.safeAreaInsets.bottom
            let size = CGSize(width: proxy.size.width, height: proxy.size.height + top + bottom)
            let layout = ImmersivePlayerMetrics(size: size, topInset: top, bottomInset: bottom)
            ZStack {
                if oled { Color.black.ignoresSafeArea() }
                else {
                    PlayerBackdrop()
                        .frame(width: size.width, height: size.height)
                        .overlay { FoliaPlayerScene() }
                        .allowsHitTesting(false)
                }
                movingArtwork(layout)
                if focusLyrics && surface == .lyrics {
                    LyricsPanel()
                        .padding(.horizontal, clockwork ? 0 : 24)
                        .onAppear { Orientation.allow(.allButUpsideDown, prefer: .landscapeRight) }
                        .onDisappear { Orientation.allow(.portrait, prefer: .portrait) }
                        .overlay(alignment: .topLeading) { FoliaStyleMenu(compact: true).padding(.top, top).padding(.leading, 44) }
                        .overlay(alignment: .topTrailing) { expandButton.padding(.top, top).padding(.trailing, 44) }
                } else {
                    controls(layout).opacity(hidden ? 0 : 1).allowsHitTesting(!hidden)
                    chrome(layout).opacity(hidden ? 0 : 1).allowsHitTesting(!hidden)
                    if hidden {
                        Color.clear.contentShape(Rectangle()).onTapGesture { hidden = false; lastTouch = Date() }
                    }
                }
            }
            .frame(width: size.width, height: size.height)
            .background(.black)
            .offset(y: -top)
            .foregroundStyle(.white)
            .tint(.white)
            .environment(\.colorScheme, .dark)
            .onChange(of: panel) { _, _ in focusLyrics = false; hidden = false; lastTouch = Date(); MixerChoice.touch() }
            .simultaneousGesture(DragGesture(minimumDistance: 0).onChanged { _ in
                if autoHide { lastTouch = Date() }
            })
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: hidden)
            .task(id: "\(lastTouch.timeIntervalSince1970)-\(autoHide)-\(voiceOver)-\(player.wantsToPlay)-\(showingOptions)-\(showEQ)") {
                hidden = false
                guard autoHide, !voiceOver, surface == .player, player.wantsToPlay, !showingOptions, !showEQ else { return }
                do { try await Task.sleep(for: .seconds(4)) } catch { return }
                if !Task.isCancelled { hidden = true }
            }
        }
        .fullScreenCover(isPresented: $mirror) { MixerMirror().appEnvironment(app) }
        .sheet(isPresented: $chorusMap) { MixerChorusMap().appEnvironment(app) }
        .sheet(isPresented: $showingOptions) {
            NavigationStack { MixerOptions() }.appEnvironment(app)
        }
        .sheet(isPresented: $showEQ) { MixerEQPanel().appEnvironment(app) }
        .sensoryFeedback(.selection, trigger: surface)
    }

    private func movingArtwork(_ layout: ImmersivePlayerMetrics) -> some View {
        let full = immersive && layout.size.width <= layout.size.height * 0.58
        var rect = layout.coverFrame(for: surface, immersive: full, playing: player.wantsToPlay)
        if surface == .player && full { rect.origin.y = layout.size.height * 0.08 }
        return LumaPlayerArtwork(artwork: player.current?.artwork, playing: player.wantsToPlay,
                                 expanded: surface == .player && full)
            .overlay {
                if surface == .player && !saving && !reduceMotion && app.settings.animatedArt != .off {
                    FullScreenMotionArt(song: player.current, isPlaying: player.wantsToPlay) { hasMotion = $0 }
                        .opacity(hasMotion ? 1 : 0)
                        .id(player.current?.id)
                }
            }
            .frame(width: rect.width, height: rect.height)
            .clipped()
            .clipShape(.rect(cornerRadius: surface == .player && full ? 0 : 10, style: .continuous))
            .position(x: rect.midX, y: rect.midY)
            .opacity(focusLyrics ? 0 : 1)
            .allowsHitTesting(false)
            .animation(reduceMotion ? nil : PortraitPlayerSurfaceMotion.artwork(toward: surface), value: surface)
            .animation(reduceMotion ? nil : .smooth(duration: 0.36), value: immersive)
            .animation(reduceMotion ? nil : .smooth(duration: 0.28), value: player.wantsToPlay)
    }

    private func controls(_ metrics: ImmersivePlayerMetrics) -> some View {
        ImmersivePlayerControlsLayout(topInset: metrics.topInset, bottomInset: metrics.bottomInset,
                                      panelBottomSpacing: surface == .queue ? 0 : LumaSpacing.l,
                                      panelTopLift: ImmersivePlayerMetrics.panelLift(for: surface)) {
            trackRow(compact: false)
                .opacity(surface == .player ? 1 : 0)
                .accessibilityHidden(surface != .player)
                .allowsHitTesting(surface == .player)
            MixerTimeline()
            LumaTransportRow().modifier(MixerGlass(active: glass))
            LumaVolumeRow()
            footer
            ZStack {
                if surface != .player {
                    VStack(spacing: 10) {
                        HStack(spacing: 14) {
                            Button { panel = .artwork } label: {
                                Color.clear.frame(width: 72, height: 72).contentShape(.rect)
                            }.buttonStyle(.plain).accessibilityLabel("Show artwork")
                            trackRow(compact: true)
                        }
                        .padding(.leading, LumaSpacing.xxxl)
                        .padding(.trailing, 18)
                        if surface == .lyrics {
                            LyricsPanel()
                                .padding(.horizontal, clockwork ? 0 : 24)
                                .overlay(alignment: .topLeading) { FoliaStyleMenu(compact: true).padding(.leading, 8) }
                                .overlay(alignment: .topTrailing) { expandButton.padding(.trailing, 8) }
                        } else {
                            QueuePanel().padding(.horizontal, 24)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(surface != .player)
        }
        .animation(reduceMotion ? nil : PortraitPlayerSurfaceMotion.header, value: surface)
    }

    private func chrome(_ metrics: ImmersivePlayerMetrics) -> some View {
        VStack(spacing: 0) {
            ZStack(alignment: .top) {
                PlayerDismissHandle(contentColor: .white, action: close)
                    .simultaneousGesture(DragGesture().onEnded { if $0.translation.height > 30 { close() } })
                HStack {
                    if app.sleepTimer.isActive { SleepTimerPill() }
                    Spacer()
                    if player.bestPart != nil || player.findingBestPart || player.bestPartUnavailable {
                        BestPartLoopControl().background(.thinMaterial, in: Capsule())
                    }
                }
                .padding(.horizontal, 12)
            }
            .padding(.top, metrics.topInset + 3)
            if case .failed(let message) = player.phase {
                FailureBanner(message: message) { player.resume() }
                    .padding(.horizontal, 20)
                    .background(.thinMaterial, in: .rect(cornerRadius: 18))
            } else if surface == .player {
                Color.clear
                    .frame(height: max(0, metrics.infoTop - metrics.topInset - 60))
                    .contentShape(.rect)
                    .onTapGesture { panel = .lyrics }
                    .gesture(DragGesture(minimumDistance: 24).onEnded { gesture in
                        let d = gesture.translation
                        if abs(d.width) > max(abs(d.height), 50) {
                            if d.width < 0 { player.next() } else { player.previous() }
                        } else if d.height > 70 { close() }
                        else if d.height < -70 { panel = .queue }
                    })
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
        }
    }

    private var expandButton: some View {
        Button {
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.28)) { focusLyrics.toggle() }
        } label: {
            Image(systemName: focusLyrics ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                .font(.system(size: 14, weight: .semibold))
                .frame(width: 44, height: 44)
                .contentShape(.circle)
        }.buttonStyle(.plain).accessibilityLabel(focusLyrics ? "Show player controls" : "Full screen lyrics")
    }

    private func trackRow(compact: Bool) -> some View {
        HStack(spacing: 2) {
            VStack(alignment: .leading, spacing: 2) {
                MarqueeText(text: player.current?.title ?? "", font: .system(size: compact ? 17 : 20, weight: .semibold))
                ArtistLinks(line: player.current?.artistLine ?? "", artists: player.current?.artists ?? [],
                            open: { app.open(.artist($0)) }) {
                    MarqueeText(text: player.current?.artistLine ?? "", font: .system(size: compact ? 16 : 20))
                        .foregroundStyle(ImmersivePlayerInk.artist)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let song = player.current {
                let liked = library.isLiked(song)
                Button { library.toggleLike(song) } label: {
                    Image(systemName: liked ? "star.fill" : "star")
                        .font(.system(size: ImmersivePlayerMetrics.favoriteGlyph, weight: .medium))
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(liked ? "Remove from Liked Songs" : "Add to Liked Songs")
                .onChange(of: liked) { _, _ in MixerChoice.touch() }
                Menu {
                    Button("Ekran Yansıtma", systemImage: "rectangle.on.rectangle") { mirror = true }
                    Button("Nakarat haritası", systemImage: "waveform.path") { chorusMap = true }
                    Button("Mixer ayarları", systemImage: "gearshape") { showingOptions = true }
                    Menu("Best Part Loop", systemImage: "repeat") {
                        Button("Buradan \(length) sn") { _ = player.loopFromHere(length: Double(length)) }
                            .disabled(!player.canLoopBestPart)
                        BestPartLoopOptions()
                    }
                    Button("Equalizer", systemImage: "slider.horizontal.3") { showEQ = true }
                    SleepTimerMenu()
                    Menu("Player appearance", systemImage: "photo") {
                        Toggle("Immersive artwork", isOn: $immersive)
                    }
                    FoliaStyleMenu()
                    if panel == .lyrics { LyricsTimingMenu(songId: song.id) }
                    SongMenuItems(song: song)
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 22, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("More")
            }
        }
        .frame(height: 48)
    }

    private var footer: some View {
        HStack(spacing: 0) {
            footerButton(.lyrics, destination: .lyrics)
            AirPlayButton().frame(width: 52, height: 44).frame(maxWidth: .infinity)
            footerButton(.queue, destination: .queue)
        }
    }

    private func footerButton(_ kind: PlayerPanelButton<Image>.Panel, destination: NowPlayingView.Panel) -> some View {
        let selected = panel == destination
        return PlayerPanelButton<Image>(panel: kind, isSelected: selected, action: {
            panel = selected ? .artwork : destination
        }, glyph: { Image(systemName: $0) })
        .font(.system(size: ImmersivePlayerMetrics.footerGlyph, weight: .medium))
        .tint(selected ? .black : .white)
        .foregroundStyle(selected ? Color.black : .white)
        .frame(width: 44, height: 44)
        .background { Circle().fill(.white.opacity(selected ? 0.86 : 0)).frame(width: 38, height: 38) }
        .frame(maxWidth: .infinity)
    }
}

private struct MixerGlass: ViewModifier {
    let active: Bool
    func body(content: Content) -> some View {
        if active {
            content.glassEffect(.regular, in: Capsule())
        } else { content }
    }
}
