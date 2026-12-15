//
//  WorkspaceBar.swift
//  Stratum CNC
//
//  The container in the middle of the title bar, like the one in Xcode. Two sections split by
//  a separator: the workspace switcher on the left, and on the right the options of the current
//  workspace (see `ControllerBarOptions`). Each section opens its own popover, without animation
//  (`instantPopover`).
//

import SwiftUI

struct WorkspaceBar<Options: View>: View {

    let workspace: Workspace
    /// Sessions without CAM have a single workspace: the left section only shows it.
    let canSwitch: Bool
    let onSelect: (Workspace) -> Void
    /// The right section of the current workspace. Only asked for when the workspace has options.
    @ViewBuilder let options: () -> Options

    @State private var isShowingWorkspaces = false

    var body: some View {
        HStack(spacing: 0) {
            workspaceSection

            if workspace.hasOptions {
                Divider()
                    .padding(.vertical, 6)

                options()
            }
        }
        .frame(minWidth: workspace.hasOptions ? 400 : nil)
        .frame(height: 30)
    }

    @ViewBuilder
    private var workspaceSection: some View {
        if canSwitch {
            WorkspaceBarSection(isActive: isShowingWorkspaces,
                                help: "Switch workspace",
                                action: {
                                    isShowingWorkspaces.toggle()
                                }) {
                HStack(spacing: 6) {
                    WorkspaceIcon(workspace: workspace, size: 14)
                    Text(workspace.title)
                        .font(.system(size: 13, weight: .medium))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
            }
            .instantPopover(isPresented: $isShowingWorkspaces) {
                WorkspaceList(selected: workspace) { option in
                    onSelect(option)
                    isShowingWorkspaces = false
                }
            }
        } else {
            HStack(spacing: 6) {
                WorkspaceIcon(workspace: workspace, size: 14)
                Text(workspace.title)
                    .font(.system(size: 13, weight: .medium))
            }
            .padding(.horizontal, 12)
        }
    }
}

/// One clickable half of the bar: a plain button with a highlight on hover, and while its
/// popover is open. The popover is attached to the section by its owner.
struct WorkspaceBarSection<Label: View>: View {

    let isActive: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, 12)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background {
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.primary.opacity(highlightOpacity))
                .padding(2)
        }
        .onHover { inside in
            isHovered = inside
        }
        .help(help)
    }

    private var highlightOpacity: Double {
        if isActive {
            return 0.14
        }
        return isHovered ? 0.07 : 0
    }
}

#Preview {
    WorkspaceBar(workspace: .design,
                 canSwitch: true,
                 onSelect: { _ in }) {
        EmptyView()
    }
    .padding()
}
