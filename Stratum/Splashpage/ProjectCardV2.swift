//
//  ProjectCardV2.swift
//  Stratum CNC
//
//  Project card and row for the v2 splash page. Every card has the same height, a quiet
//  placeholder when there is no preview, a relative date, and a "..." menu on hover.
//  The v1 `ProjectCard` is left as it was.
//

import SwiftUI

/// The actions of a project, shared by the "..." button and the context menu.
struct ProjectActionsMenu: View {

    let onOpen: () -> Void
    let onShowInFinder: () -> Void
    let onDeletePreview: () -> Void
    let onHide: () -> Void
    let onMoveToTrash: () -> Void

    var body: some View {
        Button("Open", action: onOpen)
        Button("Show in Finder", action: onShowInFinder)
        Button("Delete Preview", action: onDeletePreview)
        Divider()
        Button("Hide", action: onHide)
        Button("Move to Trash", role: .destructive, action: onMoveToTrash)
    }
}

private func projectDateText(_ date: Date) -> String {
    let calendar = Calendar.current
    if calendar.isDateInToday(date) {
        return "Today, " + date.formatted(date: .omitted, time: .shortened)
    }
    if calendar.isDateInYesterday(date) {
        return "Yesterday"
    }
    if calendar.isDate(date, equalTo: .now, toGranularity: .year) {
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
    return date.formatted(.dateTime.year().month(.abbreviated).day())
}

struct ProjectCardV2: View {

    static let height: CGFloat = 216

    let project: Project
    let previewImage: STImage?
    var isShadedPreview = false
    var stockSummary: String? = nil
    var stockMaterial: StockMaterialType? = nil
    let onOpen: () -> Void
    let onShowInFinder: () -> Void
    let onDeletePreview: () -> Void
    let onHide: () -> Void
    let onMoveToTrash: () -> Void

    @State private var isHovered = false

    /// There is no hover on iOS, so the menu button is always there.
    private var showsMenuButton: Bool {
        #if os(macOS)
        isHovered
        #else
        true
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {

            preview
                .frame(height: 150)
                .frame(maxWidth: .infinity)
                .background {
                    if let c = stockMaterial?.previewColor {
                        Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z)).opacity(0.15)
                    } else {
                        Rectangle().fill(.quaternary.opacity(0.5))
                    }
                }
                .clipped()

            Divider()

            VStack(alignment: .leading, spacing: 1) {
                Text(project.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)

                // Same line on every card, so the grid keeps its rhythm
                Text(stockSummary ?? "No stock set")
                    .font(.system(size: 10))
                    .foregroundStyle(stockSummary == nil ? .tertiary : .secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack {
                    Text(projectDateText(project.modifiedAt))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .help(project.modifiedAt.formatted(date: .long, time: .shortened))
                    Spacer()
                    // Projects saved outside the app show where they live.
                    if project.isExternal, let path = project.path {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .help(path)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(height: Self.height)
        .background(Color.stControlBackground)
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay {
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(isHovered ? Color.accentColor : Color.stSeparator, lineWidth: isHovered ? 1.5 : 1)
        }
        .overlay(alignment: .topTrailing) {
            if showsMenuButton {
                actionsMenu
                    .padding(8)
            }
        }
        .shadow(color: .black.opacity(isHovered ? 0.10 : 0), radius: isHovered ? 8 : 0, x: 0, y: 3)
        .onHover { isHovered = $0 }
    }

    @ViewBuilder
    private var preview: some View {
        if let previewImage {
            ProjectPreview(image: previewImage, isShaded: isShadedPreview, material: stockMaterial)
                .padding(8)
        } else {
            Image(systemName: "cube")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(.tertiary)
        }
    }

    private var actionsMenu: some View {
        Menu {
            ProjectActionsMenu(onOpen: onOpen,
                               onShowInFinder: onShowInFinder,
                               onDeletePreview: onDeletePreview,
                               onHide: onHide,
                               onMoveToTrash: onMoveToTrash)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 26, height: 26)
                .background(.regularMaterial, in: Circle())
                .overlay(Circle().strokeBorder(Color.stSeparator))
        }
        .pillMenuStyle()
    }
}

/// One project as a row, for the list layout.
struct ProjectRowV2: View {

    let project: Project
    let previewImage: STImage?
    var isShadedPreview = false
    var stockSummary: String? = nil
    var stockMaterial: StockMaterialType? = nil
    let onOpen: () -> Void
    let onShowInFinder: () -> Void
    let onDeletePreview: () -> Void
    let onHide: () -> Void
    let onMoveToTrash: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let previewImage {
                    ProjectPreview(image: previewImage, isShaded: isShadedPreview, material: stockMaterial)
                        .padding(4)
                } else {
                    Image(systemName: "cube")
                        .font(.system(size: 16, weight: .light))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(width: 64, height: 44)
            .background {
                if let c = stockMaterial?.previewColor {
                    Color(red: Double(c.x), green: Double(c.y), blue: Double(c.z)).opacity(0.15)
                } else {
                    Rectangle().fill(.quaternary.opacity(0.5))
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))

            Text(project.name)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)

            Spacer(minLength: 8)

            Text(stockSummary ?? "No stock set")
                .font(.system(size: 12))
                .foregroundStyle(stockSummary == nil ? .tertiary : .secondary)
                .lineLimit(1)

            Text(projectDateText(project.modifiedAt))
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .trailing)

            Menu {
                ProjectActionsMenu(onOpen: onOpen,
                                   onShowInFinder: onShowInFinder,
                                   onDeletePreview: onDeletePreview,
                                   onHide: onHide,
                                   onMoveToTrash: onMoveToTrash)
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 24, height: 24)
            }
            .pillMenuStyle()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: 8)
                .fill(Color.primary.opacity(isHovered ? 0.07 : 0))
        }
        .contentShape(RoundedRectangle(cornerRadius: 8))
        .onHover { isHovered = $0 }
    }
}
