# Mixer • ACE-Step on iPhone

Experimental on-device iOS 26+ port. The iOS source and build workflow are on the [ace-step-ios branch](https://github.com/dundaryusa3-spec/mixer/tree/ace-step-ios). The original [fspecii/ace-step-ui](https://github.com/fspecii/ace-step-ui) revision a1fdf91829ec6f7b98844f80e323529cd155dbf2 is fetched unchanged during the build. The iPhone host replaces the desktop server for supported operations.

Run the **iPhone IPA** workflow on ace-step-ios. Download the artifact, extract the unsigned IPA and sign it with your own iOS credentials. On first launch accept the 3.80 GB model download. Leave the app in the foreground. Try a 30-second instrumental before longer tracks. Generated MP3/WAV files appear under Music in the app's Files folder.

Supported scope: text-to-music, supplied lyrics, optional LM planning, one track per job (1–120 seconds), local playback, likes and deletion. Desktop features including training, reference audio, cover, remote accounts, online artwork and social tools are not connected. Some advanced controls are ignored. The original UI still displays these controls. No performance or memory guarantees on iOS. Large models can exhaust device memory.

Dependencies: [acestep.cpp](https://github.com/ServeurpersoCom/acestep.cpp), its GGML fork and [GGUF weights](https://huggingface.co/Serveurperso/ACE-Step-1.5-GGUF). See upstream licenses. Models are downloaded separately. Run bash build.sh on macOS with Xcode, Node 22 and CMake. On Linux after fetching dependencies use cmake -B build, cmake --build build and ./build/check for the native input checks.
