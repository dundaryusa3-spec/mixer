# Mixer Touch Studio • iOS 26

Open the waveform control on Home. The original iKoda player remains available in Library. First launch needs Wi-Fi and free space for the model set you choose. Tap Download models and wait for verification. Enter a prompt and tap Generate. Open Pro tools to set the duration, lyrics, reference, LoRA and seed.

| Surface | What to try |
|---|---|
| Shape | Fill A and B for a two-prompt generation. X sets the blend and Y changes it over the track. Choose Latest and Loop to hear the result. While monitoring, the pad changes timbre and stereo width. |
| Edit | Pinch to zoom, drag a region, choose the band and describe the replacement. Repaint creates a new version and leaves the original file untouched. |
| Lyrics | Type lyrics, choose 1/8 or 1/16, drag syllables, change stress and render the beat guide. Mix with a source to combine voice and timing. |
| Voice | Record a guide up to 60 seconds. Export the take as WAV, MIDI or a JSON contour. Produce from guide uses the WAV in cover mode. |
| Mix | Separate an imported track. Tap Loop, rotate level, pan and echo controls, then change pitch and formant in semitones. Apply reprocesses the original vocal. Export individual files using their share controls. |

## Rage and Morph

Standard uses Turbo. Pro defaults to 50 steps. Rage selects SFT (Base for stem tasks), 100 diffusion steps, DPM3M, 1.7B planning for song generation and a 32-bit floating point WAV. A longer render uses more power and can increase heat. More steps do not guarantee a better result. Start with a short take.

- Liked Songs uses the active profile, preferring a local copy. If a track needs a download, the app needs an accessible, decodable source. Choose Find drop for a 15-second preview or choose up to 90 seconds for editing. Drop detection estimates a sustained rise in energy and bass.
- Shape controls tone and style blending. Finger speed sets Z drive and two-finger spacing controls stereo width. Record, replay, scrub or clear a take. Export motion WAV applies the full-resolution lane and mixer strip settings to the source. For AI synthesis, up to 301 points control the A/B latent mix at 25 Hz and Z/width shape decoded audio. Short takes hold their final point.
- AI maps six controls to prompt descriptions and sampling parameters. Look changes the app palette, glass, cover lighting and animation. Beat uses a tempo clock, separate from the audio callback. Rage overrides the palette with a red-black theme.
- Save scene stores controls, A/B text, generation settings, seed, motion and mix levels locally. Tap the name to recall it or use DNA A and B to combine saved style prompts. These are prompt and seed presets. They contain no singer identity model or audio files. Long-press to delete.

## Runtime and signal flow

```mermaid
flowchart TD
  A["SwiftUI and Observation"] --> B["Transport actor"]
  A --> C["ACE-Step and GGML Metal"]
  A --> D["Core ML separator"]
  C --> E["Local PCM files"]
  D --> E
  E --> B
  B --> F["SPSC stereo groups"]
  F --> G["RemoteIO C++ render"]
  G --> H["Stereo output"]
  G --> I["Analysis SPSC"]
  I --> J["vDSP FFT worker"]
  J --> K["Metal pressure and history"]
  K --> L["MTKView"]
```

- Each transport start allocates its own device. A producer sends four stereo pairs under one cursor to a 16,384-frame ring. The render callback reads published frames, updates smoothed controls, fills missing frames with silence and sends meter data to a separate queue. Telemetry can drop while audio continues. Disk, model inference, FFT and Swift object management run outside the output callback.
- Audio playback uses 48 kHz float stereo. The preferred 128-frame I/O period is 2.67 ms at 48 kHz. Actual hardware timing and end-to-end latency require measurement. The 2,048-point periodic Hann window advances 256 samples. Each bin spans 23.4375 Hz at 48 kHz. The pad tracks 20–60 Hz, 200–3,000 Hz and 6–19 kHz and requests up to 120 Hz. GPU work includes a damped wave simulation, spectral history, glass shading and particles.
- Two aligned diffusion outputs use a shared seed and frame grid. For normalized time u, the second output has weight x + min(x,1−x)(2y−1)(2u−1). The VAE decodes the blended output once. Moving the pad during monitoring changes local DSP. A new generation is required to hear a new latent blend.
- A sixteenth lasts 15/BPM seconds. Turkish and English syllable rules are heuristic. Stress-weighted guide pulses, a microphone guide and tempo are audio conditions. The model can deviate from the guide. They do not impose hard phoneme constraints.
- [HTDemucs FP16](https://huggingface.co/dexxdean/htdemucs-coreml/tree/8b4d48132d579d5aa53fb0569de605c64318a2af) downloads separately, about 233 MB. Core ML selects CPU, GPU or Neural Engine. Inference uses 10-second windows at 44.1 kHz with 2 seconds of overlap. Invalid output triggers a CPU/GPU retry. Separation and phase-vocoder processing run as offline jobs. Monitoring, separation and surgical edits accept short clips up to 90 seconds.
- Repaint takes up to two seconds of context on each side. Stereo STFT uses a 2,048-sample Hann window with hop 256 and squared-window overlap correction 8H/(3N). Only the selected interval is replaced. A 48 kHz float WAV holds the result. Untouched samples are compared in decoded PCM space.

Run bash build.sh on Intel macOS 26 with Xcode 26 and CMake. The IPA is ad hoc signed for packaging. Re-sign it for installation. The release source archive includes the merged Xcode tree plus the pinned engine and GGML sources. The GitHub branch stores the integration files and retrieves those same revisions in build.sh. To invalidate a local build cache after engine changes remove libMixer.a. The tests under Tests cover concurrent queue order, render boundaries, four-track timing, vDSP and spectral stitching. A physical iPhone is required to measure frame rate, haptics, memory pressure and inference speed.

## Source and attribution

This version uses the original SwiftUI Xcode project from [Ivorisnoob/iKoda](https://github.com/Ivorisnoob/iKoda/tree/44fb8e1415c33fc9e8c1ced36e276ca88e406064), GPLv3, corresponding to the provided 0.4 archive. Modified 19 December 2026. See LICENSE. The source archive includes the edited Source directory. GitHub builds retrieve that exact upstream commit, then apply integrate.py and MixerStudio.swift. No WebView UI or Android port.

Open Home → waveform to install the four model files (3.80 GB) and create music. Keep the app in the foreground. Library → waveform opens My creations. Tap a track to use the original player. Swipe for sharing or deletion. Audio is in Documents/Music. Device storage is shared across in-app profiles. Only local generation works offline without a network. The original streaming services still use the internet. The video mode switches and original updater are removed. Preserve the signing identity and app container when upgrading. Prior files can be recovered by filename, but not the former WebView metadata.

Build with bash build.sh on macOS 26 with Xcode 26 and CMake. The build links pinned [acestep.cpp](https://github.com/ServeurpersoCom/acestep.cpp) and GGML code. GGUF model metadata in models.json refers to Serveurperso/ACE-Step-1.5-GGUF on Hugging Face. Check upstream licenses. The output requires signing for your device.

Studio includes AI Remix, Cover, Repaint, stem creation/extraction/completion, an audio editor, reference and source file import, LoRA inference, templates, AI Enhance, Format, batch variations, reusable settings, cancellation, local covers and advanced generation controls. The default configuration uses Turbo and 0.6B planning. Pro selects 1.7B Q8 planning with SFT Q6 (Base Q6 for stem tasks), 50 steps, DPM3M and 24-bit WAV. With no weights installed the Pro set is about 5.07 GB. An existing Turbo setup needs about 3.95 GB of additional storage. Changes to models are downloaded only on request. The generation duration selector permits 1–300 seconds, subject to device memory. Try short clips first.

For the optional desktop toolset, enter the address of your own [ACE-Step UI](https://github.com/fspecii/ace-step-ui) server in Studio. This opens the server in an in-app browser. Its library is separate. Server-side training, AudioMass and video generation require that server and its prerequisites. Mixer never starts a server on your behalf.
