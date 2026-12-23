"""Exercise the integration in isolation against a pristine or prepared iKoda tree."""
import hashlib
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile

repo = Path(__file__).resolve().parents[1]
source = Path(sys.argv[1]).resolve() if len(sys.argv) > 1 else repo / "Source"


def snapshot(base):
    return {p.relative_to(base): hashlib.sha256(p.read_bytes()).digest()
            for p in base.rglob("*") if p.is_file()}


def check():
    with tempfile.TemporaryDirectory(prefix="Mixer iOS ") as tmp:
        stage = Path(tmp)
        root = stage / "Source"
        shutil.copytree(source, root, ignore=shutil.ignore_patterns(".git", "DerivedData", ".build", "build"))
        shutil.copytree(repo / "iOS", stage / "iOS")
        shutil.copytree(repo / "Loop", stage / "Loop")
        cmd = [sys.executable, str(repo / "integrate.py")]
        subprocess.run(cmd, cwd=stage, check=True)
        first = snapshot(root)
        subprocess.run(cmd, cwd=stage, check=True)
        assert snapshot(root) == first, "Patch changed a previously integrated file"

        project = (root / "Koda.xcodeproj/project.pbxproj").read_text()
        assert project.count("PRODUCT_BUNDLE_IDENTIFIER = io.sosy.acestep;") == 2
        assert "SWIFT_OBJC_BRIDGING_HEADER" not in project
        assert "PBXFileSystemSynchronizedRootGroup" in project
        info = plistlib.loads((root / "Koda-Info.plist").read_bytes())
        assert info["CADisableMinimumFrameDurationOnPhone"] and info["UIFileSharingEnabled"]
        assert "audio" in info["UIBackgroundModes"]
        assert info["NSLocalNetworkUsageDescription"].strip()
        assert info["NSAppTransportSecurity"] == {"NSAllowsLocalNetworking": True}
        shared = plistlib.loads((root / "Koda-iOS.entitlements").read_bytes())
        assert "group.io.sosy.acestep" in shared["com.apple.security.application-groups"]

        screens = root / "Koda/Screens"
        for name in ("Home", "Library", "Radio", "Search"):
            code = (screens / (name + "View.swift")).read_text()
            assert code.count('RageMaxButton(section: "' + name + '")') == 1
        for path in (stage / "iOS").glob("*.swift"):
            assert (screens / path.name).read_bytes() == path.read_bytes()
        view = (root / "Koda/App/RootView.swift").read_text()
        assert view.count(".mixerResetTabPaths") == 1
        now_playing = (root / "Koda/Player/NowPlayingView.swift").read_text()
        assert "MixerPlainPlayer()" in now_playing
        assert "MixingCovers(artwork: player.current?.artwork" in now_playing
        assert "animated: nil, isPlaying: false" in now_playing
        assert "private var showsMotionArt: Bool { false }" in now_playing
        assert "MixerCoverLook(" not in now_playing
        artwork = (root / "Koda/Images/ArtworkView.swift").read_text()
        assert "ArtworkRequest(url: url, pixels: pixels)" in artwork
        fetch = artwork.index("let loaded = await ImagePipeline.shared.image(")
        check = artwork.index("guard !Task.isCancelled else { return }", fetch)
        assert fetch < check < artwork.index("image = loaded", fetch)
        player = (root / "KodaCore/Sources/KodaCore/Playback/Player.swift").read_text()
        for token in ("func setMixerGraphicEQ", "func setMixerMastering", "var mixerSpectrum", "func setMixerMorphEQ"):
            assert player.count(token) == 1, token
        assert 'song.id.hasPrefix("mixer-")' in player
        assert "mixerVisualPCM" not in player
        assert now_playing.count("BestPartLoopControl()") == 1
        assert now_playing.count('Menu("Best Part Loop"') == 1
        assert player.count("func startBestPartLoop()") == 1
        assert player.count("guard bestPart == nil else { return }") >= 4
        assert "item.forwardPlaybackEndTime = loopOriginalEnd" in player
        assert "self.loopSeek == ticket" in player
        assert "self.loopRequest == request" in player
        finish = player[player.index("private func itemEnded("):]
        assert finish.index("if restartBestPart(item)") < finish.index("queue.advance(")
        playback = root / "KodaCore/Sources/KodaCore/Playback"
        assert (playback / "BestPart.swift").read_bytes() == (stage / "Loop/BestPart.swift").read_bytes()
        analyzer = (playback / "AutoMix/AutoMixAnalyzer.swift").read_text()
        assert analyzer.count("func bestPart(for stream:") == 1
        assert "from start: TimeInterval = 0" in analyzer
        dsp = (root / "KodaCore/Sources/KodaCore/Playback/AutoMix/TransitionDSP.swift").read_text()
        assert "visualSnapshot" not in dsp and "var spectrum = SIMD3" in dsp
        print("iKoda integration, chat buttons, navigation, player, EQ and repeated patch checks passed.")


if __name__ == "__main__":
    check()
