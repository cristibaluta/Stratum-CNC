//
//  SplashpageViewV2.swift
//  Stratum CNC
//
//  Second layout of the projects page, in the spirit of Xcode's welcome window: the Stratum
//  banner on top, a row of buttons with menus (New Project, Open, Libraries, Controller), then
//  the projects in a scrolling grid or list. The first layout stays in `SplashpageView`;
//  `SplashpageContainer.version` chooses which one the app shows.
//

import SwiftUI
import StratumLink
#if os(macOS)
import AppKit
#endif

struct SplashpageViewV2: View {

    @ObservedObject var appModel: AppModel
    @ObservedObject var projectsStore: ProjectsStore
    @ObservedObject private var discovery = SL.Discovery.shared

    @Environment(\.stOpenSettings) private var openSettings
    @Environment(\.stOpenToolLibrary) private var openToolLibrary
    @Environment(\.stOpenStockLibrary) private var openStockLibrary
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    #endif

    @State private var errorMessage: String?
    /// Filters the projects by name or stock.
    @State private var query = ""
    @State private var sort: ProjectSort = .modified
    @State private var layout: ProjectLayout = .grid

    private let columns = [
        GridItem(.adaptive(minimum: 200, maximum: 280), spacing: 16, alignment: .top)
    ]

    private enum ProjectSort: String, CaseIterable, Identifiable {
        case modified, name

        var id: String { rawValue }

        var title: String {
            switch self {
                case .modified: "Date Modified"
                case .name: "Name"
            }
        }
    }

    private enum ProjectLayout {
        case grid, list
    }

    var body: some View {
        platformBody
            .alert("Couldn't open",
                   isPresented: Binding(get: { errorMessage != nil },
                                        set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(errorMessage ?? "")
            }
            // Listening starts here too: the machines show up in the Controller menu before any project is open
            .onAppear { SL.Discovery.shared.startScanningIfNeeded() }
    }

    @ViewBuilder
    private var platformBody: some View {
        #if os(macOS)
        // No title bar and no toolbar: the banner runs up to the top edge of the window, and the
        // traffic lights and the two buttons below sit on top of it.
        content
            .overlay(alignment: .topTrailing) {
                windowButtons
            }
            .ignoresSafeArea(.container, edges: .top)
            .background(TitleBarHider())
        #else
        NavigationStack {
            content
                .toolbar {
                    ToolbarItem(placement: .primaryAction) {
                        AppearanceToggle(isDarkMode: $appModel.isDarkMode)
                    }
                    ToolbarItem(placement: .primaryAction) {
                        settingsButton
                    }
                }
        }
        #endif
    }

    private var content: some View {
        GeometryReader { geometry in
            VStack(spacing: 0) {
                banner(width: geometry.size.width, windowHeight: geometry.size.height)

                actionRow
                    .padding(.horizontal, 32)
                    .padding(.top, 16)
                    .padding(.bottom, 8)

                projectsHeader
                    .padding(.horizontal, 32)
                    .padding(.top, 20)
                    .padding(.bottom, 10)

                // Only this part scrolls; the banner and the buttons stay put.
                projectsContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.primary.opacity(0.045))
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.stSeparator))
                    .padding(.horizontal, 32)

                footer
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private var settingsButton: some View {
        Button {
            SettingsTab.appearance.select()
            openSettings()
        } label: {
            Label("Settings", systemImage: "gearshape")
        }
        .help("Open Settings")
    }

    #if os(macOS)
    /// Theme and Settings, floating at the top-right of the banner, level with the traffic lights.
    private var windowButtons: some View {
        HStack(spacing: 2) {
            AppearanceToggle(isDarkMode: $appModel.isDarkMode)
            settingsButton
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.large)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.stSeparator))
        .padding(.top, 8)
        .padding(.trailing, 14)
    }
    #endif

    // MARK: - Banner

    /// The whole banner image (3.2:1) is always visible. Its height follows the window, between
    /// 170 and 280 pt, so the projects keep their room; on a wide window the image stays centered
    /// and its left and right edges fade out instead of ending in a hard cut.
    private func banner(width: CGFloat, windowHeight: CGFloat) -> some View {
        let height = min(width / 3.2, max(170, windowHeight * 0.36), 280)

        return Image("StratumBanner")
            .resizable()
            .scaledToFit()
            .frame(height: height)
            .mask(
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .black, location: 0.12),
                                       .init(color: .black, location: 0.88),
                                       .init(color: .clear, location: 1)],
                               startPoint: .leading,
                               endPoint: .trailing)
            )
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .accessibilityLabel("Stratum")
    }

    // MARK: - Action row

    private var actionRow: some View {
        HStack(spacing: 10) {
            newProjectMenu
            openMenu
            librariesMenu
            Spacer()
            controllerMenu
        }
    }

    private var newProjectMenu: some View {
        Menu {
            Button {
                QuickActionUsage.shared.recordClick(.newProject)
                newProject()
            } label: {
                Label("Empty Project", systemImage: "plus")
            }
            Divider()
            Button {
                QuickActionUsage.shared.recordClick(.tryWithoutProject)
                projectsStore.openZombieProject()
            } label: {
                Label("Try Without a Project", systemImage: "arrow.right.circle")
            }
        } label: {
            ActionPill(title: "New Project", systemImage: "plus")
        }
        .pillMenuStyle()
    }

    private var openMenu: some View {
        Menu {
            Button {
                QuickActionUsage.shared.recordClick(.openProjectFolder)
                projectsStore.pick(.projectFolder)
            } label: {
                Label("Project Folder…", systemImage: "folder")
            }
            Button {
                QuickActionUsage.shared.recordClick(.importGCode)
                projectsStore.pick(.gcode)
            } label: {
                Label("G-code File…", systemImage: "chevron.left.forwardslash.chevron.right")
            }
            Divider()
            Menu("Open Recent") {
                OpenRecentMenuContent(history: projectsStore.history) {
                    QuickActionUsage.shared.recordClick(.openRecent)
                    projectsStore.openHistoryEntry($0)
                }
            }
        } label: {
            ActionPill(title: "Open", systemImage: "folder")
        }
        .pillMenuStyle()
    }

    private var librariesMenu: some View {
        Menu {
            Button {
                QuickActionUsage.shared.recordClick(.toolsLibrary)
                openToolLibrary()
            } label: {
                Label("Tools Library", systemImage: "pencil.tip.crop.circle")
            }
            Button {
                QuickActionUsage.shared.recordClick(.stockLibrary)
                openStockLibrary()
            } label: {
                Label("Stock Library", systemImage: "cube")
            }
        } label: {
            ActionPill(title: "Libraries", systemImage: "books.vertical")
        }
        .pillMenuStyle()
    }

    /// Opens the controller, with the machines found on the network listed under it.
    private var controllerMenu: some View {
        Menu {
            Button {
                openController()
            } label: {
                Label("Open Controller", systemImage: "dial.medium")
            }
            Divider()
            if discovery.machines.isEmpty {
                Text(discovery.isScanning ? "Looking for machines…" : "No machines found")
            } else {
                ForEach(discovery.machines) { machine in
                    Button {
                        openController()
                    } label: {
                        Text("\(machine.name) · \(statusText(of: machine))")
                    }
                }
            }
        } label: {
            ActionPill(title: "Controller", systemImage: "dial.medium", tinted: true)
        }
        .pillMenuStyle()
    }

    private func statusText(of machine: SL.MakeraMachine) -> String {
        if machine.isMock {
            return "Simulated"
        }
        return machine.busy ? "Busy" : "Idle"
    }

    // MARK: - Projects

    private var projectsHeader: some View {
        HStack(spacing: 10) {
            Text("Projects")
                .font(.system(size: 13, weight: .semibold))
            Text("\(projectsStore.projects.count)")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)

            Spacer()

            searchField

            Menu {
                Picker("Sort By", selection: $sort) {
                    ForEach(ProjectSort.allCases) { option in
                        Text(option.title).tag(option)
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(sort.title)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                }
                .font(.system(size: 12))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.07)))
            }
            .pillMenuStyle()

            Picker("Layout", selection: $layout) {
                Image(systemName: "square.grid.2x2").tag(ProjectLayout.grid)
                Image(systemName: "list.bullet").tag(ProjectLayout.list)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 76)
        }
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            TextField("Search projects or stock", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(width: 210, height: 28)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.stControlBackground))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.stSeparator))
    }

    @ViewBuilder
    private var projectsContent: some View {
        let visible = visibleProjects

        if projectsStore.projects.isEmpty {
            VStack(spacing: 12) {
                Text("No projects yet")
                    .font(.headline)
                Text("Create one, or open a project folder from disk.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("New Project") {
                        newProject()
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Open Project Folder…") {
                        projectsStore.pick(.projectFolder)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if visible.isEmpty {
            Text("No projects match \"\(query)\".")
                .font(.callout)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            ScrollView {
                switch layout {
                    case .grid:
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(visible) { project in
                                ProjectCardV2(project: project,
                                              previewImage: projectsStore.previewImage(for: project),
                                              stockSummary: projectsStore.stockSummary(for: project),
                                              stockMaterial: projectsStore.stockMaterialType(for: project),
                                              onOpen: { open(project) },
                                              onShowInFinder: { showInFinder(project) },
                                              onHide: { hide(project) },
                                              onMoveToTrash: { moveToTrash(project) })
                                    .onTapGesture { open(project) }
                                    .contextMenu { actions(for: project) }
                            }
                        }
                        // Room for the hover outline and shadow, which the scroll view would clip
                        .padding(16)
                    case .list:
                        LazyVStack(spacing: 2) {
                            ForEach(visible) { project in
                                ProjectRowV2(project: project,
                                             previewImage: projectsStore.previewImage(for: project),
                                             stockSummary: projectsStore.stockSummary(for: project),
                                             stockMaterial: projectsStore.stockMaterialType(for: project),
                                             onOpen: { open(project) },
                                             onShowInFinder: { showInFinder(project) },
                                             onHide: { hide(project) },
                                             onMoveToTrash: { moveToTrash(project) })
                                    .onTapGesture { open(project) }
                                    .contextMenu { actions(for: project) }
                            }
                        }
                        .padding(10)
                }
            }
        }
    }

    private func actions(for project: Project) -> some View {
        ProjectActionsMenu(onOpen: { open(project) },
                           onShowInFinder: { showInFinder(project) },
                           onHide: { hide(project) },
                           onMoveToTrash: { moveToTrash(project) })
    }

    /// Case-insensitive, any order: "alu 100" finds an aluminum project with a 100 mm stock.
    private var filteredProjects: [Project] {
        let words = query.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else {
            return projectsStore.projects
        }
        return projectsStore.projects.filter { project in
            let name = project.name.lowercased()
            if words.allSatisfy({ name.contains($0) }) {
                return true
            }
            // The stock lives in the project's own file, so only read it when the name isn't enough.
            let haystack = (name + " " + (projectsStore.stockSummary(for: project) ?? "")).lowercased()
            return words.allSatisfy { haystack.contains($0) }
        }
    }

    private var visibleProjects: [Project] {
        switch sort {
            case .modified:
                return filteredProjects.sorted { $0.modifiedAt > $1.modifiedAt }
            case .name:
                return filteredProjects.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
    }

    private var footer: some View {
        HStack(spacing: 4) {
            Text("Open-source and work in progress. Some features may not work as expected.")
            Spacer()
            Link("GitHub", destination: URL(string: "https://github.com/cristibaluta/Stratum-CNC")!)
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 32)
        .padding(.vertical, 10)
    }

    // MARK: - Actions

    private func newProject() {
        #if os(macOS)
        openWindow(id: WindowID.newProject)
        #else
        appModel.showingNewProject = true
        #endif
    }

    private func openController() {
        QuickActionUsage.shared.recordClick(.openController)
        projectsStore.openZombieProject(tab: .controller)
    }

    /// Takes the project off the list; its folder stays where it is.
    private func hide(_ project: Project) {
        do {
            try projectsStore.removeFromList(project)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func moveToTrash(_ project: Project) {
        do {
            try projectsStore.moveToTrash(project)
        } catch ProjectError.projectFolderMissing {
            errorMessage = "That project's folder can't be reached."
        } catch {
            errorMessage = "Couldn't move \(project.name) to the Trash: \(error.localizedDescription)"
        }
    }

    private func open(_ project: Project) {
        projectsStore.open(project)
    }

    private func showInFinder(_ project: Project) {
        projectsStore.revealInFinder(project)
    }
}

// MARK: - Buttons

/// The look of a button in the action row: a rounded, softly filled pill with a chevron.
private struct ActionPill: View {

    let title: String
    let systemImage: String
    var tinted = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: systemImage)
                .font(.system(size: 13))
            Text(title)
                .font(.system(size: 13, weight: .medium))
            Image(systemName: "chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .opacity(0.7)
        }
        .foregroundStyle(tinted ? Color.accentColor : Color.primary)
        .padding(.horizontal, 14)
        .frame(height: 36)
        .background {
            RoundedRectangle(cornerRadius: 10)
                .fill(tinted ? Color.accentColor.opacity(0.14) : Color.primary.opacity(0.07))
        }
        .overlay {
            if tinted {
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.accentColor.opacity(0.3))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10))
    }
}

extension View {

    /// A menu that draws its own label (background, chevron) instead of the system button frame
    /// and arrow. `.borderlessButton` reduces a custom label to its bare content on macOS.
    func pillMenuStyle() -> some View {
        #if os(macOS)
        self.menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        #else
        self.menuIndicator(.hidden)
            .fixedSize()
        #endif
    }
}

#if os(macOS)
/// Hides the title bar of the window it sits in: no title, a transparent bar, and the content
/// runs up to the top edge. The traffic lights stay, drawn over the content. Used by the v2
/// splash only, so the v1 splash keeps its title bar and toolbar.
private struct TitleBarHider: NSViewRepresentable {

    func makeNSView(context: Context) -> NSView {
        Probe()
    }

    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class Probe: NSView {

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else {
                return
            }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            // Nothing draws a title bar to drag by any more, so the banner can be dragged instead
            window.isMovableByWindowBackground = true
        }
    }
}
#endif
