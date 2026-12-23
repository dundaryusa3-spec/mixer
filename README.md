# Mixer for iPhone

This branch contains the iOS player and its chat assistant. Now Playing displays the track's cover photo, with the native crossfade and a neutral blurred background. The app keeps the existing bundle identifier, library, widgets, EQ, listening modes and profile chat history. It does not install music synthesis models. Existing recordings remain on disk.

## Best Part Loop

In Now Playing, tap **Best Part** beside Lyrics to find and repeat a short highlight. Tap again to stop. Hold the control or open **… → Best Part Loop** to repeat 8, 16 or 32 seconds from the playhead. Near the end, the range is shortened to fit. You can also type “En iyi kısmı tekrarla”, “Buradan tekrarla”, “Döngüyü kapat” or “Loop the best part”.

Analysis uses audio levels, repetition and beat grids. It runs on the device and may fetch an uncached track. Pausing keeps the loop. Changing songs, seeking outside the range or enabling the end-of-song sleep timer clears it. Repeat and shuffle settings stay intact. A network seek can introduce a short gap.

## Chat

Tap the sparkle on Home, Library, Search or Radio. Write in Turkish or English. Try “Kütüphaneyi aç”, “Beğenilenleri aç”, “Sözleri aç”, “Bası artır”, “Play jazz”, “Open settings”, “What is playing?” or an ordinary question. A clear playback command runs directly. A suggested action from the language model requires a tap. External destinations use HTTPS and open in a compatible app or browser.

The default conversational model is Apple's on-device Foundation Models framework. General answers depend on Apple Intelligence availability and supported languages. Local navigation and playback commands work independently of the language model. To use an existing Ollama server, choose Chat model in the conversation menu. The selected server receives the question and recent conversation. Use a trusted HTTPS connection. Local HTTP is unencrypted. The app has no automatic cloud fallback or arbitrary device control.

## Build

Run `bash build.sh --prepare` to retrieve the pinned source and apply the patches, `bash build.sh --test` to check integration, command routing, EQ response and Swift syntax, and `bash build.sh` to produce `Mixer-iKoda.ipa` on macOS with Xcode 26. GitHub Actions requires an Intel macOS 26 runner for the IPA. Sign the package for your own device before installing. Reuse your existing signing identity to keep app storage.

In GitHub Actions, `Mixer-Xcode` contains the prepared project in `Source/Koda.xcodeproj` and the build scripts. The separate `Mixer-iPhone` artifact contains the IPA only after Xcode finishes successfully.

Derived from [iKoda by Ivorisnoob](https://github.com/Ivorisnoob/iKoda/tree/44fb8e1415c33fc9e8c1ced36e276ca88e406064) under GPLv3. The pinned upstream source and these patches form the corresponding source. Modified 23 December 2026.
