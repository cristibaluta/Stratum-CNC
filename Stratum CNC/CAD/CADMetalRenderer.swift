//
//  CADMetalRenderer.swift
//  Stratum CNC
//
//  Draws the Sketch canvas. The background is the StratumCAD demo's: a dark ground, a grid with a
//  line every 10 mm (a stronger one every 50 mm), the X axis in red and the Y axis in green.
//  With the background switched off the canvas is cleared to the neutral gray the other canvases use.
//

#if os(macOS)
import MetalKit
import simd

private struct CADVertex {
    var position: SIMD3<Float>
    var color: SIMD4<Float>
}

private struct CADUniforms {
    var modelViewProjectionMatrix: matrix_float4x4
}

private struct CADBatch {
    var buffer: MTLBuffer
    var vertexCount: Int
}

enum CADBackground {
    /// The demo's clear color.
    static let ground = MTLClearColor(red: 0.1, green: 0.11, blue: 0.13, alpha: 1)
    /// What the canvas is cleared to when the background is off.
    static let plain = MTLClearColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1)

    static let minorColor = SIMD4<Float>(0.17, 0.18, 0.21, 1)
    static let majorColor = SIMD4<Float>(0.24, 0.25, 0.29, 1)
    static let xAxisColor = SIMD4<Float>(0.7, 0.2, 0.2, 1)
    static let yAxisColor = SIMD4<Float>(0.2, 0.6, 0.2, 1)
}

@MainActor
final class CADMetalRenderer: NSObject, MTKViewDelegate {

    let device: MTLDevice
    let camera = CADCamera()
    var showsBackground = true

    private let commandQueue: MTLCommandQueue
    private let pipelineState: MTLRenderPipelineState
    private var backgroundBatches: [CADBatch] = []

    init?(metalView: MTKView) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary(),
              let vertexFunction = library.makeFunction(name: "cad_vertex_main"),
              let fragmentFunction = library.makeFunction(name: "cad_fragment_main") else {
            return nil
        }
        self.device = device
        self.commandQueue = queue

        metalView.device = device
        metalView.clearColor = CADBackground.ground

        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertexFunction
        descriptor.fragmentFunction = fragmentFunction
        descriptor.colorAttachments[0].pixelFormat = metalView.colorPixelFormat

        let vertexDescriptor = MTLVertexDescriptor()
        vertexDescriptor.attributes[0].format = .float3
        vertexDescriptor.attributes[0].offset = 0
        vertexDescriptor.attributes[0].bufferIndex = 0
        vertexDescriptor.attributes[1].format = .float4
        vertexDescriptor.attributes[1].offset = MemoryLayout<SIMD3<Float>>.stride
        vertexDescriptor.attributes[1].bufferIndex = 0
        vertexDescriptor.layouts[0].stride = MemoryLayout<CADVertex>.stride
        descriptor.vertexDescriptor = vertexDescriptor

        guard let state = try? device.makeRenderPipelineState(descriptor: descriptor) else {
            return nil
        }
        self.pipelineState = state

        super.init()
        backgroundBatches = makeBackgroundBatches()
    }

    // MARK: - Background

    /// The demo's grid, built once: minor lines, major lines, then the two axes on top.
    private func makeBackgroundBatches(extent: Float = 1000,
                                       step: Float = 10,
                                       majorEvery: Int = 5) -> [CADBatch] {

        var minor: [CADVertex] = []
        var major: [CADVertex] = []
        var axes: [CADVertex] = []

        func line(_ a: SIMD2<Float>, _ b: SIMD2<Float>, _ color: SIMD4<Float>, into array: inout [CADVertex]) {
            array.append(CADVertex(position: SIMD3(a.x, a.y, 0), color: color))
            array.append(CADVertex(position: SIMD3(b.x, b.y, 0), color: color))
        }

        let count = Int(extent / step)
        for i in -count...count where i != 0 {
            let v = Float(i) * step
            if i % majorEvery == 0 {
                line(SIMD2(v, -extent), SIMD2(v, extent), CADBackground.majorColor, into: &major)
                line(SIMD2(-extent, v), SIMD2(extent, v), CADBackground.majorColor, into: &major)
            } else {
                line(SIMD2(v, -extent), SIMD2(v, extent), CADBackground.minorColor, into: &minor)
                line(SIMD2(-extent, v), SIMD2(extent, v), CADBackground.minorColor, into: &minor)
            }
        }
        line(SIMD2(-extent, 0), SIMD2(extent, 0), CADBackground.xAxisColor, into: &axes)
        line(SIMD2(0, -extent), SIMD2(0, extent), CADBackground.yAxisColor, into: &axes)

        return [minor, major, axes].compactMap { makeBatch($0) }
    }

    /// Nil for no vertices: an empty `makeBuffer` call is invalid.
    private func makeBatch(_ vertices: [CADVertex]) -> CADBatch? {
        guard !vertices.isEmpty,
              let buffer = device.makeBuffer(bytes: vertices,
                                             length: vertices.count * MemoryLayout<CADVertex>.stride,
                                             options: .storageModeShared) else {
            return nil
        }
        return CADBatch(buffer: buffer, vertexCount: vertices.count)
    }

    // MARK: - MTKViewDelegate

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        if size.height > 0 {
            camera.aspectRatio = Float(size.width / size.height)
        }
    }

    func draw(in view: MTKView) {
        view.clearColor = showsBackground ? CADBackground.ground : CADBackground.plain

        guard let descriptor = view.currentRenderPassDescriptor,
              let commandBuffer = commandQueue.makeCommandBuffer(),
              let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else {
            return
        }
        if view.drawableSize.height > 0 {
            camera.aspectRatio = Float(view.drawableSize.width / view.drawableSize.height)
        }
        encoder.setRenderPipelineState(pipelineState)

        var uniforms = CADUniforms(modelViewProjectionMatrix: camera.matrix())
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<CADUniforms>.stride, index: 1)

        if showsBackground {
            for batch in backgroundBatches {
                encoder.setVertexBuffer(batch.buffer, offset: 0, index: 0)
                encoder.drawPrimitives(type: .line, vertexStart: 0, vertexCount: batch.vertexCount)
            }
        }

        encoder.endEncoding()
        if let drawable = view.currentDrawable {
            commandBuffer.present(drawable)
        }
        commandBuffer.commit()
    }
}
#endif
