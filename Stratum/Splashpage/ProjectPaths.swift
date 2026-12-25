//
//  ProjectPaths.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 25.08.2026.
//

import Foundation

/// Where a project's files live. Everything is relative to `projectDirectory`,
/// so the rest of the app doesn't care whether the project is inside Stratum
/// or in a folder the user picked.
struct ProjectPaths {

    let projectDirectory: URL

    static let appDocuments: URL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
    static var projectsIndexFile: URL {
        appDocuments.appendingPathComponent("projects.json")
    }

    enum PathError: Error {
        case invalidProjectName
    }

    static func isValidName(_ name: String) -> Bool {
        !name.isBlank
            && name != "." && name != ".."
            && !name.contains("/") && !name.contains("\\")
            && !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }

    /// A project in any folder: an external one (the resolved bookmark URL)
    /// or an internal one whose directory is already known.
    init(projectDirectory: URL) {
        self.projectDirectory = projectDirectory
    }

    /// An internal project: `<documentsDirectory>/Projects/<name>`.
    init(project: Project, documentsDirectory: URL = Self.appDocuments) throws {
        guard Self.isValidName(project.name) else {
            throw PathError.invalidProjectName
        }

        let projectsRoot = documentsDirectory.appendingPathComponent("Projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projectsRoot, withIntermediateDirectories: true)
        projectDirectory = projectsRoot.appendingPathComponent(project.name, isDirectory: true)
    }

    var projectMetadata: URL {
        projectDirectory.appendingPathComponent("project.json")
    }

    var preview: URL {
        projectDirectory.appendingPathComponent("preview.png")
    }

    /// The preview of a 3D model. Only one of the two previews exists at a time.
    var shadedPreview: URL {
        projectDirectory.appendingPathComponent("preview-3d.png")
    }

    var hasPreview: Bool {
        [preview, shadedPreview].contains {
            FileManager.default.fileExists(atPath: $0.path)
        }
    }

    var ncFile: URL {
        projectDirectory.appendingPathComponent("job.nc")
    }

    var operationsFile: URL {
        projectDirectory.appendingPathComponent("operations.json")
    }

    /// The 2D CAD drawing, in the StratumCAD library's own JSON file format.
    var cadFile: URL {
        projectDirectory.appendingPathComponent("drawing.json")
    }

    /// The commands that made the drawing, to bring its undo history back.
    var cadHistoryFile: URL {
        projectDirectory.appendingPathComponent("drawing-history.json")
    }

    /// The 2D CAD's global parameters (names and their whole expressions), in the StratumCAD library's own
    /// JSON file format.
    var cadParametersFile: URL {
        projectDirectory.appendingPathComponent("parameters.json")
    }

    var assetsDirectory: URL {
        projectDirectory.appendingPathComponent("assets", isDirectory: true)
    }
}
