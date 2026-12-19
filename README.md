# Mixer 1.1 • iPhone

This iOS 26+ adaptation uses the Home, Library, Search and Editorial player designs from [Koda 5.4](https://github.com/Ivorisnoob/Koda), with its original icon.svg and GPLv3 license in koda/. Changed December 19, 2026. Android Compose screens were reimplemented in HTML, CSS and JavaScript for the Mixer WebKit host. Local creation replaces streaming. No accounts, training, remote services or external UI dependencies are included.

Sign the unsigned Mixer.ipa using your own iOS credentials. Keep the app open during the initial 3.8 GB model download. Tap + to describe music, optionally supply lyrics, select 1–120 seconds and choose MP3 or WAV. Generated files appear in Files under Mixer/Music. Deleting a track removes its audio. Keep the existing installation and signing identity for upgrades.

Build with bash build.sh using Xcode 26 on macOS and CMake. The Intel macOS 26 workflow produces arm64 output. The build fetches pinned versions of [acestep.cpp](https://github.com/ServeurpersoCom/acestep.cpp) and its GGML fork. [GGUF weights](https://huggingface.co/Serveurperso/ACE-Step-1.5-GGUF) download separately. See upstream licenses. Mixer UI changes are distributed under GPLv3. Large models can exhaust device memory.
