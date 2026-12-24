// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.
// Mixer edition using the installed profile, playback and Shortcuts stores.

#if os(iOS)
import AppIntents
import KodaCore
import SwiftUI
import UIKit

@main
struct LumaApp: App {
    @UIApplicationDelegateAdaptor(KodaAppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase
    @State private var container: AppModel

    init() {
        let defaults = UserDefaults.standard
        if defaults.bool(forKey: "mixer.rage") || defaults.bool(forKey: "mixer.rage.max") {
            defaults.set(true, forKey: "mixer.pro")
        }
        defaults.removeObject(forKey: "mixer.rage")
        defaults.removeObject(forKey: "mixer.rage.max")
        if !FoliaAnimations.modes.contains(defaults.string(forKey: "luma.lyrics.animation") ?? "") {
            defaults.set("pendolo", forKey: "luma.lyrics.animation")
        }
        let model = AppModel()
        _container = State(initialValue: model)
        // Siri can start the process before the first scene appears.
        AppDependencyManager.shared.add(dependency: model)
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .accessibilityIdentifier("luma.content")
                .appEnvironment(container)
                .modifier(MixerSession(player: container.player))
                .preferredColorScheme(container.settings.theme.colorScheme)
                .task(id: IntentsIndexKey(container.library)) {
                    IntentsIndex.update(container)
                }
        }
        .commands { KodaCommands(model: container) }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase != .active { container.saveState() }
        }
    }
}
#endif
