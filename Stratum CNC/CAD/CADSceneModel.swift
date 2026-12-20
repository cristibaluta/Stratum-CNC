//
//  CADSceneModel.swift
//  Stratum CNC
//
//  What the shared Metal canvas (`MetalCanvasView`) draws for the 2D CAD screen: the background
//  (grid and axes), the drawing and the rubber band, as `RenderObject`s. The canvas is a flat view
//  with its camera locked, so everything lies on the plane z = 0. The shared renderer tests depth
//  and keeps what is drawn first on equal depth, so each layer sits a hair above the one under it
//  (see `Level`) instead of relying on the order it is drawn in.
//
//  This is its own object, and not part of `CADModel`, so a new rubber band redraws only the canvas:
//  the command line and the legend watch the model, not this.
//

import SwiftUI
import simd

@MainActor
final class CADSceneModel: ObservableObject {

    /// Heights (mm) of the layers over the plane, lowest first. A thousandth of a millimeter
    /// is far above what the depth buffer can tell apart and far below anything on screen.
    private enum Level {
        static let minor: Float = -0.04
        static let major: Float = -0.03
        static let axes: Float = -0.02
        static let document: Float = 0
        /// Between the batches of the drawing, so the selection is over the objects it marks.
        static let documentStep: Float = 0.002
        static let preview: Float = 0.05
    }

    /// Length of a dash and of a gap of construction lines and guides, in points on screen.
    private static let dashLength: Float = 6

    @Published private(set) var objects: [RenderObject] = []

    private var theme = CADTheme(isDark: true)
    private var showsBackground = true

    private var documentBatches: [CADLineBatch] = []
    private var previewBatches: [CADLineBatch] = []
    private var backgroundObjects: [RenderObject] = []
    private var documentObjects: [RenderObject] = []
    private var previewObjects: [RenderObject] = []

    init() {
        backgroundObjects = makeBackgroundObjects()
        rebuild()
    }

    /// What the canvas is cleared to.
    var clearColor: SIMD4<Float> {
        showsBackground ? theme.ground : theme.plain
    }

    // MARK: - Input

    func setColorScheme(isDark: Bool) {
        guard isDark != theme.isDark else {
            return
        }
        theme = CADTheme(isDark: isDark)
        backgroundObjects = makeBackgroundObjects()
        documentObjects = makeDocumentObjects()
        previewObjects = makePreviewObjects()
        rebuild()
    }

    func setShowsBackground(_ shows: Bool) {
        guard shows != showsBackground else {
            return
        }
        showsBackground = shows
        rebuild()
    }

    func setDocument(_ batches: [CADLineBatch]) {
        documentBatches = batches
        documentObjects = makeDocumentObjects()
        rebuild()
    }

    func setPreview(_ batches: [CADLineBatch]) {
        previewBatches = batches
        previewObjects = makePreviewObjects()
        rebuild()
    }

    private func rebuild() {
        var all: [RenderObject] = []
        if showsBackground {
            all += backgroundObjects
        }
        all += documentObjects
        all += previewObjects
        objects = all
    }

    // MARK: - Objects

    private func makeDocumentObjects() -> [RenderObject] {
        var result: [RenderObject] = []
        for (index, batch) in documentBatches.enumerated() {
            result += renderObjects(from: batch, level: Level.document + Float(index) * Level.documentStep)
        }
        return result
    }

    private func makePreviewObjects() -> [RenderObject] {
        var result: [RenderObject] = []
        for (index, batch) in previewBatches.enumerated() {
            result += renderObjects(from: batch, level: Level.preview + Float(index) * Level.documentStep)
        }
        return result
    }

    /// One object per color of the batch: a `RenderObject` has one color. The vertices of a
    /// segment are always next to each other and of one color, so they stay a pair.
    private func renderObjects(from batch: CADLineBatch, level: Float) -> [RenderObject] {
        var colors: [SIMD4<Float>] = []
        var pointsByColor: [SIMD4<Float>: [SIMD3<Float>]] = [:]
        for vertex in batch.vertices {
            let color = theme.adapt(vertex.color)
            if pointsByColor[color] == nil {
                colors.append(color)
            }
            pointsByColor[color, default: []].append(SIMD3(vertex.position.x, vertex.position.y, level))
        }
        return colors.map { color in
            lineObject(points: pointsByColor[color] ?? [],
                       color: color,
                       isDashed: batch.isDashed)
        }
    }

    private func lineObject(points: [SIMD3<Float>],
                            color: SIMD4<Float>,
                            isDashed: Bool = false) -> RenderObject {
        // Not hidden behind anything: the renderer's second pass would draw a line that has another
        // one over it again, in its own color, on top of that one.
        RenderObject(points: points,
                     color: color,
                     primitive: .lineList,
                     isDashed: isDashed,
                     dashLength: Self.dashLength,
                     hiddenLineStyle: .omitted)
    }

    /// The grid, built once for a theme: minor lines, major lines, then the two axes on top.
    private func makeBackgroundObjects(extent: Float = 1000,
                                       step: Float = 10,
                                       majorEvery: Int = 5) -> [RenderObject] {

        var minor: [SIMD3<Float>] = []
        var major: [SIMD3<Float>] = []

        let count = Int(extent / step)
        for i in -count...count where i != 0 {
            let v = Float(i) * step
            if i % majorEvery == 0 {
                major += [SIMD3(v, -extent, Level.major), SIMD3(v, extent, Level.major),
                          SIMD3(-extent, v, Level.major), SIMD3(extent, v, Level.major)]
            } else {
                minor += [SIMD3(v, -extent, Level.minor), SIMD3(v, extent, Level.minor),
                          SIMD3(-extent, v, Level.minor), SIMD3(extent, v, Level.minor)]
            }
        }
        let xAxis = [SIMD3<Float>(-extent, 0, Level.axes), SIMD3<Float>(extent, 0, Level.axes)]
        let yAxis = [SIMD3<Float>(0, -extent, Level.axes), SIMD3<Float>(0, extent, Level.axes)]

        return [lineObject(points: minor, color: theme.minorColor),
                lineObject(points: major, color: theme.majorColor),
                lineObject(points: xAxis, color: theme.xAxisColor),
                lineObject(points: yAxis, color: theme.yAxisColor)]
    }
}
