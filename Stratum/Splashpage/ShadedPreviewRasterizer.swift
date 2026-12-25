//
//  ShadedPreviewRasterizer.swift
//  Stratum CNC
//
//  A small software renderer for the 3D project previews: lit triangles seen isometrically,
//  with a depth buffer and no edges. It needs neither Metal nor a window.
//

struct PreviewVertex: Sendable {
    let position: SIMD3<Float>
    let normal: SIMD3<Float>
}

enum ShadedPreviewRasterizer {

    /// Samples per pixel in each direction, averaged to smooth the outline.
    private static let sampling = 2
    /// Empty border around the model, as a fraction of the shorter side.
    private static let marginFraction: Float = 0.06

    // The view, as unit vectors in model space: from the (+x, -y) side, looking down.
    private static let right = normalized(SIMD3<Float>(1, 1, 0))
    private static let up = normalized(SIMD3<Float>(-1, 1, 2))
    private static let toViewer = normalized(SIMD3<Float>(1, -1, 1))
    /// From above and a little to the left, so the three visible sides differ in brightness.
    private static let light = normalized(SIMD3<Float>(0.1, -0.5, 0.85))

    /// Halfway between the light and the viewer, for the highlight on curved surfaces.
    private static let halfway = normalized(light + toViewer)

    /// Premultiplied grey RGBA rows (the card colors them after the stock), top row first,
    /// transparent around the model. `vertices` holds
    /// three corners per triangle. Nil when there is nothing to draw.
    static func render(_ vertices: [PreviewVertex], width: Int, height: Int) -> [UInt8]? {
        let count = vertices.count - vertices.count % 3
        guard count > 0, width > 0, height > 0 else {
            return nil
        }

        // Screen space: x to the right, y up, z toward the viewer
        let projected = vertices.map { vertex in
            SIMD3<Float>(dot(vertex.position, right), dot(vertex.position, up), dot(vertex.position, toViewer))
        }
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        for point in projected where isFinite(point) {
            low = low.replacing(with: point, where: point .< low)
            high = high.replacing(with: point, where: point .> high)
        }
        guard isFinite(low), isFinite(high) else {
            return nil
        }

        let wide = width * sampling
        let tall = height * sampling
        let margin = Float(min(wide, tall)) * marginFraction
        let scale = min((Float(wide) - 2 * margin) / max(high.x - low.x, 0.001),
                        (Float(tall) - 2 * margin) / max(high.y - low.y, 0.001))
        let middle = (low + high) / 2

        var depth = [Float](repeating: -.infinity, count: wide * tall)
        var shade = [Float](repeating: -1, count: wide * tall)

        for start in stride(from: 0, to: count, by: 3) {
            var x = SIMD3<Float>()
            var y = SIMD3<Float>()
            var z = SIMD3<Float>()
            var brightness = SIMD3<Float>()
            var isValid = true
            for corner in 0..<3 {
                let point = projected[start + corner]
                isValid = isValid && isFinite(point)
                x[corner] = Float(wide) / 2 + (point.x - middle.x) * scale
                y[corner] = Float(tall) / 2 - (point.y - middle.y) * scale
                z[corner] = point.z
                brightness[corner] = lit(vertices[start + corner].normal)
            }
            let area = (x[1] - x[0]) * (y[2] - y[0]) - (x[2] - x[0]) * (y[1] - y[0])
            guard isValid, abs(area) > 0.000_001 else {
                continue
            }

            let firstColumn = max(Int(x.min().rounded(.down)), 0)
            let lastColumn = min(Int(x.max().rounded(.up)), wide - 1)
            let firstRow = max(Int(y.min().rounded(.down)), 0)
            let lastRow = min(Int(y.max().rounded(.up)), tall - 1)
            guard firstColumn <= lastColumn, firstRow <= lastRow else {
                continue
            }

            for row in firstRow...lastRow {
                let py = Float(row) + 0.5
                for column in firstColumn...lastColumn {
                    let px = Float(column) + 0.5
                    // Barycentric weights; a small slack closes the seams between triangles
                    let a = ((x[1] - px) * (y[2] - py) - (x[2] - px) * (y[1] - py)) / area
                    let b = ((x[2] - px) * (y[0] - py) - (x[0] - px) * (y[2] - py)) / area
                    let c = 1 - a - b
                    guard a >= -0.0001, b >= -0.0001, c >= -0.0001 else {
                        continue
                    }
                    let weights = SIMD3<Float>(a, b, c)
                    let distance = (weights * z).sum()
                    let index = row * wide + column
                    if distance > depth[index] {
                        depth[index] = distance
                        shade[index] = (weights * brightness).sum()
                    }
                }
            }
        }

        return downsample(shade, width: width, height: height)
    }

    /// Averages the samples of each pixel; the share of samples that hit the model is its alpha.
    private static func downsample(_ shade: [Float], width: Int, height: Int) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let samples = Float(sampling * sampling)
        for row in 0..<height {
            for column in 0..<width {
                var total: Float = 0
                var hits: Float = 0
                for dy in 0..<sampling {
                    for dx in 0..<sampling {
                        let value = shade[(row * sampling + dy) * width * sampling + column * sampling + dx]
                        if value >= 0 {
                            total += value
                            hits += 1
                        }
                    }
                }
                guard hits > 0 else {
                    continue
                }
                // Premultiplied: the samples that missed the model count as black
                let grey = UInt8(min(max(total / samples, 0), 1) * 255)
                let index = (row * width + column) * 4
                for channel in 0..<3 {
                    pixels[index + channel] = grey
                }
                pixels[index + 3] = UInt8(hits / samples * 255)
            }
        }
        return pixels
    }

    private static func lit(_ normal: SIMD3<Float>) -> Float {
        var n = normalized(normal)
        // A face turned away from the viewer is only seen through a gap in the mesh
        if dot(n, toViewer) < 0 {
            n = -n
        }
        let diffuse = max(dot(n, light), 0)
        let facing = max(dot(n, toViewer), 0)
        var highlight = max(dot(n, halfway), 0)
        // To the 16th power, for a tight metallic glint
        for _ in 0..<4 {
            highlight *= highlight
        }
        return 0.36 + 0.5 * diffuse + 0.12 * facing + 0.25 * highlight
    }

    private static func dot(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> Float {
        (a * b).sum()
    }

    private static func normalized(_ v: SIMD3<Float>) -> SIMD3<Float> {
        let length = dot(v, v).squareRoot()
        guard length > 0 else {
            return v
        }
        return v / length
    }

    private static func isFinite(_ v: SIMD3<Float>) -> Bool {
        v.x.isFinite && v.y.isFinite && v.z.isFinite
    }
}
