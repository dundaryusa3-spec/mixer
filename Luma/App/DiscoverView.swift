// Luma — Music client for Subsonic/OpenSubsonic servers
// Copyright (C) 2026 Mathieu Dubart
// Licensed under the Mozilla Public License 2.0.
// See LICENSE file in the project root for full license information.
// Mixer edition powered by the shared music catalog and local listening history.

#if os(iOS)
import Foundation
import KodaCore
import SwiftUI

struct DiscoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @State private var state: LoadState<ShelfPage> = .loading
    @State private var request: UUID?
    @State private var refreshError: String?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 32) {
                if !model.home.latestReleases.isEmpty {
                    ItemShelf(shelf: HomeModel.latestShelf(model.home.latestReleases)) {
                        player.startRadio(from: $0)
                    }
                }
                if let refreshError {
                    Label(refreshError, systemImage: "exclamationmark.triangle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 20)
                }
                AsyncContent(state: state, retry: loadPage) { page in
                    if page.moods.isEmpty && page.shelves.isEmpty {
                        ContentUnavailableView("No new music", systemImage: "music.note",
                                               description: Text("Pull down to refresh."))
                    }
                    if !page.moods.isEmpty { moods(page.moods) }
                    ForEach(page.shelves) { shelf in
                        ItemShelf(shelf: shelf) { player.startRadio(from: $0) }
                    }
                }
                replaySection
            }
            .padding(.vertical, 16)
        }
        .navigationTitle("New Music")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { MixerAIButton(section: "Discover") }
            ToolbarItem(placement: .topBarTrailing) {
                ProfileToolbarButton { model.isProfilePresented = true }
            }
        }
        .task { if state.value == nil { await loadPage() } }
        .refreshable {
            await model.music.clearPageCache()
            await loadPage()
        }
    }

    private func moods(_ items: [Mood]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Moods & genres")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                ForEach(items) { mood in
                    NavigationLink(value: Route.mood(mood)) { MoodTile(mood: mood) }
                        .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private var replaySection: some View {
        NavigationLink(value: Route.stats) {
            HStack(spacing: 14) {
                Image(systemName: "chart.bar.fill")
                    .font(.title2)
                    .foregroundStyle(.tint)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Replay").font(.headline)
                    Text("Today · \(Duration.seconds(library.listening(on: Date())).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated)))")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(.secondary)
            }
            .padding(16)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
    }

    private func loadPage() async {
        let token = UUID()
        request = token
        refreshError = nil
        if state.value == nil { state = .loading }
        do {
            var page = try await model.music.explore()
            guard !Task.isCancelled, request == token else { return }
            var seenMoods = Set<String>()
            page.moods = page.moods.filter { $0.browseId != "FEmusic_home" && seenMoods.insert($0.id).inserted }
            var seenShelves = Set<String>()
            let hidden = library.notInterested
            page.shelves = page.shelves.compactMap { original in
                var shelf = original
                var seen = Set<String>()
                shelf.items = original.items.filter { item in
                    if case .song(let song) = item, hidden.hides(song) { return false }
                    return seen.insert(item.id).inserted
                }
                return !shelf.items.isEmpty && seenShelves.insert(shelf.id).inserted ? shelf : nil
            }
            state = .loaded(page)
        } catch {
            guard !Task.isCancelled, request == token else { return }
            if state.value == nil { state = .failed(error.friendlyMessage) }
            else { refreshError = error.friendlyMessage }
        }
    }
}
#endif
