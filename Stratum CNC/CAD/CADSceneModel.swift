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
    /// What is on screen; until the canvas reports it, the start view in a mid-sized window.
    private var viewport = CanvasViewport(center: .zero, halfSize: SIMD2(160, 100), pointsPerWorldUnit: 5)
    /// The spacing and the area of the grid as it was last built.
    private var grid = CADGrid(pixelSize: 0.2)
    private var gridMin = SIMD2<Double>.zero
    private var gridMax = SIMD2<Double>.zero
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

    /// Builds the grid again when the zoom calls for another spacing, or the view left the built area.
    /// Most pans and small zooms change neither, and nothing is redone.
    func setViewport(_ newViewport: CanvasViewport) {
        viewport = newViewport
        let newGrid = CADGrid(pixelSize: 1 / max(newViewport.pointsPerWorldUnit, 1e-9))
        let low = newViewport.center - newViewport.halfSize
        let high = newViewport.center + newViewport.halfSize
        let isCovered = low.x >= gridMin.x && low.y >= gridMin.y && high.x <= gridMax.x && high.y <= gridMax.y
        let isOversized = gridMax.x - gridMin.x > newViewport.halfSize.x * 16
        guard newGrid != grid || !isCovered || isOversized else {
            return
        }
        backgroundObjects = makeBackgroundObjects()
        if showsBackground {
            rebuild()
        }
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
                       isDashed: batch.isDashed,
                       lineWidth: batch.lineWidth)
        }
    }

    private func lineObject(points: [SIMD3<Float>],
                            color: SIMD4<Float>,
                            isDashed: Bool = false,
                            lineWidth: Float = 0) -> RenderObject {
        // Not hidden behind anything: the renderer's second pass would draw a line that has another
        // one over it again, in its own color, on top of that one.
        RenderObject(points: points,
                     color: color,
                     primitive: .lineList,
                     isDashed: isDashed,
                     dashLength: Self.dashLength,
                     lineWidth: lineWidth,
                     hiddenLineStyle: .omitted)
    }

    /// The grid for the current zoom: minor lines, major lines, then the two axes on top. It covers
    /// the view and as much again on every side, so that panning rarely needs a new one.
    private func makeBackgroundObjects() -> [RenderObject] {
        grid = CADGrid(pixelSize: 1 / max(viewport.pointsPerWorldUnit, 1e-9))
        gridMin = viewport.center - viewport.halfSize * 3
        gridMax = viewport.center + viewport.halfSize * 3

        var minor: [SIMD3<Float>] = []
        var major: [SIMD3<Float>] = []

        let minX = Float(gridMin.x)
        let minY = Float(gridMin.y)
        let maxX = Float(gridMax.x)
        let maxY = Float(gridMax.y)

        // Line 0 of each direction is an axis
        for i in stride(from: Int((gridMin.x / grid.step).rounded(.up)),
                        through: Int((gridMax.x / grid.step).rounded(.down)),
                        by: 1) where i != 0 {
            let x = Float(Double(i) * grid.step)
            if i % grid.majorEvery == 0 {
                major += [SIMD3(x, minY, Level.major), SIMD3(x, maxY, Level.major)]
            } else {
                minor += [SIMD3(x, minY, Level.minor), SIMD3(x, maxY, Level.minor)]
            }
        }
        for i in stride(from: Int((gridMin.y / grid.step).rounded(.up)),
                        through: Int((gridMax.y / grid.step).rounded(.down)),
                        by: 1) where i != 0 {
            let y = Float(Double(i) * grid.step)
            if i % grid.majorEvery == 0 {
                major += [SIMD3(minX, y, Level.major), SIMD3(maxX, y, Level.major)]
            } else {
                minor += [SIMD3(minX, y, Level.minor), SIMD3(maxX, y, Level.minor)]
            }
        }
        let xAxis = [SIMD3<Float>(minX, 0, Level.axes), SIMD3<Float>(maxX, 0, Level.axes)]
        let yAxis = [SIMD3<Float>(0, minY, Level.axes), SIMD3<Float>(0, maxY, Level.axes)]

        return [lineObject(points: minor, color: theme.minorColor),
                lineObject(points: major, color: theme.majorColor),
                lineObject(points: xAxis, color: theme.xAxisColor),
                lineObject(points: yAxis, color: theme.yAxisColor)]
    }
}
