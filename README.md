# Mixer for iPhone

This Luma iPhone edition uses the Mixer catalog and native playback session. Home, Discover, Radio, Library and Search use local profiles without a sign-in prompt. Luma server sync and Last.fm are disabled. Now Playing uses the cover photo, portrait controls, queue, lyrics and native crossfade. The app keeps the existing bundle identifier, library, widgets, EQ, listening modes and profile chat history. It does not install music synthesis models. Existing recordings remain on disk.

## Best Part Loop

In Now Playing, open **… → Best Part Loop → Find best part** to find and repeat a short highlight. The active time-range button stops the loop. Hold it or open **… → Best Part Loop** to repeat 8, 16 or 32 seconds from the playhead. Near the end, the range is shortened to fit. You can also type “En iyi kısmı tekrarla”, “Buradan tekrarla”, “Döngüyü kapat” or “Loop the best part”.

Analysis uses audio levels, repetition and beat grids. It runs on the device and may fetch an uncached track. Pausing keeps the loop. Changing songs, seeking outside the range or enabling the end-of-song sleep timer clears it. Repeat and shuffle settings stay intact. A network seek can introduce a short gap.

## Lyrics

Open **Lyrics → stacked cards** or **… → Lyrics animation**. The selection is stored locally. Pendolo is the initial clockwork style. The expand icon opens landscape on iPhone. All 19 Folia styles share the original native playhead, lyric corrections and provider timestamps. Clockwork and Scrolling are separate native alternatives. The native clockwork stays available if the embedded renderer fails. Untimed lyrics stay scrollable.

Settings → Lyrics lets you reorder and disable providers. NetEase and AMLL DB use public metadata lookup. QQ Music and KuGou use the BetterLyrics service with individual toggles. AMLL searches all indexed catalogs including Spotify and Apple Music metadata. Direct authenticated Spotify and Apple Music sessions are excluded. Availability varies by song, provider and region.

## Chat

Tap the sparkle on Home, Library, Search or Radio. Write in Turkish or English. Try “Kütüphaneyi aç”, “Beğenilenleri aç”, “Sözleri aç”, “Bası artır”, “Play jazz”, “Open settings”, “What is playing?” or an ordinary question. A clear playback command runs directly. A suggested action from the language model requires a tap. External destinations use HTTPS and open in a compatible app or browser.

The default conversational model is Apple's on-device Foundation Models framework. General answers depend on Apple Intelligence availability and supported languages. Local navigation and playback commands work independently of the language model. To use an existing Ollama server, choose Chat model in the conversation menu. The selected server receives the question and recent conversation. Use a trusted HTTPS connection. Local HTTP is unencrypted. The app has no automatic cloud fallback or arbitrary device control.

## Build

Use Node 24 and npm for a clean source build. Run `bash build.sh --prepare` to retrieve the pinned source and apply the patches, `bash build.sh --test` to check integration, command routing, EQ response and Swift syntax, and `bash build.sh` to produce `Mixer-Luma.ipa` on macOS with Xcode 26. GitHub Actions requires an Intel macOS 26 runner for the IPA. Sign the package for your own device before installing. Reuse your existing signing identity to keep app storage.

In GitHub Actions, `Mixer-Xcode` contains the prepared project in `Source/Luma.xcodeproj` and the build scripts. The separate `Mixer-iPhone` artifact contains the IPA only after Xcode finishes successfully.

Derived from [iKoda by Ivorisnoob](https://github.com/Ivorisnoob/iKoda/tree/44fb8e1415c33fc9e8c1ced36e276ca88e406064) under GPLv3. The pinned upstream source and these patches form the corresponding source. Modified 24 December 2026.


The player uses [Luma Music 1.0.0-rc4](https://github.com/GimGyumin/Luma-Music/tree/5dab2a83525f20e57883a771f27ef7c7390ee442), derived from Cassette by Mathieu Dubart, with modifications by Kyumin. The MPL 2.0 notices are in Luma/Notices.

The embedded lyrics web component uses [Folia by chthollyphile](https://github.com/chthollyphile/folia-major/tree/20381e2ad5faa65f5effd6419c918ab10c8d1761) under AGPLv3. Folia/build.sh fetches the exact source and lockfile, applies the iOS host in Folia/ and bundles the visualizer and its license locally. The build inputs are [available on this branch](https://github.com/dundaryusa3-spec/mixer/tree/ios-mixer-chat). The web component is independent of playback. The native layer sends the current song, artwork, lyric lines, timing and three band levels to the local renderer.
