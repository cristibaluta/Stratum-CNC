//
//  OperationGeneration.swift
//  Stratum CNC
//

import Foundation
import CoreGraphics
import StratumCAM

/// The outcome of the last "Generate" for one operation. Session-only: the
/// engine output isn't persisted, it's rebuilt from the operation settings and
/// the canvas objects.
struct OperationGeneration {

    /// Tells one run from the next, so the canvas and the panel's slider can tell
    /// "same result, still being looked at" from "a new Generate replaced it".
    let id = UUID()

    /// The settings the result was generated from, to tell when it's outdated.
    let source: OperationData
    let outcome: Result<[SC.OutputToolpath], Error>

    /// The canvas overlay for this result, built off the main thread together
    /// with the engine run so showing it is cheap. Nil on failure.
    let previewPath: CGPath?

    /// The same result flattened for the scrub slider (see `ToolpathScrubData`),
    /// built together with `previewPath`. Nil on failure, or when nothing is cut.
    var scrub: ToolpathScrubData? = nil

    /// The same cutting moves as 3D line pairs with their real Z (relative to the setup's z0, in the
    /// part's frame, see `SetupFrame.previewLines`), for the 3D view, where every pass sits at its
    /// own depth. Nil on failure, or for an angle between the faces. The side faces, which have no
    /// top-down `previewPath`, have these.
    var previewLines: [SIMD3<Float>]? = nil

    /// The corners a pocket's tool couldn't reach, as outlines for the canvas (see
    /// `ToolpathPathBuilder.restPath`). Built together with `previewPath`. Nil when there are none.
    var restPath: CGPath? = nil

    /// Rough machining time of this result, from its G-code moves and feeds (see
    /// `GCodeTimeEstimator`). Built together with `previewPath`. Nil on failure.
    var estimatedSeconds: Double? = nil

    /// A rest operation only: the pocket it is linked to, as it was when this was generated
    /// (`nil` when that pocket was gone).
    var sourceSnapshot: OperationData? = nil
    /// A rest operation only: set by `OperationGenerationStore` once the linked pocket no longer matches
    /// `sourceSnapshot`, which makes this result outdated too.
    var isLinkedSourceOutdated = false

    /// The setup's frame the result was generated in, so its preview can be rebuilt from `outcome`
    /// (see `OperationGenerationStore.rebuildPreviews`) without running the engine again.
    var frame: SetupFrame = .identity

    /// The sharp corners the pocket's tool left, for the "Create rest operation" button and
    /// the overlay. Only a pocket's result has them.
    var restCorners: [SC.RestCorner] {
        guard case .success(let outputs) = outcome else {
            return []
        }
        return outputs.flatMap(\.restCorners)
    }

    var passCount: Int {
        guard case .success(let outputs) = outcome else {
            return 0
        }
        return outputs.reduce(0) { $0 + $1.passes.count }
    }

    /// The most passes any one operation of the result has (stepdowns, or a thread's radial
    /// passes). The canvas preview draws all of them (see `ToolpathPreviewOptions.canvas2D`).
    var maxPassesPerOperation: Int {
        guard case .success(let outputs) = outcome else {
            return 0
        }
        return outputs.map { $0.passes.count }.max() ?? 0
    }

    var outputCount: Int {
        guard case .success(let outputs) = outcome else {
            return 0
        }
        return outputs.count
    }

    /// Remarks about a result that was generated successfully; they never block it.
    var warningMessages: [String] {
        guard case .success(let outputs) = outcome else {
            return []
        }
        var seen = Set<String>()

        return outputs.flatMap(\.warnings)
            .map { OperationGenerator.message(for: $0) }
            .filter { seen.insert($0).inserted }
    }

    var errorMessage: String? {
        guard case .failure(let error) = outcome else {
            return nil
        }
        return OperationGenerator.message(for: error, kind: source.options.kind, operation: source)
    }

    /// False once the operation's settings or shapes were edited after generating.
    func isCurrent(for operation: OperationData) -> Bool {
        source == operation && !isLinkedSourceOutdated
    }
}
