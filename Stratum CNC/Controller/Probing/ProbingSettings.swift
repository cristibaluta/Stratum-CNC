//
//  ProbingSettings.swift
//  Stratum CNC
//
//  What the person tunes once and rarely touches again: heights, feeds,
//  distances and the probe's ball. Persisted like `levelBeforeRun`.
//  All distances are millimeters, all feeds mm/min.
//

import Foundation

struct ProbingSettings: Codable, Equatable {

    // MARK: Travel

    /// Clearance above the stock top used for every travel move between touches.
    var safeZ = 10.0
    /// Park the probe at `parkX`/`parkY` (machine coordinates) when finished.
    var usesParkPosition = false
    var parkX = 0.0
    var parkY = 0.0

    // MARK: Touching

    /// First, fast touch.
    var searchFeed = 100.0
    /// Second, slow touch that gives the measurement.
    var measureFeed = 15.0
    /// Back-off between the two touches.
    var retractDistance = 1.5
    /// Longest probe move. A probe that has not touched after this far stops.
    var searchDistance = 20.0
    /// Fast touch, back off, slow touch. Off is quicker and less accurate.
    var usesTwoPass = true

    // MARK: Probe

    /// Which of the two probes is used. Nil until chosen (the ruby is
    /// assumed, as it works on everything).
    var hardware: ProbeHardware?
    /// Diameter of the ruby tip. (Named `ballDiameter` for the settings saved before the rod had its own.)
    var ballDiameter = 1.99
    /// Diameter of the rod probe. Optional so settings saved before it existed still decode.
    private var storedRodDiameter: Double?
    var rodDiameter: Double {
        get { storedRodDiameter ?? 2.0 }
        set { storedRodDiameter = newValue }
    }
    /// Set once the person has confirmed the ball diameter, so the dialog
    /// asks the first time instead of trusting the default.
    var hasConfirmedBallDiameter = false
    /// Probe tip versus tool tip, if the machine does not already apply it.
    var zOffset = 0.0
    /// Tool number of the probe in the tool changer (the Carvera's is T0).
    var probeTool = 0

    // MARK: Cycle

    /// How far below the stock top a side is touched.
    var edgeDepth = 3.0
    /// How far past the expected edge a side touch starts.
    var outsideClearance = 5.0
    /// Distance of the "jog here" dot from the corner.
    var startInset = 10.0
    /// Work coordinate system the result is written to: 1 = G54 … 6 = G59.
    var workCoordinateSystem = 1
    var setsZ = true
    /// Circles: touch four sides, move to the center found, and touch again.
    var refinesCircle = true

    // MARK: Derived

    /// The diameter of the probe in use: its fixed tip (the laser probe), or the rod's or the
    /// ruby's that the person entered.
    var probeDiameter: Double {
        get { probe.fixedTipDiameter ?? (probe == .metal ? rodDiameter : ballDiameter) }
        set {
            if !probe.hasEditableDiameter {
                return
            }
            if probe == .metal {
                rodDiameter = newValue
            } else {
                ballDiameter = newValue
            }
        }
    }

    var ballRadius: Double {
        probeDiameter / 2
    }

    /// The probe in use.
    var probe: ProbeHardware {
        hardware ?? .ruby
    }

    /// "G54" … "G59".
    var workCoordinateSystemName: String {
        "G\(53 + workCoordinateSystem)"
    }

    /// The depth a side touch actually uses: the setting, but always leaving
    /// at least 1 mm of the stock above the ball's lowest point so it never
    /// goes under the stock.
    func edgeDepth(forStockThickness thickness: Double) -> Double {
        min(edgeDepth, max(0.5, thickness - 1))
    }

    /// Reasons the settings can't be used for a run. Empty when fine.
    var problems: [String] {
        var result: [String] = []
        if !(1...6).contains(workCoordinateSystem) {
            result.append("The work coordinate system must be G54 to G59.")
        }
        if safeZ <= 0 {
            result.append("The safe Z must be above 0.")
        }
        if probe.hasEditableDiameter, probeDiameter <= 0 {
            result.append("The \(probe.diameterTitle.lowercased()) must be above 0.")
        }
        if searchFeed <= 0 || measureFeed <= 0 {
            result.append("The feeds must be above 0.")
        }
        if measureFeed > searchFeed {
            result.append("The measure feed should not be faster than the search feed.")
        }
        if searchDistance <= retractDistance {
            result.append("The search distance must be longer than the retract distance.")
        }
        return result
    }

    // MARK: Persistence

    static let defaultsKey = "probeSettings"

    static func load(from defaults: UserDefaults = .standard) -> ProbingSettings {
        guard let data = defaults.data(forKey: defaultsKey),
              let settings = try? JSONDecoder().decode(ProbingSettings.self, from: data)
        else {
            return ProbingSettings()
        }
        return settings
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else {
            return
        }
        defaults.set(data, forKey: Self.defaultsKey)
    }
}
