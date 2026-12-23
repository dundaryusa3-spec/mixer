// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.
// Mixer adaptation of MainTabView and MainTabView+Tabs for local profiles.

#if os(iOS)
import KodaCore
import SwiftUI

struct MainTabView: View {
    @Environment(AppModel.self) private var model
    @Binding var homePath: [Route]
    @Binding var discoverPath: [Route]
    @Binding var radioPath: [Route]
    @Binding var libraryPath: [Route]
    @Binding var searchPath: [Route]
    @State private var mountedTabs: Set<AppTab> = [.home]

    private var tabSelection: Binding<AppTab> {
        Binding(
            get: { model.selectedTab },
            set: { requested in
                guard requested != model.selectedTab else { return }
                mountedTabs.insert(requested)
                model.selectedTab = requested
            }
        )
    }

    var body: some View {
        TabView(selection: tabSelection) {
            Tab("Home", systemImage: "house.fill", value: AppTab.home) {
                NavigationStack(path: $homePath) {
                    HomeView()
                        .id(model.roster.activeID)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { MixerMist().ignoresSafeArea() }
                        .routeDestinations()
                }
            }

            Tab("Discover", systemImage: "square.grid.2x2.fill", value: AppTab.discover) {
                NavigationStack(path: $discoverPath) {
                    mounted(.discover) { DiscoverView() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { MixerSurface() }
                        .routeDestinations()
                }
            }

            Tab("Radio", systemImage: "dot.radiowaves.left.and.right", value: AppTab.radio) {
                NavigationStack(path: $radioPath) {
                    mounted(.radio) { RadioView() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { MixerSurface() }
                        .routeDestinations()
                }
            }

            Tab("Library", systemImage: "music.note.square.stack.fill", value: AppTab.library) {
                NavigationStack(path: $libraryPath) {
                    mounted(.library) { LibraryView() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { MixerMist().ignoresSafeArea() }
                        .routeDestinations()
                }
            }

            Tab("Search", systemImage: "magnifyingglass", value: AppTab.search, role: .search) {
                NavigationStack(path: $searchPath) {
                    mounted(.search) { SearchView() }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background { MixerSurface() }
                        .routeDestinations()
                }
            }
        }
        .onChange(of: model.selectedTab, initial: true) { _, tab in
            mountedTabs.insert(tab)
        }
    }

    // Keep visited views alive when Siri, chat or the player switches tabs.
    @ViewBuilder
    private func mounted<Content: View>(_ tab: AppTab, @ViewBuilder content: () -> Content) -> some View {
        if model.selectedTab == tab || mountedTabs.contains(tab) {
            content().id(model.roster.activeID)
        } else {
            Color.clear
        }
    }
}
#endif
