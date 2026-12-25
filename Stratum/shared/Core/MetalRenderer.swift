//
//  RenderVertex.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 16.09.2026.
//

import Foundation
import MetalKit
import simd

struct RenderVertex {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
    var dist: Float // Distance along path
}

/// GPU-backed draw call. Holds a live `MTLBuffer`, so it can only be built
/// where a `MTLDevice` is available — that's `MetalRenderer`, and nowhere else.
/// The model layer never sees this type; it only ever hands over `RenderObject`.
private struct RenderBatch {
    /// Line geometry. `nil` for an object that is only a solid (the tool) —
    /// `drawBatch` then has nothing to do for it.
    var vertexBuffer: MTLBuffer?
    /// Total vertices actually in `vertexBuffer`.
    var vertexCount: Int
    /// How many of those vertices to draw this frame — `<= vertexCount`.
    /// Separate from `vertexCount` so the scrubber can shrink/grow what's
    /// drawn (`RenderObject.visibleVertexCount`) without touching the
    /// buffer: see `updateGeometry`.
    var drawVertexCount: Int
    var primitiveType: MTLPrimitiveType
    var role: RenderRole? = nil
    var isDashed: Bool = false
    var dashLength: Float = 5.0
    /// Depth-only face geometry for this batch's solid, if it has one (see
    /// `RenderObject.occluderFaces`). Drawn in `draw(in:)` pass 0, before
    /// any edges, so the edge passes have real surface depth to test against.
    var occluderBuffer: MTLBuffer?
    var occluderVertexCount: Int = 0
    /// Lit filled triangles for this batch's solid, if it has one (see
    /// `RenderObject.solidTriangles`), drawn by `drawSolids` in `solidColor`.
    var solidBuffer: MTLBuffer?
    var solidVertexCount: Int = 0
    var solidColor: SIMD4<Float> = .zero
    /// What pass 2 does with this batch's occluded portions (see `RenderObject.hiddenLineStyle`).
    var hiddenLineStyle: HiddenLineStyle = .roleDefault
    /// Screen-space width in points; 0 = hairline (see `RenderObject.lineWidth`).
    var lineWidth: Float = 0
    /// Which edges this batch's occluder faces hide (see `RenderObject.occluderScope`).
    var occluderScope: OccluderScope = .scene
    /// Height range of the coated-tool rainbow, if this batch's solid has one (see
    /// `RenderObject.coatingZRange`).
    var coatingZRange: SIMD2<Float>? = nil
    /// See `RenderObject.screenSizeAnchor`.
    var screenSizeAnchor: SIMD3<Float>? = nil
}

/// GPU-backed draw call for the heightmap surface — separate from
/// `RenderBatch` because it's an indexed triangle list carrying normals for
/// shading, not a line list/strip carrying a dash distance. The two have
/// nothing in common at the vertex level, so they get their own pipeline,
/// their own uniforms, and their own tiny batch type rather than being
/// squeezed into the line-drawing path.
private struct HeightmapBatch {
    var vertexBuffer: MTLBuffer
    var indexBuffer: MTLBuffer
    var indexCount: Int
    var topZ: Float
    var bottomZ: Float
}

/// Mirrors `HeightmapUniforms` in Shaders.metal byte-for-byte. Same
/// direct-copy approach as `Uniforms` (see `Camera.swift`) —
/// `encoder.setVertexBytes(&uniforms, ...)` relies on Swift's simd types
/// sharing their memory layout with Metal's shader-side vector/matrix types.
struct HeightmapUniforms {
    var modelViewProjectionMatrix: matrix_float4x4
    var lightDirection: SIMD3<Float>
    var baseColor: SIMD4<Float>
    var ambient: Float
    /// The stock's original top/bottom Z, and how much darker (0...1) a
    /// point at the bottom is than one at the top — see
    /// `fragment_heightmap`.
    var topZ: Float
    var bottomZ: Float
    var depthDarkening: Float
    /// XY shift added to every vertex in the vertex shader. The heightmap
    /// surface gets the anchor position (the job's offset is baked into its
    /// carved vertices, relative to the stock); solids that follow the
    /// toolpath, like the tool, get the work origin.
    var offset: SIMD2<Float> = .zero
}

private extension RenderPrimitive {
    var mtlPrimitiveType: MTLPrimitiveType {
        switch self {
            case .lineStrip: return .lineStrip
            case .lineList: return .line
        }
    }
}

/// The rendering pipeline:
/// 1. Device — the GPU itself
/// 2. Command Queue — the pipeline of work
/// 3. Command Buffer — one frame's worth of instructions
/// 4. Render Pass Descriptor + Encoder — the actual draw commands
/// 5. Pipeline State — the compiled shaders
/// 6. Submit and present
///Get a drawable (the texture you'll draw into, usually from MTKView or CAMetalLayer)
///Make a command buffer from the queue
///Make a render command encoder with a render pass descriptor pointing at that drawable
///Set pipeline state, bind buffers/textures, issue draw calls
///End encoding
///Present the drawable and commit the command buffer

@MainActor
class MetalRenderer: NSObject {

    private var device: MTLDevice!
    private var commandQueue: MTLCommandQueue!
    private var pipelineState: MTLRenderPipelineState!
    /// `pipelineState` with source-alpha blending, used only for hidden dotted edges so no other
    /// batch's color alpha changes meaning.
    private var blendedPipelineState: MTLRenderPipelineState!
    /// Draws a `.lineList` buffer as screen-space quads, for lines wider than one pixel
    /// (`RenderObject.lineWidth`). Reads the vertex buffer directly, so it has no vertex descriptor.
    private var thickLinePipelineState: MTLRenderPipelineState?
    /// Drawable size in pixels, and drawable pixels per point. Refreshed every frame in `draw(in:)`
    /// for the thick-line shader, which sizes its quads in pixels.
    private var viewportPixels: SIMD2<Float> = .zero
    private var pixelScale: Float = 1
    /// Drawable pixels per model unit (mm) at the current zoom. The projection is orthographic, so
    /// it is the same everywhere in the scene. Turns a dash given in points into model units.
    private var pixelsPerUnit: Float = 1
    /// Same shaders as `pipelineState`, but with color writes disabled.
    /// Used for the occluder-face pre-pass — it needs to affect the depth
    /// buffer only, never what's actually on screen.
    private var depthOnlyPipelineState: MTLRenderPipelineState!
    /// Solid-shaded triangle pipeline for the heightmap surface — entirely
    /// separate from `pipelineState`/`depthOnlyPipelineState` above, which
    /// only ever draw lines (or, for the occluder pre-pass, invisible
    /// depth-only faces). See `setupHeightmapPipeline`.
    private var heightmapPipelineState: MTLRenderPipelineState!
    /// The same solid-shaded pipeline with alpha blending, for the see-through tool.
    private var heightmapBlendedPipelineState: MTLRenderPipelineState?
    /// The same pipeline with color writes off: stamps the tool's depth before the blended pass.
    private var heightmapDepthOnlyPipelineState: MTLRenderPipelineState?

    /// How opaque the tool is drawn (0...1); less than 1 lets the toolpaths under it show through.
    private let toolAlpha: Float = 0.45

    // Depth states for the two-pass hidden-line render (see `draw(in:)`):
    // `depthStateVisible` is the normal pass, `depthStateHidden` is the
    // second pass that picks up everything the first pass occluded.
    private var depthStateVisible: MTLDepthStencilState!
    private var depthStateHidden: MTLDepthStencilState!
    private var depthStateOverlay: MTLDepthStencilState!
    /// Always passes and writes depth. Only used to reset the depth buffer
    /// inside the orientation cube's viewport (see `drawOrientationCube`).
    private var depthStateAlways: MTLDepthStencilState!
    /// `.lessEqual`, no depth write: the colour pass of the see-through tool, which keeps only the
    /// surface nearest the camera (the one its depth pre-pass wrote).
    private var depthStateLessEqual: MTLDepthStencilState!

    /// Draw the small orientation cube in a corner of the canvas (see
    /// `OrientationCube`). Static GPU buffers, built once in `init`.
    var showOrientationCube: Bool = true
    private var orientationCubeBuffer: MTLBuffer?
    private var orientationCubeVertexCount = 0
    private var depthResetBuffer: MTLBuffer?

    /// Turn the second pass on/off. When off, occluded geometry simply
    /// isn't drawn (the old behavior).
    var showHiddenLines: Bool = true
    /// Dash length (points on screen) used for hidden portions of a line that isn't already
    /// dashed itself. Lines that already have their own `isDashed` pattern
    /// keep that pattern when hidden.
    private let hiddenLineDashLength: Float = 3
    /// Dot and gap length (points on screen) of a STEP model's hidden edges: fine, tightly spaced dots.
    private let hiddenDotLength: Float = 1
    /// Opacity of those dots.
    private let hiddenDotAlpha: Float = 0.5

    /// Depth bias applied only while drawing occluder faces (pass 0), so an
    /// edge sitting exactly on its own solid's surface reliably wins the
    /// depth test against that surface instead of z-fighting with it.
    /// Empirical — nudge these if edges flicker or a solid's own outline
    /// starts vanishing at certain angles.
    private let occluderDepthBias: Float = 2.0
    private let occluderDepthBiasSlope: Float = 2.0

    var camera = Camera()
    var adaptiveModelFit = false
    /// What the panels over the canvas cover: a fit centres the model in the rest. Set by `MetalCanvasView`.
    var fitInsets = CanvasFitInsets()
    /// Only the very first fit follows Settings ▸ CAM ▸ initial zoom; later ones always fit.
    private var isFirstFit = true

    func requestFit() {
        // Only the very first fit follows the initial-zoom setting; a request after it always fits
        if hasFittedInitialContent {
            isFirstFit = false
        }
        hasFittedInitialContent = false
        autoFit = nil
    }

    /// What the last automatic fit left behind: the camera it set, how much it framed (see
    /// `fitContentSize`; the most there has been since the fit was asked for) and the view's size.
    /// While the camera is still exactly like this the person hasn't touched it, so a model that
    /// is still arriving or a view that is still being laid out gets framed again instead of being
    /// left off-centre. Content going away (bodies a selected setup leaves out) never moves the camera.
    private struct AutoFit {
        var target: SIMD3<Float>
        var distance: Float
        var orientation: simd_quatf
        var content: Int
        var size: CGSize
    }
    private var autoFit: AutoFit?

    private var renderBatches: [RenderBatch] = []

    /// Fired at the end of every `draw(in:)` — interaction-triggered,
    /// resize-triggered (`drawableSizeWillChange`), or the one-time initial
    /// auto-fit (`attemptInitialFit`). `MetalCanvasView.Coordinator` uses
    /// this single hook to keep `CanvasZoomModel.percent` current rather than
    /// re-deriving "did zoom just change" at each individual call site: a
    /// frame only ever gets drawn here when something worth re-measuring —
    /// `camera.distance` or the view's own point size — could have moved.
    var onFrameRendered: (() -> Void)?

    /// Which draw path `draw(in:)` takes this frame. Flipping this alone is
    /// enough to switch renderers — see `CanvasRenderMode`. M4 is what wires
    /// this to a `CanvasSceneModel` published property and an actual UI
    /// toggle; for now it's set directly.
    var renderMode: CanvasRenderMode = .wireframe

    /// Forwarded straight from `CanvasSceneModel.xyOffset` (see
    /// `MetalCanvasView.updateNSView`). Applied to `.toolpathRapid`/
    /// `.toolpathCutting`/`.tool`/`.boundingBox` batches in `drawBatch` — the stock box,
    /// axes, workbed, and anchor (`role == .stock`/`nil`/`.workbed`/`.anchor`)
    /// always get `Uniforms.offset == .zero` and stay put, while the toolpath
    /// preview and the tool marker following it shift together. The heightmap surface doesn't read
    /// this at all; it gets its offset baked into the carved vertices
    /// instead (see `HeightmapGrid.carve`), which is why this alone is
    /// never enough to move the heightmap mode's rendering.
    var xyOffset: SIMD2<Float> = .zero

    /// Where the active anchor's inside corner sits on the canvas, when the
    /// canvas is in the machine's own coordinates (the controller). The
    /// stock, the anchor, the ruler, the axes gizmo and the carved surface
    /// are built relative to that corner and drawn from here; the toolpath,
    /// bounding box and tool sit at `anchorOrigin + xyOffset` — the work
    /// origin. The work bed is built in machine coordinates and never
    /// moves. Zero (the default) leaves everything where it was built, as
    /// before. See `drawOffset(for:)`.
    var anchorOrigin: SIMD2<Float> = .zero

    /// Turns the *part* — the stock, the model, the shapes and toolpaths drawn on
    /// it — about the machine, e.g. to show the face a CAM setup machines facing
    /// up. The machine's own fixtures (work bed, anchor, ruler, axes gizmo) are
    /// not part of it and stay where they are, so the origin stays put while the
    /// stock flips around it. Identity (the default) changes nothing, which is
    /// what the controller's scene and CAM's 2D view always use.
    var partTransform: matrix_float4x4 = matrix_identity_float4x4

    /// For CAM's flat 2D content (`.faceOverlay`: shapes, toolpath, rest corners): the part's XY turned like the part,
    /// but Z left alone. The overlay is machine-frame work (cut from the face that is up, at
    /// z0), drawn flat at z = 0, so it must land on the new top and not ride along to the
    /// face it was drawn on. Identity by default.
    var previewTransform: matrix_float4x4 = matrix_identity_float4x4

    /// Roles that belong to the machine rather than to the part.
    static let machineFrameRoles: Set<RenderRole> = [.workbed, .anchor, .ruler, .axes]

    /// Where objects of `role` are turned to: the machine's stay, the overlay follows
    /// `previewTransform`, the part's own objects follow `partTransform`.
    func transform(for role: RenderRole?) -> matrix_float4x4 {
        guard let role else {
            return partTransform
        }
        if Self.machineFrameRoles.contains(role) {
            return matrix_identity_float4x4
        }
        return role == .faceOverlay ? previewTransform : partTransform
    }

    /// `mvp` for a batch of `role`, with its transform folded in.
    func partMVP(_ mvp: matrix_float4x4, for role: RenderRole?) -> matrix_float4x4 {
        mvp * transform(for: role)
    }

    /// The heightmap surface's current GPU buffers, if a mesh has been
    /// uploaded. `nil` — the default, and also what a mesh with no
    /// triangles collapses to in `updateHeightmapMesh` — means heightmap
    /// mode simply draws no surface (still draws axes/tool; see
    /// `drawHeightmapScene`) rather than crashing or drawing stale geometry.
    private var heightmapBatch: HeightmapBatch?

    /// The GPU carve and surface for rectangular stock (see `HeightmapGPU`). When it has a
    /// surface (`isActive`) it is drawn instead of `heightmapBatch`, which stays for round stock.
    /// `nil` if its shaders couldn't be built: everything then falls back to the CPU path.
    private var gpuHeightmap: HeightmapGPU?

    /// Roles from the wireframe scene that heightmap mode leaves out —
    /// the shaded surface stands in for both the stock outline and the
    /// toolpath preview. Everything else in `renderBatches` (axes, the tool
    /// marker, and the workbed/anchor fixtures) still draws normally, so
    /// there's still spatial context while looking at the carved shape.
    private let heightmapWireframeHiddenRoles: Set<RenderRole> = [.stock, .toolpathRapid, .toolpathCutting]

    // Appearance for the heightmap surface. The light, ambient, and depth
    // shading are simple constants; the base color follows the selected
    // stock's material (see `CanvasSceneModel.stockColor`), forwarded in
    // `MetalCanvasView.updateNSView`. It's only a shader uniform, so
    // changing it needs a redraw but never a recarve or mesh re-upload.
    private let heightmapLightDirection = simd_normalize(SIMD3<Float>(0.4, -0.6, 0.8))
    var heightmapBaseColor = SIMD4<Float>(0.75, 0.72, 0.68, 1.0)
    private let heightmapAmbient: Float = 0.35
    /// How much darker the deepest possible point (the stock's bottom face)
    /// is than the uncut top, 0 = no depth shading, 1 = black. Shading
    /// follows the square root of depth, so even a shallow pocket floor
    /// separates clearly from the top face.
    private let heightmapDepthDarkening: Float = 0.5

    // Kept around only so we can compute a bounding sphere for the initial
    // "fit to screen" — the GPU buffers built into `renderBatches` don't carry
    // positions in a form that's cheap to read back.
    private var lastObjects: [RenderObject] = []
    private var hasFittedInitialContent = false

    /// "fit to screen" only this roles
    var fitIncludedRoles: Set<RenderRole> = []

    /// Whether the fit frames `object`: its role is one of `fitIncludedRoles`, or it is flagged
    /// `isFitContent`.
    private func isFitted(_ object: RenderObject) -> Bool {
        if object.isFitContent {
            return true
        }
        guard let role = object.role else {
            return false
        }
        return fitIncludedRoles.contains(role)
    }

    /// Last built batch per `RenderObject.id`, so `updateGeometry` can tell
    /// "this is the same object, just with a different `visibleVertexCount`"
    /// (reuse the buffer) apart from "this is genuinely new geometry"
    /// (rebuild it). Safe to key on `id` alone: `RenderObject` vends a fresh
    /// UUID every time one is constructed, so the id can only stay the same
    /// across two `updateGeometry` calls if the same struct instance —
    /// mutated in place, e.g. via `settingVisibleVertexCount` — was reused,
    /// never if the geometry was rebuilt from scratch.
    private var batchesByID: [UUID: RenderBatch] = [:]

    init?(metalView: MTKView) {
        super.init()
        guard let defaultDevice = MTLCreateSystemDefaultDevice() else {
            return nil
        }
        self.device = defaultDevice
        metalView.device = defaultDevice
        metalView.clearColor = MTLClearColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1.0)
        metalView.depthStencilPixelFormat = .depth32Float
        // 4x MSAA — everything drawn here (hairline wireframe edges,
        // and now the heightmap surface's silhouette/skirt edges) is at
        // its most visible right along an edge, so unresolved aliasing
        // there is the single biggest hit to how "finished" this looks.
        // Every pipeline built below must set a matching `rasterSampleCount`
        // (see `setupPipeline`/`setupHeightmapPipeline`) since they all draw
        // into the same multisampled render pass MTKView sets up from this.
        metalView.sampleCount = 4

        self.commandQueue = device.makeCommandQueue()

        setupPipeline(metalView: metalView)
        setupHeightmapPipeline(metalView: metalView)
        gpuHeightmap = HeightmapGPU(device: device,
                                    queue: commandQueue,
                                    colorPixelFormat: metalView.colorPixelFormat,
                                    depthPixelFormat: metalView.depthStencilPixelFormat,
                                    sampleCount: metalView.sampleCount)
        setupDepthStates()
        setupOrientationCube()

        renderBatches = [buildRenderBatch(from: .stockBox())].compactMap { $0 }
    }

    /// The only place a `RenderObject` gets turned into a GPU-backed `RenderBatch`.
    private func buildRenderBatch(from object: RenderObject) -> RenderBatch? {
        let perfStart = PerfLog.now()
        defer {
            let took = PerfLog.ms(since: perfStart)
            if took > 3 {
                PerfLog.log("canvas", "buildRenderBatch role=\(String(describing: object.role)) points=\(object.points.count) solid=\(object.solidTriangles.count) occluder=\(object.occluderFaces.count): \(PerfLog.fmt(took))")
            }
        }
        let vertices = buildVertices(for: object)
        let hasSolid = !object.solidTriangles.isEmpty
        // An object needs lines, a solid, or both — nothing at all means
        // there is nothing to draw.
        guard !vertices.isEmpty || hasSolid else {
            return nil
        }

        var lineBuffer: MTLBuffer?
        if !vertices.isEmpty {
            guard let buffer = device.makeBuffer(bytes: vertices,
                                                 length: vertices.count * MemoryLayout<RenderVertex>.stride,
                                                 options: .storageModeShared) else {
                return nil
            }
            lineBuffer = buffer
        }

        var solidBuffer: MTLBuffer?
        if hasSolid {
            solidBuffer = device.makeBuffer(bytes: object.solidTriangles,
                                            length: object.solidTriangles.count * MemoryLayout<SolidVertex>.stride,
                                            options: .storageModeShared)
        }

        // Occluder faces don't need real color/dist — nothing ever reads them
        // (the depth-only pipeline writes no color, and `dashLength` is
        // forced to 0 for this pass so the fragment shader never discards).
        // They're just packed into the same `RenderVertex` layout so both
        // passes can share one vertex descriptor/shader pair.
        var occluderBuffer: MTLBuffer?
        if !object.occluderFaces.isEmpty {
            let occluderVertices = object.occluderFaces.map {
                RenderVertex(position: $0, color: SIMD4<Float>(repeating: 0), dist: 0)
            }
            occluderBuffer = device.makeBuffer(bytes: occluderVertices,
                                               length: occluderVertices.count * MemoryLayout<RenderVertex>.stride,
                                               options: .storageModeShared)
        }

        return RenderBatch(vertexBuffer: lineBuffer,
                           vertexCount: vertices.count,
                           drawVertexCount: object.visibleVertexCount.map { min($0, vertices.count) } ?? vertices.count,
                           primitiveType: object.primitive.mtlPrimitiveType,
                           role: object.role,
                           isDashed: object.isDashed,
                           dashLength: object.dashLength,
                           occluderBuffer: occluderBuffer,
                           occluderVertexCount: object.occluderFaces.count,
                           solidBuffer: solidBuffer,
                           solidVertexCount: solidBuffer == nil ? 0 : object.solidTriangles.count,
                           solidColor: object.color,
                           hiddenLineStyle: object.hiddenLineStyle,
                           lineWidth: object.lineWidth,
                           occluderScope: object.occluderScope,
                           coatingZRange: object.coatingZRange,
                           screenSizeAnchor: object.screenSizeAnchor)
    }

    /// Expands a `RenderObject`'s points into GPU vertices, accumulating
    /// distance-along-path as we go (used for dashing in the fragment shader).
    private func buildVertices(for object: RenderObject) -> [RenderVertex] {
        var vertices: [RenderVertex] = []
        vertices.reserveCapacity(object.points.count)
        var totalDistance: Float = 0
        for (i, point) in object.points.enumerated() {
            if i > 0 {
                totalDistance += simd_distance(point, object.points[i - 1])
            }
            vertices.append(RenderVertex(position: point, color: object.color, dist: totalDistance))
        }
        return vertices
    }

    private func setupPipeline(metalView: MTKView) {

        guard let library = device.makeDefaultLibrary(),
              let vertexFunction = library.makeFunction(name: "vertex_main"),
              let fragmentFunction = library.makeFunction(name: "fragment_main") else {
            print("❌ Error: Could not find shader functions.")
            return
        }

        let vertexDescriptor = MTLVertexDescriptor()
        // Position
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        // Color
        vertexDescriptor.attributes[1].format = .float4
        vertexDescriptor.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        vertexDescriptor.attributes[1].bufferIndex = 0

        // Distance attribute for dashed lines
        vertexDescriptor.attributes[2].format = .float
        vertexDescriptor.attributes[2].offset = MemoryLayout<SIMD3<Float>>.stride + MemoryLayout<SIMD4<Float>>.stride
        vertexDescriptor.attributes[2].bufferIndex = 0

        vertexDescriptor.layouts[0].stride = MemoryLayout<RenderVertex>.stride

        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = vertexFunction
        pipelineDescriptor.fragmentFunction = fragmentFunction
        pipelineDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        pipelineDescriptor.depthAttachmentPixelFormat = metalView.depthStencilPixelFormat
        pipelineDescriptor.vertexDescriptor = vertexDescriptor
        pipelineDescriptor.rasterSampleCount = metalView.sampleCount

        pipelineState = try? device.makeRenderPipelineState(descriptor: pipelineDescriptor)

        let blended = pipelineDescriptor.colorAttachments[0]!
        blended.isBlendingEnabled = true
        blended.rgbBlendOperation = .add
        blended.alphaBlendOperation = .add
        blended.sourceRGBBlendFactor = .sourceAlpha
        blended.sourceAlphaBlendFactor = .sourceAlpha
        blended.destinationRGBBlendFactor = .oneMinusSourceAlpha
        blended.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        blendedPipelineState = try? device.makeRenderPipelineState(descriptor: pipelineDescriptor)

        // Depth-only variant for the occluder-face pre-pass: same shaders,
        // same vertex layout, but no color writes — it exists purely to
        // stamp solid-surface depth into the depth buffer before any edges
        // are drawn (see `RenderObject.occluderFaces` and `draw(in:)` pass 0).
        let depthOnlyDescriptor = MTLRenderPipelineDescriptor()
        depthOnlyDescriptor.vertexFunction = vertexFunction
        depthOnlyDescriptor.fragmentFunction = fragmentFunction
        depthOnlyDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        depthOnlyDescriptor.colorAttachments[0].writeMask = []
        depthOnlyDescriptor.depthAttachmentPixelFormat = metalView.depthStencilPixelFormat
        depthOnlyDescriptor.vertexDescriptor = vertexDescriptor
        depthOnlyDescriptor.rasterSampleCount = metalView.sampleCount

        depthOnlyPipelineState = try? device.makeRenderPipelineState(descriptor: depthOnlyDescriptor)

        // Thick lines: same fragment shader (dashing included), own vertex shader.
        if let thickVertexFunction = library.makeFunction(name: "vertex_thick") {
            let thickDescriptor = MTLRenderPipelineDescriptor()
            thickDescriptor.vertexFunction = thickVertexFunction
            thickDescriptor.fragmentFunction = fragmentFunction
            thickDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
            thickDescriptor.depthAttachmentPixelFormat = metalView.depthStencilPixelFormat
            thickDescriptor.rasterSampleCount = metalView.sampleCount
            thickLinePipelineState = try? device.makeRenderPipelineState(descriptor: thickDescriptor)
        }
    }

    /// Pipeline for the heightmap surface: color writes on (unlike
    /// `depthOnlyPipelineState`), standard triangle fill, its own vertex
    /// layout (position + normal, no color/dist — see `HeightmapMesh.Vertex`)
    /// and its own shader pair. Reuses `depthStateVisible` at draw time
    /// (see `drawHeightmapScene`) rather than needing a third depth-stencil
    /// state — a filled surface just wants an ordinary `.less` test, the
    /// same as pass 1 of the wireframe render.
    private func setupHeightmapPipeline(metalView: MTKView) {

        guard let library = device.makeDefaultLibrary(),
              let vertexFunction = library.makeFunction(name: "vertex_heightmap"),
              let fragmentFunction = library.makeFunction(name: "fragment_heightmap") else {
            print("❌ Error: Could not find heightmap shader functions.")
            return
        }

        let vertexDescriptor = MTLVertexDescriptor()
        // Position
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        // Normal
        vertexDescriptor.attributes[1].format = .float3
        vertexDescriptor.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        vertexDescriptor.attributes[1].bufferIndex = 0

        vertexDescriptor.layouts[0].stride = MemoryLayout<HeightmapMesh.Vertex>.stride

        let pipelineDescriptor = MTLRenderPipelineDescriptor()
        pipelineDescriptor.vertexFunction = vertexFunction
        pipelineDescriptor.fragmentFunction = fragmentFunction
        pipelineDescriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat
        pipelineDescriptor.depthAttachmentPixelFormat = metalView.depthStencilPixelFormat
        pipelineDescriptor.vertexDescriptor = vertexDescriptor
        pipelineDescriptor.rasterSampleCount = metalView.sampleCount

        heightmapPipelineState = try? device.makeRenderPipelineState(descriptor: pipelineDescriptor)

        // Variants for the see-through tool (`drawToolOnTop`).
        if let depthOnly = pipelineDescriptor.copy() as? MTLRenderPipelineDescriptor {
            depthOnly.colorAttachments[0].writeMask = []
            heightmapDepthOnlyPipelineState = try? device.makeRenderPipelineState(descriptor: depthOnly)
        }
        if let blended = pipelineDescriptor.copy() as? MTLRenderPipelineDescriptor,
           let color = blended.colorAttachments[0] {
            color.isBlendingEnabled = true
            color.rgbBlendOperation = .add
            color.alphaBlendOperation = .add
            color.sourceRGBBlendFactor = .sourceAlpha
            color.sourceAlphaBlendFactor = .sourceAlpha
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            heightmapBlendedPipelineState = try? device.makeRenderPipelineState(descriptor: blended)
        }
    }

    /// Two depth-stencil states, one per pass of the hidden-line render:
    /// - `depthStateVisible`: ordinary depth test (`.less`), writes depth.
    ///   Whatever's actually in front ends up in the depth buffer.
    /// - `depthStateHidden`: inverted test (`.greater`), no depth write.
    ///   A fragment only survives this pass if it's *farther* from the
    ///   camera than what pass one already put in the depth buffer at that
    ///   pixel — i.e. exactly the parts of the geometry that are occluded.
    ///   Not writing depth here means this pass can't occlude itself or
    ///   later batches, and an exact tie (a line's hidden pass falling on
    ///   its own already-drawn pixels) fails `.greater`, so it doesn't
    ///   double-draw on top of the solid pass.
    private func setupDepthStates() {
        let visibleDescriptor = MTLDepthStencilDescriptor()
        visibleDescriptor.depthCompareFunction = .less
        visibleDescriptor.isDepthWriteEnabled = true
        depthStateVisible = device.makeDepthStencilState(descriptor: visibleDescriptor)

        let hiddenDescriptor = MTLDepthStencilDescriptor()
        hiddenDescriptor.depthCompareFunction = .greater
        hiddenDescriptor.isDepthWriteEnabled = false
        depthStateHidden = device.makeDepthStencilState(descriptor: hiddenDescriptor)

        let overlayDescriptor = MTLDepthStencilDescriptor()
        overlayDescriptor.depthCompareFunction = .always
        overlayDescriptor.isDepthWriteEnabled = false
        depthStateOverlay = device.makeDepthStencilState(descriptor: overlayDescriptor)

        let alwaysDescriptor = MTLDepthStencilDescriptor()
        alwaysDescriptor.depthCompareFunction = .always
        alwaysDescriptor.isDepthWriteEnabled = true
        depthStateAlways = device.makeDepthStencilState(descriptor: alwaysDescriptor)

        let lessEqualDescriptor = MTLDepthStencilDescriptor()
        lessEqualDescriptor.depthCompareFunction = .lessEqual
        lessEqualDescriptor.isDepthWriteEnabled = false
        depthStateLessEqual = device.makeDepthStencilState(descriptor: lessEqualDescriptor)
    }

    /// Uploads the orientation cube's (static) triangles and the quad used
    /// to reset depth behind it. See `OrientationCube`.
    private func setupOrientationCube() {
        let cube = OrientationCube.makeCubeVertices()
        orientationCubeVertexCount = cube.count
        orientationCubeBuffer = device.makeBuffer(bytes: cube,
                                                  length: cube.count * MemoryLayout<RenderVertex>.stride,
                                                  options: .storageModeShared)

        let reset = OrientationCube.makeDepthResetVertices()
        depthResetBuffer = device.makeBuffer(bytes: reset,
                                             length: reset.count * MemoryLayout<RenderVertex>.stride,
                                             options: .storageModeShared)
    }

    /// Sync GPU state from the model's plain-data description of what to
    /// draw. This is the seam: everything upstream of here (model, views)
    /// only ever deals with `RenderObject`; only this call touches
    /// `device.makeBuffer`. It only *rebuilds* a buffer for genuinely new
    /// geometry, though — see `batchesByID` — so calling this on every
    /// scrub tick is fine.
    func updateGeometry(objects: [RenderObject]) {
        lastObjects = objects
        let perfStart = PerfLog.now()
        var rebuilt = 0
        defer {
            let took = PerfLog.ms(since: perfStart)
            if rebuilt > 0 || took > 5 {
                PerfLog.log("canvas", "updateGeometry: \(objects.count) objects, \(rebuilt) GPU buffers (re)built, \(PerfLog.fmt(took))")
            }
        }

        var updated: [RenderBatch] = []
        updated.reserveCapacity(objects.count)
        var keepIDs = Set<UUID>()
        keepIDs.reserveCapacity(objects.count)

        for object in objects {
            keepIDs.insert(object.id)

            if var batch = batchesByID[object.id] {
                // Same identity as last time this ran — the geometry that
                // produced `batch.vertexBuffer` hasn't changed (see the
                // `batchesByID` doc comment), so reuse the buffer as-is and
                // only update how much of it gets drawn. This is the path
                // the scrubber hits on every tick: no `device.makeBuffer`,
                // no re-tessellation, just an integer.
                batch.drawVertexCount = object.visibleVertexCount.map { min($0, batch.vertexCount) } ?? batch.vertexCount
                batchesByID[object.id] = batch
                updated.append(batch)
            } else if let batch = buildRenderBatch(from: object) {
                rebuilt += 1
                batchesByID[object.id] = batch
                updated.append(batch)
            }
        }

        // Drop cached buffers for objects no longer in the scene.
        for id in batchesByID.keys where !keepIDs.contains(id) {
            batchesByID.removeValue(forKey: id)
        }

        renderBatches = updated
    }

    /// Hands the GPU heightmap its new state: carves what changed and starts drawing it. `nil`
    /// stops drawing it (the CPU mesh, if any, is drawn instead).
    func updateHeightmapGPU(_ request: HeightmapGPURequest?) {
        if let request {
            gpuHeightmap?.apply(request)
        } else {
            gpuHeightmap?.clear()
        }
    }

    /// Rebuilds the heightmap's GPU buffers from a freshly-built
    /// `HeightmapMesh`. Unlike `updateGeometry`'s per-object buffer reuse,
    /// this always re-uploads everything — a `HeightmapMesh` has no
    /// `RenderObject`-style stable identity to diff against yet, and
    /// vertex/index counts change shape on every carve anyway (this isn't
    /// the scrubber's "same buffer, narrower draw count" case). Fine for
    /// now: this is meant to be called once after a full carve, or on a
    /// throttled scrub tick — not every frame. Revisit if that stops being
    /// true (see the roadmap's M5 note on incremental updates).
    ///
    /// `nil`, or a mesh with no triangles, clears the surface rather than
    /// leaving stale geometry on screen.
    func updateHeightmapMesh(_ mesh: HeightmapMesh?) {
        guard let mesh, !mesh.vertices.isEmpty, !mesh.indices.isEmpty else {
            heightmapBatch = nil
            return
        }

        guard let vertexBuffer = device.makeBuffer(
                bytes: mesh.vertices,
                length: mesh.vertices.count * MemoryLayout<HeightmapMesh.Vertex>.stride,
                options: .storageModeShared),
              let indexBuffer = device.makeBuffer(
                bytes: mesh.indices,
                length: mesh.indices.count * MemoryLayout<UInt32>.stride,
                options: .storageModeShared) else {
            heightmapBatch = nil
            return
        }

        heightmapBatch = HeightmapBatch(vertexBuffer: vertexBuffer,
                                        indexBuffer: indexBuffer,
                                        indexCount: mesh.indices.count,
                                        topZ: mesh.topZ,
                                        bottomZ: mesh.bottomZ)
    }

    /// Centers and zooms the camera to frame the `fitIncludedRoles` objects currently in
    /// `lastObjects` (the model, or the controller's stock) in the area the panels leave
    /// free, with some breathing room around it. Waits until they exist, and keeps framing them again while the
    /// camera is untouched and the model or the view's size is still changing (see `AutoFit`) —
    /// once the person pans, zooms or orbits, their own view takes over.
    ///
    /// Called from `draw(in:)` rather than `drawableSizeWillChange` because
    /// that callback fires *before* the new size takes effect — reading
    /// `view.drawableSize` there returns the stale (often zero) value, which
    /// silently failed the size check every time and left the camera at its
    /// untouched default target of (0, 0, 0). `draw(in:)` runs every frame
    /// with a guaranteed-current `drawableSize`, so this is self-correcting
    /// regardless of whether geometry or layout arrives first.
    private func attemptInitialFit(viewSize: CGSize,
                                   pointSize: CGSize,
                                   truePointsPerMM: Float) {
        guard viewSize.width > 0, viewSize.height > 0, pointSize.width > 0, pointSize.height > 0 else {
            return
        }
        let content = fitContentSize()
        let framedBefore = autoFit?.content ?? 0

        if hasFittedInitialContent {
            // Already framed. Frame again only if the person hasn't touched the camera since and
            // more of the model arrived than was ever framed, or the view was resized meanwhile.
            // Less of it (a setup leaves bodies out) or the same again is not a reason to move.
            guard let last = autoFit,
                  camera.target == last.target,
                  camera.distance == last.distance,
                  camera.orientation.vector == last.orientation.vector,
                  content > last.content || pointSize != last.size else {
                return
            }
        }

        // Walks every vertex of the fitted objects, so only once a fit is really going to happen:
        // this runs from `draw(in:)`, and doing it first made every orbit/zoom frame pay for it.
        // Also waits for the model: nothing to frame until the roles to fit are on the canvas.
        guard let extents = contentExtents(of: lastObjects) else {
            return
        }

        // The model is centred in what the panels over the canvas leave free (`fitInsets`)
        let insets = fitInsets
        if adaptiveModelFit {
            // CAM: as large as that area allows, or true to life, centred there
            let trueToLife = isFirstFit && CanvasInitialZoom.current == .trueToLife
            camera.fit(extents,
                       viewSize: pointSize,
                       insets: insets,
                       scale: trueToLife ? truePointsPerMM : nil,
                       adaptive: true)
        } else {
            // The controller: the roles in `fitIncludedRoles` (the stock) as large as the view
            // allows. Keeps the camera's historic zoom limits (`adaptive: false`).
            camera.fit(extents, viewSize: pointSize, insets: insets, adaptive: false)
        }

        hasFittedInitialContent = true
        autoFit = AutoFit(target: camera.target,
                          distance: camera.distance,
                          orientation: camera.orientation,
                          content: max(framedBefore, content),
                          size: pointSize)
    }

    /// How much geometry the fit frames (points and solid triangles of the objects it includes), to
    /// tell "more of the model arrived" from "the same model, or less of it".
    private func fitContentSize() -> Int {
        lastObjects.reduce(0) { total, object in
            isFitted(object) ? total + object.points.count + object.solidTriangles.count : total
        }
    }

    /// Where the XYZ axes meet, as drawn; `nil` when the axes aren't on the canvas.
    func axesOrigin() -> SIMD3<Float>? {
        guard lastObjects.contains(where: { $0.role == .axes }) else {
            return nil
        }
        let shift = drawOffset(for: .axes)
        return SIMD3<Float>(shift.x, shift.y, 0)
    }

    /// The middle of the stock box as drawn (turned with the part), its thickness included;
    /// `nil` when there is no stock on the canvas.
    func stockCenter() -> SIMD3<Float>? {
        let shift = drawOffset(for: .stock)
        let turn = transform(for: .stock)
        var lowest = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var highest = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var found = false
        for object in lastObjects where object.role == .stock {
            for point in object.points {
                let turned = turn * SIMD4<Float>(point.x + shift.x, point.y + shift.y, point.z, 1)
                let placed = SIMD3<Float>(turned.x, turned.y, turned.z)
                lowest = simd_min(lowest, placed)
                highest = simd_max(highest, placed)
                found = true
            }
        }
        return found ? (lowest + highest) / 2 : nil
    }

    /// Bounding sphere (center + radius) of every point across `objects`,
    /// used only for framing the camera — rotation-invariant, so it doesn't
    /// matter that the camera can orbit.
    private func contentExtents(of objects: [RenderObject]) -> CanvasContentExtents? {

        var minPoint = SIMD3<Float>(repeating: .greatestFiniteMagnitude)
        var maxPoint = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var found = false
        // Along the camera's own axes too, for a fit that follows the view
        let cameraRight = camera.right, cameraUp = camera.up
        var rightRange: ClosedRange<Float> = .greatestFiniteMagnitude ... .greatestFiniteMagnitude
        var upRange: ClosedRange<Float> = .greatestFiniteMagnitude ... .greatestFiniteMagnitude
        var first = true

        func include(_ point: SIMD3<Float>) {
            minPoint = simd_min(minPoint, point)
            maxPoint = simd_max(maxPoint, point)
            let r = simd_dot(point, cameraRight), u = simd_dot(point, cameraUp)
            if first {
                rightRange = r...r
                upRange = u...u
                first = false
            } else {
                rightRange = min(rightRange.lowerBound, r)...max(rightRange.upperBound, r)
                upRange = min(upRange.lowerBound, u)...max(upRange.upperBound, u)
            }
        }

        for object in objects {
            guard isFitted(object) else {
                continue
            }
            // Frame things where they are drawn, not where they were built.
            let shift = drawOffset(for: object.role)
            let shift3 = SIMD3<Float>(shift.x, shift.y, 0)
            let objectTransform = transform(for: object.role)

            func placed(_ point: SIMD3<Float>) -> SIMD3<Float> {
                let shifted = point + shift3
                let turned = objectTransform * SIMD4<Float>(shifted, 1)
                return SIMD3<Float>(turned.x, turned.y, turned.z)
            }
            for point in object.points {
                found = true
                include(placed(point))
            }
            for vertex in object.solidTriangles {
                found = true
                include(placed(vertex.position))
            }
        }

        guard found else {
            return nil
        }
        return CanvasContentExtents(min: minPoint, max: maxPoint, right: rightRange, up: upRange)
    }

}

private extension MetalRenderer {

    /// Binds one batch's uniforms/buffer and issues its draw call. Shared by
    /// both the visible and hidden passes in `draw(in:)` — they differ only
    /// in which depth state is bound and what dash length they pass in.
    func drawBatch(_ batch: RenderBatch,
                   mvp: matrix_float4x4,
                   dashLength: Float,
                   alpha: Float = 1,
                   encoder: MTLRenderCommandEncoder) {
        // Solid-only objects (the tool) have no line buffer; `drawSolids`
        // handles those.
        guard let vertexBuffer = batch.vertexBuffer, batch.drawVertexCount > 0 else {
            return
        }
        // The toolpath draws and the tool marker move with `xyOffset` — the
        // marker sits at a machine-reported/scrubbed position that's only
        // meaningful relative to the (possibly offset) job, so it needs to
        // track the same shift as the toolpath it's following. The stock
        // box, axes, and the workbed/anchor fixtures are drawn at their true
        // position regardless — see `drawOffset(for:)`.
        var uniforms = Uniforms(modelViewProjectionMatrix: batchMVP(mvp, for: batch),
                                dashLength: dashLength,
                                offset: drawOffset(for: batch.role),
                                alpha: alpha)

        // Wide lines: one quad (6 vertices) per segment instead of a 1px hardware line. Here
        // `dashLength` is in points on screen, not model units. Only for line lists, where
        // every pair of vertices is one segment.
        if batch.lineWidth > 0, batch.primitiveType == .line, let thickLinePipelineState {
            uniforms.viewport = viewportPixels
            uniforms.lineWidth = batch.lineWidth * pixelScale
            uniforms.dashLength = dashLength * pixelScale
            encoder.setRenderPipelineState(thickLinePipelineState)
            // The quads' winding depends on the view; none of them may be culled.
            encoder.setCullMode(.none)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: batch.drawVertexCount / 2 * 6)
            encoder.setRenderPipelineState(pipelineState)
            return
        }

        // Dashes are given in points on screen, the shader measures them along the line in model
        // units: convert with the current zoom, so a dash looks the same at any zoom.
        if dashLength > 0, pixelsPerUnit > 0 {
            uniforms.dashLength = dashLength * pixelScale / pixelsPerUnit
        }

        // Bind uniforms to Vertex Shader (buffer index 1)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

        // Bind uniforms to Fragment Shader (buffer index 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)

        // Bind vertex geometry buffer (buffer index 0)
        encoder.setVertexBuffer(vertexBuffer, offset: 0, index: 0)

        // Draw primitives — `drawVertexCount`, not `vertexCount`: the buffer
        // may hold more than we want visible right now (see `RenderBatch`).
        encoder.drawPrimitives(type: batch.primitiveType, vertexStart: 0, vertexCount: batch.drawVertexCount)
    }

    /// `mvp` for `batch`: its role's transform folded in, and, for a batch that keeps its size on
    /// screen (`RenderObject.screenSizeAnchor`), its offsets from the anchor scaled to the zoom.
    private func batchMVP(_ mvp: matrix_float4x4, for batch: RenderBatch) -> matrix_float4x4 {
        let matrix = partMVP(mvp, for: batch.role)
        guard let anchor = batch.screenSizeAnchor, pixelsPerUnit > 0 else {
            return matrix
        }
        // The offsets are in screen points: one point is this many model units at the current
        // zoom. Scaling about the anchor keeps the anchor where it is.
        let unitsPerPoint = pixelScale / pixelsPerUnit
        var about = simd_float4x4(diagonal: SIMD4<Float>(unitsPerPoint, unitsPerPoint, unitsPerPoint, 1))
        about.columns.3 = SIMD4<Float>(anchor * (1 - unitsPerPoint), 1)
        return matrix * about
    }

    /// The XY shift a batch is drawn with. Things that belong to the job
    /// (toolpath, macro preview, tool, bounding box) sit at the work origin,
    /// `anchorOrigin + xyOffset`; things clamped to the machine (stock,
    /// anchor, ruler, and the axes gizmo marking 0, 0, 0 at the top of the
    /// stock) sit at the anchor, `anchorOrigin`; the work bed is already in
    /// machine coordinates and stays put.
    func drawOffset(for role: RenderRole?) -> SIMD2<Float> {
        switch role {
            case .toolpathRapid, .toolpathCutting, .macroRapid, .macroCutting, .tool, .boundingBox:
                return anchorOrigin + xyOffset
            case .stock, .anchor, .ruler, .axes:
                return anchorOrigin
            default:
                return .zero
        }
    }

    /// Draws every batch's filled solid (today: just the tool) with the
    /// heightmap's lit-triangle pipeline, so the tool is shaded the same way
    /// as the carved surface.
    ///
    /// Back-face culling is off: the tool is closed and convex, so the depth
    /// test alone picks the outward-facing surface, and this doesn't depend
    /// on the winding matching whichever convention the encoder is in.
    /// Depth shading is disabled (`depthDarkening: 0`) — it's a stock-depth
    /// effect and means nothing for the tool.
    func drawSolids(mvp: matrix_float4x4,
                    encoder: MTLRenderCommandEncoder,
                    where include: (RenderRole?) -> Bool = { _ in true },
                    pipeline: MTLRenderPipelineState? = nil,
                    depthState: MTLDepthStencilState? = nil,
                    alpha: Float = 1,
                    depthBias: Float = 0) {

        guard let heightmapPipelineState else {
            return
        }
        var pipelineBound = false

        for batch in renderBatches {
            guard include(batch.role),
                  let solidBuffer = batch.solidBuffer,
                  batch.solidVertexCount > 0 else {
                continue
            }
            if !pipelineBound {
                encoder.setRenderPipelineState(pipeline ?? heightmapPipelineState)
                encoder.setDepthStencilState(depthState ?? depthStateVisible)
                encoder.setCullMode(.none)
                pipelineBound = true
            }

            /// Ambient floor for a STEP model's faces: faces turned away from the light stay light enough for the dark edges to read on them.
            let modelAmbient: Float = 0.65
            // A STEP model's faces are lit by a headlight and pushed a hair back, so the edges
            // that lie exactly on them win the depth test instead of z-fighting with them.
            let isModel = batch.role == .model
            encoder.setDepthBias(isModel ? occluderDepthBias : depthBias,
                                 slopeScale: isModel ? occluderDepthBiasSlope : depthBias,
                                 clamp: 0)
            var color = batch.solidColor
            color.w *= alpha
            var uniforms = HeightmapUniforms(modelViewProjectionMatrix: batchMVP(mvp, for: batch),
                                             lightDirection: isModel ? headlight(for: batch.role) : heightmapLightDirection,
                                             baseColor: color,
                                             ambient: isModel ? modelAmbient : heightmapAmbient,
                                             topZ: batch.coatingZRange?.y ?? 1,
                                             bottomZ: batch.coatingZRange?.x ?? 0,
                                             // Negative: the shader's coated-tool rainbow
                                             depthDarkening: batch.coatingZRange == nil ? 0 : -1,
                                             offset: drawOffset(for: batch.role))

            encoder.setVertexBytes(&uniforms, length: MemoryLayout<HeightmapUniforms>.stride, index: 1)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HeightmapUniforms>.stride, index: 1)
            encoder.setVertexBuffer(solidBuffer, offset: 0, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: batch.solidVertexCount)
        }
        if pipelineBound {
            encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        }
    }


    /// Direction toward the light, in the space the batch's normals are in. It follows the camera
    /// (a headlight, set well off the view axis, up and to the left, so faces square to the view still show form), so
    /// the lit side stays toward the viewer while orbiting. The part's own rotation is undone,
    /// because normals are stored in part space.
    func headlight(for role: RenderRole?) -> SIMD3<Float> {
        let back: SIMD3<Float> = camera.back
        let up: SIMD3<Float> = camera.up
        let right: SIMD3<Float> = camera.right
        var direction: SIMD3<Float> = back * Float(0.6)
        direction += up * Float(0.6)
        direction -= right * Float(0.5)
        let world: SIMD3<Float> = simd_normalize(direction)

        let m: simd_float4x4 = transform(for: role)
        let column0 = SIMD3<Float>(m.columns.0.x, m.columns.0.y, m.columns.0.z)
        let column1 = SIMD3<Float>(m.columns.1.x, m.columns.1.y, m.columns.1.z)
        let column2 = SIMD3<Float>(m.columns.2.x, m.columns.2.y, m.columns.2.z)
        let rotation = simd_float3x3(columns: (column0, column1, column2))
        let local: SIMD3<Float> = rotation.inverse * world
        let magnitude: Float = simd_length(local)
        if magnitude.isFinite && magnitude > 1e-6 {
            return local / magnitude
        }
        return world
    }

    /// Same binding dance as `drawBatch`, for occluder-face geometry: always
    /// `dashLength: 0` (no discards — a face pre-pass needs to be solid to
    /// be useful) and always `.triangle` (occluder buffers are triangle
    /// lists regardless of what primitive type their owning batch's edges use).
    ///
    /// `offset` must be the owning batch's `drawOffset(for:)`: the faces
    /// have to sit exactly where the edges they hide are drawn, or the depth
    /// test no longer tells hidden edges from visible ones and the dotted
    /// hidden lines are lost.
    func drawOccluder(_ buffer: MTLBuffer,
                      vertexCount: Int,
                      offset: SIMD2<Float>,
                      mvp: matrix_float4x4,
                      encoder: MTLRenderCommandEncoder) {
        var uniforms = Uniforms(modelViewProjectionMatrix: mvp, dashLength: 0, offset: offset)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(buffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: vertexCount)
    }
}

extension MetalRenderer: MTKViewDelegate {

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if size.width > 0, size.height > 0 {
            camera.aspectRatio = Float(size.width / size.height)
        }
        // The view is manually driven (see `MetalCanvasView.makeNSView`), so
        // without this a resize wouldn't redraw until the next scrub/pan/
        // zoom — leaving a stretched or stale frame on screen in the
        // meantime.
        view.draw()
    }

    func draw(in view: MTKView) {

        let perfStart = PerfLog.now()
        var fitTime = 0.0
        var waitTime = 0.0
        defer {
            let took = PerfLog.ms(since: perfStart)
            if took > 12 {
                let lineVertices = renderBatches.reduce(0) { $0 + $1.drawVertexCount }
                let solidVertices = renderBatches.reduce(0) { $0 + $1.solidVertexCount }
                PerfLog.log("canvas", "draw(in:) took \(PerfLog.fmt(took)): fit \(PerfLog.fmt(fitTime)), "
                            + "drawable wait \(PerfLog.fmt(waitTime)), \(renderBatches.count) batches, "
                            + "\(lineVertices) line + \(solidVertices) solid vertices")
            }
        }
        guard view.drawableSize.width > 0, view.drawableSize.height > 0 else {
            return
        }
        camera.aspectRatio = Float(view.drawableSize.width / view.drawableSize.height)
        viewportPixels = SIMD2<Float>(Float(view.drawableSize.width), Float(view.drawableSize.height))
        pixelScale = view.bounds.width > 0 ? Float(view.drawableSize.width / view.bounds.width) : 1
        let halfHeight = camera.distance * tan(camera.fov * 0.5)
        pixelsPerUnit = halfHeight > 0 ? Float(view.drawableSize.height) / (2 * halfHeight) : 1
        let fitStart = PerfLog.now()
        attemptInitialFit(viewSize: view.drawableSize,
                          pointSize: view.bounds.size,
                          truePointsPerMM: Float(view.window.map { TrueToLife.pointsPerMM(in: $0) } ?? TrueToLife.fallbackPointsPerMM))
        fitTime = PerfLog.ms(since: fitStart)

        // Blocks here when the GPU is behind and no drawable is free
        let waitStart = PerfLog.now()
        let passDescriptor = view.currentRenderPassDescriptor
        waitTime = PerfLog.ms(since: waitStart)

        guard let descriptor = passDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let renderEncoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return
        }

        let mvp = camera.updateMatrix() // same for every batch/pass this frame

        switch renderMode {
            case .wireframe:
                drawWireframe(mvp: mvp, encoder: renderEncoder)
            case .heightmap:
                drawHeightmapScene(mvp: mvp, encoder: renderEncoder)
        }

        // Last, on top of whichever scene was drawn — see `drawOrientationCube`.
        if showOrientationCube {
            drawOrientationCube(in: view, encoder: renderEncoder)
        }

        renderEncoder.endEncoding()
        if let drawable = view.currentDrawable {
            commandBuffer.present(drawable)
        }
        commandBuffer.addCompletedHandler { @Sendable buffer in
            let gpuTime = (buffer.gpuEndTime - buffer.gpuStartTime) * 1000
            if gpuTime > 12 {
                PerfLog.log("canvas", "GPU frame took \(PerfLog.fmt(gpuTime))")
            }
        }
        commandBuffer.commit()

        onFrameRendered?()
    }
}

private extension MetalRenderer {

    /// The original three-pass hidden-line render, unchanged from before
    /// heightmap mode existed: every batch in `renderBatches` — stock,
    /// toolpath, tool, axes.
    func drawWireframe(mvp: matrix_float4x4, encoder: MTLRenderCommandEncoder) {

        // Solids first (the tool). They go down before the occluder faces so
        // the stock's invisible faces can't clip the part of the tool that's
        // inside the stock — the stock is drawn see-through in this mode, so
        // the whole tool should be visible. Their depth still lands in the
        // buffer, so edges behind the tool are hidden/dashed like any other
        // occluded edge.
        // The tool is not among them: it is drawn last, on top of everything (`drawToolOnTop`).
        drawSolids(mvp: mvp, encoder: encoder, where: { $0 != .tool })

        // Edges are drawn in two groups, because an object's occluder faces may hide only its
        // own edges (`OccluderScope.ownEdges`, the stock). The scene's group goes first and its
        // edges are done; then the stock, whose faces land in the depth buffer only after the
        // scene's edges were drawn, so they can no longer hide them.
        let lineBatches = renderBatches.filter { $0.role != .modelSelection }
        drawEdgePasses(lineBatches.filter { $0.occluderScope == .scene }, mvp: mvp, encoder: encoder)
        drawEdgePasses(lineBatches.filter { $0.occluderScope == .ownEdges }, mvp: mvp, encoder: encoder)

        // STEP uses all-edges selection: highlight even overlapping/rear edges.
        // No depth writes, and no coplanar tie with the base line's .less test.
        encoder.setDepthStencilState(depthStateOverlay)
        for batch in renderBatches where batch.role == .modelSelection {
            drawBatch(batch, mvp: mvp, dashLength: batch.isDashed ? batch.dashLength : 0, encoder: encoder)
        }

        drawToolOnTop(mvp: mvp, encoder: encoder)
    }

    /// The tool is the one thing that must never be hidden: it is drawn after everything else,
    /// over a cleared depth buffer, so the stock, the toolpath, the anchor, the heightmap surface
    /// and the model can't cover any part of it. Its own faces still sort against each other.
    func drawToolOnTop(mvp: matrix_float4x4, encoder: MTLRenderCommandEncoder) {
        guard let resetBuffer = depthResetBuffer,
              renderBatches.contains(where: { $0.role == .tool && $0.solidVertexCount > 0 }) else {
            return
        }

        // Reset depth over the whole canvas with the same quad the orientation cube uses
        // (it is in clip space, so it covers whatever viewport is set; the default is the full one).
        var resetUniforms = Uniforms(modelViewProjectionMatrix: matrix_identity_float4x4, dashLength: 0)
        encoder.setRenderPipelineState(depthOnlyPipelineState)
        encoder.setDepthStencilState(depthStateAlways)
        encoder.setCullMode(.none)
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        encoder.setVertexBytes(&resetUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&resetUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(resetBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)

        // Without the blending variants (shader library problem) fall back to an opaque tool.
        guard let blended = heightmapBlendedPipelineState,
              let depthOnly = heightmapDepthOnlyPipelineState else {
            drawSolids(mvp: mvp, encoder: encoder, where: { $0 == .tool })
            return
        }

        // See-through: first the tool's depth alone, so only the surface nearest the camera is
        // left; then that surface blended over what is already on screen (the toolpaths it
        // covers), once per pixel instead of once per overlapping face. The small negative bias
        // keeps the colour pass from losing to its own pre-pass by rounding.
        drawSolids(mvp: mvp,
                   encoder: encoder,
                   where: { $0 == .tool },
                   pipeline: depthOnly,
                   depthState: depthStateVisible)
        drawSolids(mvp: mvp,
                   encoder: encoder,
                   where: { $0 == .tool },
                   pipeline: blended,
                   depthState: depthStateLessEqual,
                   alpha: toolAlpha,
                   depthBias: -1)
    }

    /// The three passes of the hidden-line render for `batches`: occluder faces (depth only),
    /// visible edges, then the hidden edges in the style each batch asks for. A later call sees
    /// the depth the earlier ones left in the buffer.
    private func drawEdgePasses(_ batches: [RenderBatch], mvp: matrix_float4x4, encoder: MTLRenderCommandEncoder) {
        guard !batches.isEmpty else {
            return
        }

        // Pass 0 — occluder faces. Depth-only, color writes off, drawn
        // before any edges so their surfaces are already in the depth
        // buffer when the edge passes run. A small depth bias pushes these
        // faces a hair farther away than they really are, so an edge lying
        // exactly on its own solid's surface reliably wins pass 1 instead
        // of z-fighting with the face it's coincident with.
        encoder.setRenderPipelineState(depthOnlyPipelineState)
        encoder.setDepthStencilState(depthStateVisible)
        encoder.setDepthBias(occluderDepthBias, slopeScale: occluderDepthBiasSlope, clamp: 0)

        for batch in batches {
            guard let occluderBuffer = batch.occluderBuffer, batch.occluderVertexCount > 0 else {
                continue
            }
            drawOccluder(occluderBuffer,
                         vertexCount: batch.occluderVertexCount,
                         offset: drawOffset(for: batch.role),
                         mvp: partMVP(mvp, for: batch.role),
                         encoder: encoder)
        }
        encoder.setDepthBias(0, slopeScale: 0, clamp: 0)
        encoder.setRenderPipelineState(pipelineState)

        // Pass 1 — visible geometry. Normal depth test, writes depth, drawn
        // however each object specifies (solid, or its own dash pattern).
        encoder.setDepthStencilState(depthStateVisible)
        for batch in batches {
            drawBatch(batch, mvp: mvp, dashLength: batch.isDashed ? batch.dashLength : 0.0, encoder: encoder)
        }

        // Pass 2 — hidden geometry. Re-draws every batch with the depth
        // test inverted, so only the portions occluded by pass 0 or pass 1
        // survive. Only stock gets the dashed technical-drawing treatment
        // here; everything else (toolpaths, tool, axes) is redrawn solid,
        // so it stays fully visible — just not dashed — wherever it's
        // behind the stock.
        if showHiddenLines {
            encoder.setDepthStencilState(depthStateHidden)

            for batch in batches {
                let dash: Float

                switch batch.hiddenLineStyle {
                    case .omitted:
                        // A model whose hidden edges are switched off: nothing behind a face.
                        continue

                    case .dotted:
                        // Fine, half-transparent dots: needs the blending pipeline.
                        encoder.setRenderPipelineState(blendedPipelineState)
                        drawBatch(batch,
                                  mvp: mvp,
                                  dashLength: batch.isDashed ? batch.dashLength : hiddenDotLength,
                                  alpha: hiddenDotAlpha,
                                  encoder: encoder)
                        encoder.setRenderPipelineState(pipelineState)
                        continue

                    case .roleDefault:
                        if batch.role == .stock {
                            dash = batch.isDashed ? batch.dashLength : hiddenLineDashLength
                        } else {
                            dash = batch.isDashed ? batch.dashLength : 0.0
                        }
                }
                drawBatch(batch, mvp: mvp, dashLength: dash, encoder: encoder)
            }
        }
    }

    /// The orientation cube: a small square viewport in one corner of the
    /// canvas showing the camera's rotation (and nothing else — no pan, no
    /// zoom), so it always says how the world is turned relative to the
    /// screen. Runs after the scene in the same encoder, in two steps:
    ///
    /// 1. Reset depth inside the corner viewport with a full-viewport quad
    ///    (depth compare `.always`, color writes off). The scene's depth
    ///    values are meaningless to the cube — without this its faces would
    ///    randomly lose to, or z-fight with, whatever the scene has behind
    ///    that corner, and the hidden-line pass would leak through.
    /// 2. Draw the cube with the ordinary depth test, so its own faces and
    ///    letters sort correctly.
    ///
    /// Viewport and scissor are both in drawable pixels with the origin at
    /// the top-left, so the size/margin (points) are scaled by the view's
    /// backing scale first. Nothing needs restoring afterwards: this is the
    /// last thing drawn, and the encoder is fresh every frame.
    func drawOrientationCube(in view: MTKView, encoder: MTLRenderCommandEncoder) {
        guard let cubeBuffer = orientationCubeBuffer, orientationCubeVertexCount > 0,
              let resetBuffer = depthResetBuffer else {
            return
        }

        let drawableSize = view.drawableSize
        let pointsWide = view.bounds.width
        let scale = pointsWide > 0 ? drawableSize.width / pointsWide : 1
        let side = (OrientationCube.size * scale).rounded()
        let inset = (OrientationCube.margin * scale).rounded()

        // Canvas too small to hold the cube plus its margins: skip it
        // rather than draw a clipped or overlapping one.
        guard side + 2 * inset <= min(drawableSize.width, drawableSize.height) else {
            return
        }

        let x: CGFloat
        let y: CGFloat

        switch OrientationCube.corner {
            case .topLeft:
                x = inset
                y = inset
            case .topRight:
                x = drawableSize.width - side - inset
                y = inset
            case .bottomLeft:
                x = inset
                y = drawableSize.height - side - inset
            case .bottomRight:
                x = drawableSize.width - side - inset
                y = drawableSize.height - side - inset
        }

        encoder.setViewport(MTLViewport(originX: Double(x), originY: Double(y),
                                        width: Double(side), height: Double(side),
                                        znear: 0, zfar: 1))
        encoder.setScissorRect(MTLScissorRect(x: Int(x), y: Int(y), width: Int(side), height: Int(side)))
        // Heightmap mode leaves back-face culling switched on for the rest
        // of the encoder; the cube's quads aren't wound for it.
        encoder.setCullMode(.none)

        // 1. Reset depth in the viewport.
        var resetUniforms = Uniforms(modelViewProjectionMatrix: matrix_identity_float4x4, dashLength: 0)
        encoder.setRenderPipelineState(depthOnlyPipelineState)
        encoder.setDepthStencilState(depthStateAlways)
        encoder.setVertexBytes(&resetUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&resetUniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(resetBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 6)

        // 2. The cube itself.
        var uniforms = Uniforms(modelViewProjectionMatrix: camera.orientationCubeMatrix(halfExtent: OrientationCube.halfExtent),
                                dashLength: 0)
        encoder.setRenderPipelineState(pipelineState)
        encoder.setDepthStencilState(depthStateVisible)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        encoder.setVertexBuffer(cubeBuffer, offset: 0, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: orientationCubeVertexCount)
    }

    /// Heightmap mode: axes still draw as ordinary wireframe and the tool
    /// as a solid (a single normal-depth pass, no occluder pre-pass and no
    /// hidden-dashed pass 2 — the shaded surface below already gives the
    /// scene a real "inside" the way the wireframe-only scene never could,
    /// so there's nothing left for the hidden-line trick to do), then the
    /// heightmap surface itself as solid shaded triangles.
    func drawHeightmapScene(mvp: matrix_float4x4, encoder: MTLRenderCommandEncoder) {
        encoder.setRenderPipelineState(pipelineState)
        encoder.setDepthStencilState(depthStateVisible)
        for batch in renderBatches where batch.role.map({ !heightmapWireframeHiddenRoles.contains($0) }) ?? true {
            drawBatch(batch, mvp: mvp, dashLength: batch.isDashed ? batch.dashLength : 0.0, encoder: encoder)
        }

        // Solid objects other than the tool (a STEP model). The tool is drawn last, on top.
        drawSolids(mvp: mvp, encoder: encoder, where: { $0 != .tool })

        if let gpuHeightmap, gpuHeightmap.isActive {
            encoder.setDepthStencilState(depthStateVisible)
            gpuHeightmap.draw(encoder: encoder,
                              mvp: mvp,
                              lightDirection: heightmapLightDirection,
                              baseColor: heightmapBaseColor,
                              ambient: heightmapAmbient,
                              depthDarkening: heightmapDepthDarkening,
                              offset: anchorOrigin)
            drawToolOnTop(mvp: mvp, encoder: encoder)
            return
        }

        guard let heightmapBatch, let heightmapPipelineState else {
            drawToolOnTop(mvp: mvp, encoder: encoder)
            return
        }

        encoder.setRenderPipelineState(heightmapPipelineState)
        encoder.setDepthStencilState(depthStateVisible)
        // Winding/culling only matter for this pass — every other batch in
        // this file draws lines, which culling doesn't affect. A fresh
        // `MTLRenderCommandEncoder` is created every frame (see `draw(in:)`
        // above), so this never leaks into the next frame's wireframe pass.
        encoder.setFrontFacing(.counterClockwise) // matches HeightmapMesh's winding — see its TODO(M3) note
        encoder.setCullMode(.back)

        var uniforms = HeightmapUniforms(modelViewProjectionMatrix: mvp,
                                         lightDirection: heightmapLightDirection,
                                         baseColor: heightmapBaseColor,
                                         ambient: heightmapAmbient,
                                         topZ: heightmapBatch.topZ,
                                         bottomZ: heightmapBatch.bottomZ,
                                         depthDarkening: heightmapDepthDarkening,
                                         offset: anchorOrigin)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<HeightmapUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<HeightmapUniforms>.stride, index: 1)
        encoder.setVertexBuffer(heightmapBatch.vertexBuffer, offset: 0, index: 0)
        encoder.drawIndexedPrimitives(type: .triangle,
                                      indexCount: heightmapBatch.indexCount,
                                      indexType: .uint32,
                                      indexBuffer: heightmapBatch.indexBuffer,
                                      indexBufferOffset: 0)

        drawToolOnTop(mvp: mvp, encoder: encoder)
    }
}
