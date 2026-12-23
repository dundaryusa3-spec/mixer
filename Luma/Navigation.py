"""Connect Luma's iPhone app and tab hierarchy to the existing Mixer stores and routes."""
from pathlib import Path


def apply(root: Path) -> None:
    marker = "// Luma: iPhone navigation\n"
    changes = {}

    def patch(name, *operations):
        path = root / "Koda" / name
        source = path.read_text()
        if marker in source:
            return
        for operation in operations:
            old, new = operation(source) if callable(operation) else operation
            if source.count(old) != 1:
                raise ValueError(f"{name}: expected a single occurrence of {old[:80]!r}")
            source = source.replace(old, new, 1)
        changes[path] = source.rstrip() + "\n" + marker

    def phone_tabs(text):
        # Keep the existing video stacks available for deep links; profiles are local on iOS.
        begin = text.index("        return TabView(selection: $model.selectedTab) {")
        end = text.index("        // Each mode opens on its own Home.", begin)
        old = text[begin:end]
        first_video = old.index('                Tab("Home", systemImage: "play.rectangle.fill",')
        after_video = old.rindex("            }\n        }\n")
        video = old[first_video:after_video]
        video = "".join("    " + line for line in video.splitlines(keepends=True))
        return old, """        return Group {
            if model.settings.mode == .music {
                MainTabView(homePath: $homePath, discoverPath: $discoverPath,
                            radioPath: $radioPath, libraryPath: $libraryPath, searchPath: $searchPath)
                    .id(model.roster.activeID)
            } else {
                TabView(selection: $model.selectedTab) {
""" + video + """                }
            }
        }
"""

    # Shared AppIntents indexing and environment injection stay available to both platforms.
    patch("App/KodaApp.swift",
          ("@main\nstruct KodaApp: App {", "#if os(macOS)\n@main\nstruct KodaApp: App {"),
          ("/// Changes when what Siri and Spotlight are told about does.\nprivate struct IntentsIndexKey: Equatable {",
           "#endif\n\n/// Changes when what Siri and Spotlight are told about does.\nstruct IntentsIndexKey: Equatable {"))
    patch("App/AppModel.swift",
          ("    case home, radio, library, search\n", "    case home, discover, radio, library, search\n"),
          ("case .home, .radio, .library, .search: .music", "case .home, .discover, .radio, .library, .search: .music"))
    patch("App/RootView.swift",
          phone_tabs,
          ("    @State private var homePath: [Route] = []",
           "    @State private var homePath: [Route] = []\n    @State private var discoverPath: [Route] = []"),
          ("            case .home: homePath = []",
           "            case .home: homePath = []\n            case .discover: discoverPath = []"),
          ("            homePath = []\n            radioPath = []",
           "            homePath = []\n            discoverPath = []\n            radioPath = []"),
          ("            case .home: homePath.append(route)",
           "            case .home: homePath.append(route)\n            case .discover: discoverPath.append(route)"))
    # MacRootView is also compiled on iOS; its shared AppTab switch must remain exhaustive.
    patch("Mac/MacRootView.swift",
          ("            case .home:\n                musicExpanded = true",
           "            case .home, .discover:\n                musicExpanded = true"))
    patch("App/MacShell.swift",
          ('            Button("Radio") { model.go(to: .radio) }',
           '''            #if os(iOS)
            Button("Discover") { model.go(to: .discover) }
                .keyboardShortcut("d", modifiers: [.command, .option])
            #endif
            Button("Radio") { model.go(to: .radio) }'''))
    for path, source in changes.items():
        path.write_text(source)
