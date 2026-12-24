//
//  Uniforms.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 16.09.2026.
//

import Foundation
import simd

struct Uniforms {
    var modelViewProjectionMatrix: matrix_float4x4
    var dashLength: Float
    /// XY offset applied to vertex position in model space, before the MVP
    /// transform — mirrors `CanvasSceneModel.xyOffset`. Zero for every batch
    /// except the toolpath, tool marker and bounding box (see
    /// `MetalRenderer.drawOffset(for:)`); everything else (stock box, axes,
    /// fixtures) always passes `.zero` here so it stays put while the job
    /// shifts.
    var offset: SIMD2<Float> = .zero
    /// Multiplies the fragment alpha. Only has a visible effect on a pipeline with blending
    /// on (`MetalRenderer.blendedPipelineState`); 1 everywhere else.
    var alpha: Float = 1
    /// Drawable size in pixels. Only read by the thick-line shader (`vertex_thick`).
    var viewport: SIMD2<Float> = .zero
    /// Line width in drawable pixels. Only read by `vertex_thick`; 0 everywhere else.
    var lineWidth: Float = 0
}

class Camera {
    var position: SIMD3<Float> = [0, 0, 150]
    var target: SIMD3<Float> = [0, 0, 0]

    var fov: Float = 90.0 * (.pi / 180.0)
    var aspectRatio: Float = 1.0
    var nearZ: Float = 0.1
    var farZ: Float = 2000.0

    /// Fixed eye-to-target distance used for the view/clip volume (see
    /// `updateMatrix`). Visible depth is `target ± viewStandoff` along the
    /// view direction — comfortably more than any job on the machine.
    /// Depth is linear in an orthographic projection, so a longer range
    /// costs no precision to speak of.
    private var viewStandoff: Float = 1000.0
    private(set) var zoomLimits: ClosedRange<Float> = 2...2000

    /// The 2D CAD canvas: where its camera starts (the view is 160 mm tall at 90° of field of view)
    /// and how far it can zoom.
    static let home2DDistance: Float = 80
    static let zoomLimits2D: ClosedRange<Float> = 0.5...5000

    /// A flat view that stays looking straight down at the XY plane (the 2D CAD canvas): orbiting
    /// and snapping to the standard views do nothing, so only the target and the zoom change.
    var isLocked2D = false

    /// Replaces the zoom limits (`distance`), for a canvas that is not framed by a fit.
    func limitZoom(to limits: ClosedRange<Float>) {
        zoomLimits = limits
        distance = min(max(distance, limits.lowerBound), limits.upperBound)
    }

    /// STEP opts in; existing 2D/controller fits keep their historic limits.
    func fit(center: SIMD3<Float>, radius: Float, aspect: Float, padding: Float = 1.3, adaptive: Bool = false) {
        guard radius.isFinite, radius > 0, aspect.isFinite, aspect > 0 else {
            return
        }
        let required = radius * padding / min(aspect, 1) / tan(fov * 0.5)
        guard required.isFinite else {
            return
        }
        if adaptive {
            viewStandoff = max(1000, radius * 2)
            farZ = viewStandoff * 2
            zoomLimits = 0.001...max(2000, required * 100)
        }
        target = center
        distance = min(max(required, zoomLimits.lowerBound), zoomLimits.upperBound)
    }

    /// Frames `content` in the part of the view that panels leave free: the model is as large as
    /// that area allows (with `margin` of air around it, 1.15 = 15%) and centred in it, not in the
    /// whole view. With a `scale` (points per mm) the zoom is that instead, still centred there.
    /// The projection is orthographic, so the model's extent along the screen's axes decides the
    /// zoom — not a bounding sphere, which makes a flat part look much smaller than it has to.
    func fit(_ content: CanvasContentExtents,
             viewSize: CGSize,
             insets: CanvasFitInsets,
             margin: Float = 1.15,
             scale: Float? = nil,
             adaptive: Bool = false) {
        let width = Float(viewSize.width), height = Float(viewSize.height)
        guard width > 0, height > 0 else {
            return
        }
        // Panels that leave (almost) nothing free are ignored rather than obeyed
        var insets = insets
        let freeWidth = width - Float(insets.left + insets.right)
        let freeHeight = height - Float(insets.top + insets.bottom)
        if freeWidth < width * 0.25 || freeHeight < height * 0.25 {
            insets = CanvasFitInsets()
        }
        let visibleWidth = width - Float(insets.left + insets.right)
        let visibleHeight = height - Float(insets.top + insets.bottom)

        let center = (content.min + content.max) * 0.5
        let radius = max(simd_length(content.max - content.min) * 0.5, 0.001)
        // A line or a point still needs a finite zoom
        let floorSize = radius * 0.02
        let modelWidth = max(content.right.upperBound - content.right.lowerBound, floorSize)
        let modelHeight = max(content.up.upperBound - content.up.lowerBound, floorSize)

        let pointsPerUnit = scale ?? min(visibleWidth / (modelWidth * margin),
                                         visibleHeight / (modelHeight * margin))
        guard pointsPerUnit.isFinite, pointsPerUnit > 0 else {
            return
        }
        let required = height / (2 * tan(fov * 0.5) * pointsPerUnit)
        guard required.isFinite else {
            return
        }
        if adaptive {
            viewStandoff = max(1000, radius * 2)
            farZ = viewStandoff * 2
            zoomLimits = 0.001...max(2000, required * 100)
        }

        // The model's middle belongs at the middle of the free area: a little right of the view's
        // centre when the left panels are wider, and so on. The target is what sits at the view's centre.
        let sideShift = Float(insets.left - insets.right) * 0.5
        let upShift = Float(insets.bottom - insets.top) * 0.5
        let rightMid = (content.right.lowerBound + content.right.upperBound) * 0.5
        let upMid = (content.up.lowerBound + content.up.upperBound) * 0.5
        target = center
            + right * ((rightMid - simd_dot(center, right)) - sideShift / pointsPerUnit)
            + up * ((upMid - simd_dot(center, up)) - upShift / pointsPerUnit)
        distance = min(max(required, zoomLimits.lowerBound), zoomLimits.upperBound)
    }

    /// Which way the camera faces, as a rotation of world space: its
    /// columns are the camera's right, up and back (target → eye) directions
    /// in world coordinates. Identity is the default view — straight down
    /// the Z axis onto the XY plane, X to the right, Y up the screen.
    ///
    /// A quaternion rather than yaw/pitch angles because yaw/pitch around a
    /// fixed up axis can only produce views with world Y up on screen: no
    /// side view could ever have Z (the machine's vertical) pointing up.
    var orientation = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)

    /// The machine's vertical. Orbiting turns the world around this axis, so
    /// Z stays up on screen (see `preferredTurntableAxis(for:)`).
    static let machineUp = SIMD3<Float>(0, 0, 1)

    /// The world axis `orbit` spins around for horizontal movement.
    /// Vertical movement tilts around the camera's own X axis and stops when
    /// the camera would tip past this axis, so the view never rolls upside
    /// down.
    ///
    /// This is the machine's Z axis, including from the top view. It used to
    /// be the screen's "up" at the moment the view was set — world Y for the
    /// top view — which made every orbit from the top a rotation around Y:
    /// yaw and pitch each moved the camera, but the roll of the result was
    /// then fixed by the two of them, so views with Z up on screen and both
    /// X and Y sides showing (e.g. -X, -Y, +Z) simply couldn't be reached.
    var turntableAxis = Camera.machineUp

    /// Which axis to orbit around for a camera that's facing `q`: the
    /// machine's Z, unless that would be wrong for this pose —
    ///  - upside-down relative to Z: keep the screen's own up, so the view
    ///    stays consistent instead of jumping upright on the first tilt;
    ///  - camera-right parallel to Z (a view rolled onto its side): tilting
    ///    would just spin around Z again and never leave that plane, so
    ///    again use the screen's up.
    /// Every standard view, and everything orbiting from one, gets Z.
    static func preferredTurntableAxis(for q: simd_quatf) -> SIMD3<Float> {
        let screenUp = q.act(SIMD3<Float>(0, 1, 0))
        let screenRight = q.act(SIMD3<Float>(1, 0, 0))
        let upright = simd_dot(screenUp, machineUp) >= -1e-4
        let rolledSideways = abs(simd_dot(screenRight, machineUp)) > 0.999
        return upright && !rolledSideways ? machineUp : screenUp
    }

    var distance: Float = 20.0

    /// The camera's right / up / back (target → eye) directions in world space.
    var right: SIMD3<Float> {
        orientation.act(SIMD3<Float>(1, 0, 0))
    }
    var up: SIMD3<Float> {
        orientation.act(SIMD3<Float>(0, 1, 0))
    }
    var back: SIMD3<Float> {
        orientation.act(SIMD3<Float>(0, 0, 1))
    }

    /// The camera's right/up basis vectors in world space, for the current orientation.
    /// These match the view-space x/y axes computed in `matrix_look_at`.
    private func basisVectors() -> (right: SIMD3<Float>, up: SIMD3<Float>) {
        (right, up)
    }

    /// Turntable orbit: `yaw` spins the scene around `turntableAxis`,
    /// `pitch` tilts it around the camera's own X axis (both in radians).
    ///
    /// From the top view the tilt only goes one way (toward the front) — the
    /// same stop a turntable has at straight-up/straight-down; spin 180° first
    /// to tilt toward the back.
    func orbit(yaw: Float, pitch: Float) {
        guard !isLocked2D else {
            return
        }
        var q = orientation
        if yaw != 0 {
            q = simd_mul(simd_quatf(angle: yaw, axis: turntableAxis), q)
        }
        if pitch != 0 {
            // Tilting by φ moves the camera's up vector to
            //   cos φ · up + sin φ · back,
            // so its height along the turntable axis is A·cos φ + B·sin φ.
            // That stays ≥ 0 (camera not upside down) for φ within ±90° of
            // φ0 = atan2(B, A) — clamp to that range, which lands exactly on
            // the straight-up/down pose instead of stopping short of it.
            let a = simd_dot(q.act(SIMD3<Float>(0, 1, 0)), turntableAxis)
            let b = simd_dot(q.act(SIMD3<Float>(0, 0, 1)), turntableAxis)
            var tilt = pitch
            if (a * a + b * b).squareRoot() > 1e-6 {
                let centre = atan2(b, a)
                tilt = min(max(tilt, centre - .pi / 2), centre + .pi / 2)
            }
            q = simd_mul(q, simd_quatf(angle: tilt, axis: SIMD3<Float>(1, 0, 0)))
        }
        // Re-normalize so rounding error from thousands of small rotations
        // can't accumulate into a skewed view.
        orientation = simd_normalize(q)
    }

    /// Like `orbit(yaw:pitch:)`, but around `pivot` (a point in the world) instead of the target:
    /// the scene turns about the pivot, which stays where it is on screen. The target moves with
    /// it, so it keeps its place relative to the pivot as seen from the camera.
    func orbit(yaw: Float, pitch: Float, around pivot: SIMD3<Float>) {
        guard !isLocked2D else {
            return
        }
        let offset = target - pivot
        let a = simd_dot(offset, right)
        let b = simd_dot(offset, up)
        let c = simd_dot(offset, back)
        orbit(yaw: yaw, pitch: pitch)
        target = pivot + right * a + up * b + back * c
    }

    /// Jumps to one of the six standard views, keeping the current target
    /// and zoom.
    func snap(to view: StandardView) {
        guard !isLocked2D else {
            return
        }
        orientation = view.orientation
        turntableAxis = Camera.preferredTurntableAxis(for: orientation)
    }

    /// Looks at the target from `eye` (a direction from the target toward the camera), with the
    /// machine's Z up on screen. Keeps the current target and zoom. `eye` must not be vertical:
    /// use `snap(to: .top)` for that.
    func setView(eye: SIMD3<Float>) {
        guard !isLocked2D else {
            return
        }
        let back = simd_normalize(eye)
        let right = simd_normalize(simd_cross(Camera.machineUp, back))
        let screenUp = simd_cross(back, right)
        orientation = simd_quatf(simd_float3x3(columns: (right, screenUp, back)))
        turntableAxis = Camera.preferredTurntableAxis(for: orientation)
    }

    /// The standard view whose eye direction the camera is closest to. Snapping to it changes
    /// the least: from a free orbit it is the face most turned toward the viewer.
    var nearestStandardView: StandardView {
        StandardView.allCases.max {
            simd_dot(back, $0.eye) < simd_dot(back, $1.eye)
        } ?? .top
    }

    /// The faces "Snap to Face" can reach: all but the bottom, which is deliberately left out.
    private static let snappableFaces: [StandardView] = [.top, .front, .back, .left, .right]

    /// The snappable face the camera is closest to, i.e. the one most turned toward the viewer.
    /// Looking from below, that is the side face nearest to the view.
    private var nearestSnappableFace: StandardView {
        Camera.snappableFaces.max {
            simd_dot(back, $0.eye) < simd_dot(back, $1.eye)
        } ?? .top
    }

    /// Whether the camera is on a face for all practical purposes: within a few degrees of
    /// one. From there a swipe takes a quarter turn to the next face, and the small tilt it
    /// started with is corrected on the way (see `snapToFace(forSwipe:_:)`).
    private var isNearAFace: Bool {
        simd_dot(back, nearestSnappableFace.eye) > cos(8 * Float.pi / 180)
    }

    /// "Snap to Face": takes the view to the next face in the direction of an Option+swipe
    /// (see `MetalCanvasView.Coordinator.performViewSnap`).
    ///
    /// On a face (or within a few degrees of one) this tumbles the model exactly 90° toward the
    /// swipe, composed onto whatever the orientation already is, and then removes the tilt the
    /// view started with, so it lands exactly on the face. From Top:
    ///  - swipe up    → the front face (-Y), Z up the screen
    ///  - swipe down  → the back face (+Y), turned over about the screen's X
    ///                  axis, so Z points down the screen — upside down
    ///  - swipe right → the -X face, turned about the screen's Y axis
    ///  - swipe left  → the +X face
    ///
    /// The turns are about the *screen's own* axes — the model follows the
    /// fingers like a trackball — and never about world Z. World Z was
    /// tried for the horizontal swipe, but from Top that just spins the
    /// view in place instead of reaching the X faces. Nothing corrects the
    /// roll afterwards either: the twist a path took to get to a face
    /// carries forward, as when turning a real object over. From a view
    /// with Z up on screen (front, back, left, right) a horizontal swipe
    /// still lands on the next side with Z up.
    ///
    /// From a free orbit, in between faces, it snaps to the first face the swipe's direction
    /// leads to, with that face's standard orientation. If the swipe leads to none (looking
    /// from below), it snaps to the nearest face.
    ///
    /// Refuses a swipe that would land on the excluded bottom face,
    /// leaving the view unchanged.
    ///
    /// - Parameters:
    ///   - dx: horizontal scroll delta, positive = fingers moving right.
    ///   - dy: vertical scroll delta, positive = fingers moving down.
    func snapToFace(forSwipe dx: Float, _ dy: Float) {
        guard !isLocked2D else {
            return
        }
        // Where the eye moves to: a swipe to the right brings the screen's right side round to
        // face you, a swipe down the screen's lower side.
        let screenRight = orientation.act(SIMD3<Float>(1, 0, 0))
        let screenUp = orientation.act(SIMD3<Float>(0, 1, 0))
        let direction: SIMD3<Float>
        if abs(dx) > abs(dy) {
            direction = dx > 0 ? screenRight : -screenRight
        } else {
            direction = dy > 0 ? -screenUp : screenUp
        }

        guard isNearAFace else {
            // The first face along the swipe: the smallest turn toward `direction` that gets
            // to one. Faces that aren't ahead of the view in that direction don't count.
            let target = Camera.snappableFaces
                .compactMap { face -> (face: StandardView, turn: Float)? in
                    let along = simd_dot(face.eye, direction)
                    guard along > 0.05 else {
                        return nil
                    }
                    return (face, atan2(along, simd_dot(face.eye, back)))
                }
                .min { $0.turn < $1.turn }?
                .face
            snap(to: target ?? nearestSnappableFace)
            return
        }

        var q = orientation
        if abs(dx) > abs(dy) {
            let angle: Float = dx > 0 ? .pi / 2 : -.pi / 2
            q = simd_mul(q, simd_quatf(angle: angle, axis: SIMD3<Float>(0, 1, 0)))
        } else {
            let angle: Float = dy > 0 ? .pi / 2 : -.pi / 2
            q = simd_mul(q, simd_quatf(angle: angle, axis: SIMD3<Float>(1, 0, 0)))
        }
        q = simd_normalize(q)

        // The face this lands near. Refuse the excluded bottom face.
        let newBack = q.act(SIMD3<Float>(0, 0, 1))
        guard let face = StandardView.allCases.max(by: {
            simd_dot(newBack, $0.eye) < simd_dot(newBack, $1.eye)
        }), face != .bottom else {
            return
        }

        // Turn the small leftover tilt away, keeping the roll, so it lands exactly on the face.
        q = simd_normalize(simd_mul(simd_quatf(from: newBack, to: face.eye), q))

        orientation = q
        turntableAxis = Camera.preferredTurntableAxis(for: q)
    }

    /// Changes `distance` (zoom level) while keeping the world point currently under
    /// `ndc` fixed on screen, instead of zooming around `target`.
    /// - Parameter ndc: screen position in normalized device coords, -1...1,
    ///   where (0,0) is the screen center, +1 is right/top.
    func zoom(to newDistance: Float, towards ndc: SIMD2<Float>) {
        let oldHalfHeight = distance * tan(fov * 0.5)
        let oldHalfWidth = oldHalfHeight * aspectRatio

        let newHalfHeight = newDistance * tan(fov * 0.5)
        let newHalfWidth = newHalfHeight * aspectRatio

        let (right, camUp) = basisVectors()
        target += right * (ndc.x * (oldHalfWidth - newHalfWidth))
                + camUp * (ndc.y * (oldHalfHeight - newHalfHeight))

        distance = newDistance
    }

    /// The inverse of what `zoom(to:towards:)` does inline: the world point
    /// that sits under `ndc` on screen, on the plane `z == planeZ` (the
    /// default, z = 0, is where all of CAM's geometry lives).
    ///
    /// The projection is orthographic, so every screen point is a ray
    /// parallel to the view direction; this finds the point on the focal
    /// plane under `ndc`, then slides it along that direction until it
    /// reaches `planeZ`. From the top view that's just `target` plus the
    /// screen offset; from a side view (`back.z == 0`) the ray never meets
    /// the plane and this returns `nil`.
    /// - Parameter ndc: same convention as `zoom(to:towards:)` — -1...1,
    ///   (0,0) the screen center, +1 right/top.
    func worldPoint(atScreenNDC ndc: SIMD2<Float>, planeZ: Float = 0) -> SIMD3<Float>? {
        let halfHeight = distance * tan(fov * 0.5)
        let halfWidth = halfHeight * aspectRatio

        let onFocalPlane = target + right * (ndc.x * halfWidth) + up * (ndc.y * halfHeight)

        let backZ = back.z
        guard abs(backZ) > 1e-6 else {
            return nil
        }
        let slide = (onFocalPlane.z - planeZ) / backZ
        return onFocalPlane - back * slide
    }

    /// Slides `target` in the view plane so the scene follows the pointer
    /// 1:1 on screen, at any zoom level.
    /// - Parameters:
    ///   - translation: pointer/scroll movement in view points (x right, y
    ///     in the same sign convention the caller already uses).
    ///   - viewportHeight: height of the view in the same points.
    func pan(by translation: SIMD2<Float>, viewportHeight: Float) {
        // The view spans `2 * distance * tan(fov/2)` world units vertically
        // (orthographic — see `updateMatrix`), so one point on screen is
        // that divided by the viewport height. Scaling by this rather than
        // a constant is what keeps the pan speed independent of zoom.
        let worldPerPoint = 2 * distance * tan(fov * 0.5) / viewportHeight
        let (right, camUp) = basisVectors()
        target -= right * (translation.x * worldPerPoint)
                + camUp * (translation.y * worldPerPoint)
    }

    func updateMatrix() -> matrix_float4x4 {
        // The projection is orthographic, so `distance` only sets the zoom
        // (via the half extents below) — it has no effect on how big things
        // look. The eye's real distance from `target` only decides which
        // slice of depth survives clipping, and tying it to the zoom level
        // was the bug: zoomed in to a few mm, everything more than that far
        // toward the camera from `target` — the near side of the scene once
        // it's tilted, i.e. center-of-screen to bottom — fell behind the
        // near plane and vanished. So the eye sits at a fixed standoff and
        // the clip range is centered on `target`: `viewStandoff` of depth
        // either side of it.
        let eye = target + back * viewStandoff
        let view = matrix_look_at(eye: eye, target: target, up: up)

        let halfHeight = distance * tan(fov * 0.5)
        let halfWidth = halfHeight * aspectRatio

        let proj = matrix_orthographic(left: -halfWidth, right: halfWidth,
                                       bottom: -halfHeight, top: halfHeight,
                                       nearZ: nearZ, farZ: farZ)

        return simd_mul(proj, view)
    }

    /// MVP for the orientation cube (see `OrientationCube` and
    /// `MetalRenderer.drawOrientationCube`): only the camera's *rotation*,
    /// none of its target/zoom, so the cube sits still in its corner and
    /// just turns the way the world turns.
    ///
    /// The rotation part is the same one `matrix_look_at` builds — its rows
    /// are the camera's right/up/back in world space, so a world direction
    /// comes out as (right·v, up·v, back·v) — followed by a fixed push
    /// `distance` in front of the camera and a square orthographic
    /// projection. `halfExtent` is the half-size of the visible square in
    /// cube units; it has to exceed the cube's corner radius (√3 ≈ 1.73 for
    /// a cube of half-size 1) or corners get clipped at some angles.
    func orientationCubeMatrix(halfExtent: Float, distance: Float = 5) -> matrix_float4x4 {
        let r = right
        let u = up
        let b = back
        let rotationAndPush = matrix_float4x4(
            SIMD4<Float>(r.x, u.x, b.x, 0),
            SIMD4<Float>(r.y, u.y, b.y, 0),
            SIMD4<Float>(r.z, u.z, b.z, 0),
            SIMD4<Float>(0, 0, -distance, 1)
        )
        let proj = matrix_orthographic(left: -halfExtent, right: halfExtent,
                                       bottom: -halfExtent, top: halfExtent,
                                       nearZ: distance - 2.5, farZ: distance + 2.5)
        return simd_mul(proj, rotationAndPush)
    }

    private func matrix_look_at(eye: SIMD3<Float>, target: SIMD3<Float>, up: SIMD3<Float>) -> matrix_float4x4 {
        let z = simd_normalize(eye - target)
        let x = simd_normalize(simd_cross(up, z))
        let y = simd_cross(z, x)

        let t = SIMD3<Float>(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye))

        return matrix_float4x4(
            SIMD4<Float>(x.x, y.x, z.x, 0),
            SIMD4<Float>(x.y, y.y, z.y, 0),
            SIMD4<Float>(x.z, y.z, z.z, 0),
            SIMD4<Float>(t.x, t.y, t.z, 1)
        )
    }

    private func matrix_perspective(fovY: Float, aspect: Float, nearZ: Float, farZ: Float) -> matrix_float4x4 {
        let yScale = 1 / tan(fovY * 0.5)
        let xScale = yScale / aspect
        let zScale = farZ / (nearZ - farZ)
        let zOffset = (nearZ * farZ) / (nearZ - farZ)

        return matrix_float4x4(
            SIMD4<Float>(xScale, 0, 0, 0),
            SIMD4<Float>(0, yScale, 0, 0),
            SIMD4<Float>(0, 0, zScale, -1),
            SIMD4<Float>(0, 0, zOffset, 0)
        )
    }

    private func matrix_orthographic(left: Float,
                                     right: Float,
                                     bottom: Float,
                                     top: Float,
                                     nearZ: Float,
                                     farZ: Float) -> matrix_float4x4 {
        let xScale = 2 / (right - left)
        let yScale = 2 / (top - bottom)
        let zScale = 1 / (farZ - nearZ)
        let xOffset = -(right + left) / (right - left)
        let yOffset = -(top + bottom) / (top - bottom)
        let zOffset = -nearZ * zScale

        return matrix_float4x4(
            SIMD4<Float>(xScale, 0, 0, 0),
            SIMD4<Float>(0, yScale, 0, 0),
            SIMD4<Float>(0, 0, -zScale, 0),
            SIMD4<Float>(xOffset, yOffset, zOffset, 1)
        )
    }
}
