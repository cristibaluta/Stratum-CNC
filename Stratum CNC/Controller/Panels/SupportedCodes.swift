//
//  SupportedCodes.swift
//  Stratum CNC
//
//  The codes the Carvera firmware supports, as listed on https://wiki.makera.com/en/supported-codes.
//  Shown in the command palette's G Codes, M Codes and Console tabs.
//

import Foundation

struct SupportedCode: Identifiable {
    let code: String
    let description: String
    let example: String

    var id: String { code }
}

enum PaletteTab: String, CaseIterable, Identifiable {
    case commands = "Commands"
    case gCodes = "G Codes"
    case mCodes = "M Codes"
    case console = "Console"

    var id: String { rawValue }

    var codes: [SupportedCode] {
        switch self {
            case .commands: return []
            case .gCodes: return SupportedCodes.gCodes
            case .mCodes: return SupportedCodes.mCodes
            case .console: return SupportedCodes.consoleCommands
        }
    }
}

enum SupportedCodes {

    static let gCodes: [SupportedCode] = [
        SupportedCode(code: "G0", description: "Move to the given coordinates. It is used to go to a new area without cutting, it is also called a “rapid” move. Note that the F parameter can be used here and is remembered by subsequent commands", example: "G0 X10 Y5 F100"),
        SupportedCode(code: "G1", description: "Move to the given coordinates, see above for the difference with G0. Takes the same F parameter as G0", example: "G1 X20 Y2.3 F200"),
        SupportedCode(code: "G2", description: "Clockwise circular motion: go to point with coordinates XYZ while rotating around point with relative coordinates IJ", example: "G2 X10 J5"),
        SupportedCode(code: "G3", description: "Counter-clockwise motion: see above", example: "G3 Y5 X10 I2"),
        SupportedCode(code: "G4", description: "Dwell P<seconds>", example: "G4 P1"),
        SupportedCode(code: "G10", description: "Set workspace coordinates (LinuxCNC coordinate systems, G10 L2)", example: "G10 L2 P1 X0"),
        SupportedCode(code: "G17", description: "Select XYZ plane (command is modal)", example: "G17"),
        SupportedCode(code: "G18", description: "Select XZY plane (command is modal)", example: "G18"),
        SupportedCode(code: "G19", description: "Select YZX plane (command is modal)", example: "G19"),
        SupportedCode(code: "G20", description: "Inch mode: passed coordinates will be considered as inches, so internally translated to millimeters", example: "G20"),
        SupportedCode(code: "G21", description: "Millimeter mode (default): passed coordinates will be considered as millimeters", example: "G21"),
        SupportedCode(code: "G28", description: "Go to the clearance position on the Carvera", example: "G28"),
        SupportedCode(code: "G32", description: "Probes the grid and turns the compensation on; this remains in effect until reset or M370. X and Y are the start position, A and B are the width and length, I and J are the grid size, H is the height", example: "G32 R1 X0 Y0 A10 B10 H2"),
        SupportedCode(code: "G38", description: "Standard probe commands (G38.2 to G38.5)", example: "G38.2 Z-10"),
        SupportedCode(code: "G53", description: "Must be on a line by itself or the first G code on a line; the directly following G0/G1 will be executed in MCS coordinates", example: "G53 G0 X0 Y0"),
        SupportedCode(code: "G54", description: "Use workspace coordinates (G54 to G59.3)", example: "G54"),
        SupportedCode(code: "G90", description: "Absolute mode (default) (command is modal)", example: "G90"),
        SupportedCode(code: "G91", description: "Relative mode (command is modal)", example: "G91"),
        SupportedCode(code: "G92", description: "Set global workspace coordinate system to specified coordinates", example: "G92 X0 Y0 Z0"),
        SupportedCode(code: "G92.1", description: "Clear the G92 offsets", example: "G92.1"),
        SupportedCode(code: "G92.4", description: "Manually set homing (MCS) for XYZ", example: "G92.4 X0 Y0 Z0")
    ]

    static let mCodes: [SupportedCode] = [
        SupportedCode(code: "M3", description: "Starts the spindle. The S parameter sets the speed in rotations per minute", example: "M3 S5000"),
        SupportedCode(code: "M5", description: "Stops the spindle", example: "M5"),
        SupportedCode(code: "M6", description: "Auto tool change, T0 indicates wireless probe, T-1 indicates None", example: "M6 T1"),
        SupportedCode(code: "M7", description: "Starts the airflow", example: "M7"),
        SupportedCode(code: "M9", description: "Stops the airflow", example: "M9"),
        SupportedCode(code: "M30", description: "End of the program, no action on the Carvera", example: "M30"),
        SupportedCode(code: "M105", description: "Read the current spindle temperature", example: "M105"),
        SupportedCode(code: "M220", description: "S<factor in percent> - set feed speed factor override percentage", example: "M220 S50"),
        SupportedCode(code: "M223", description: "S<factor in percent> - set spindle speed factor override percentage", example: "M223 S80"),
        SupportedCode(code: "M321", description: "Enter the laser mode. The machine will drop the current tool automatically and calibrate the spindle collet (to set the laser offset to the working surface)", example: "M321"),
        SupportedCode(code: "M322", description: "Exit the laser mode", example: "M322"),
        SupportedCode(code: "M323", description: "Enter the laser test mode, the laser module will be supplied a very low power, usually used for re-focusing the laser", example: "M323"),
        SupportedCode(code: "M324", description: "Exit the laser test mode", example: "M324"),
        SupportedCode(code: "M325", description: "S<factor in percent> - set laser power factor override percentage", example: "M325 S50"),
        SupportedCode(code: "M331", description: "Turn on the auto vacuum mode: the vacuum is turned on automatically when the spindle is running and turned off when it is not", example: "M331"),
        SupportedCode(code: "M332", description: "Turn off the auto vacuum mode", example: "M332"),
        SupportedCode(code: "M370", description: "Clears the auto bed levelling data and disables the compensation until G32 is run again", example: "M370"),
        SupportedCode(code: "M375.1", description: "Display the current bed leveling grid data in the MDI window", example: "M375.1"),
        SupportedCode(code: "M482.4", description: "Retrieve device MAC address", example: "M482.4"),
        SupportedCode(code: "M482.5", description: "Retrieve device IP address", example: "M482.5"),
        SupportedCode(code: "M490", description: "Execute the ATC homing process; homing is executed automatically when issuing M490.1 or M490.2 if needed", example: "M490"),
        SupportedCode(code: "M490.1", description: "Tightens the spindle collet to secure a new tool in the spindle", example: "M490.1"),
        SupportedCode(code: "M490.2", description: "Loosens the spindle collet and drops the current milling bit", example: "M490.2"),
        SupportedCode(code: "M491", description: "Execute a calibration; the TLO (tool length offset) for the current tool will be reset", example: "M491"),
        SupportedCode(code: "M497", description: "Set the status of automatic tool change. Subcode 1: drop tool, 2: pick tool, 3: calibrate, 4: margin, 5: Z probe, 6: autolevel, 7: done, 0: none", example: "M497.1"),
        SupportedCode(code: "M600", description: "Pauses the machine and waits for a resume command to continue", example: "M600"),
        SupportedCode(code: "M801", description: "Turn on the internal vacuum (Carvera). The S parameter sets the power of the vacuum (S100 = 100%)", example: "M801 S100"),
        SupportedCode(code: "M802", description: "Turn off the internal vacuum (Carvera)", example: "M802"),
        SupportedCode(code: "M811", description: "Turn on the spindle cooling fan. The S parameter sets the power of the fan", example: "M811 S100"),
        SupportedCode(code: "M812", description: "Turn off the spindle cooling fan", example: "M812"),
        SupportedCode(code: "M821", description: "Turn on the light", example: "M821"),
        SupportedCode(code: "M822", description: "Turn off the light", example: "M822"),
        SupportedCode(code: "M831", description: "Turn on the tool detector sensor laser", example: "M831"),
        SupportedCode(code: "M832", description: "Turn off the tool detector sensor laser", example: "M832"),
        SupportedCode(code: "M841", description: "Turn on the wireless probe charging power", example: "M841"),
        SupportedCode(code: "M842", description: "Turn off the wireless probe charging power", example: "M842"),
        SupportedCode(code: "M851", description: "Turn on the extended port power. The S parameter sets the PWM output of the port, such as the suction power (S50 = 50%)", example: "M851 S50"),
        SupportedCode(code: "M852", description: "Turn off the extended port power", example: "M852"),
        SupportedCode(code: "M861", description: "Turn on the beep (only for Carvera Air)", example: "M861"),
        SupportedCode(code: "M862", description: "Turn off the beep (only for Carvera Air)", example: "M862")
    ]

    /// Console commands the Carvera firmware modified or added on top of Smoothieware.
    static let consoleCommands: [SupportedCode] = [
        SupportedCode(code: "ap", description: "Enable/disable or change the password for the WiFi Access Point.\n'ap ssid xxxx' (change AP name)\n'ap password xxxx' (set password)\n'ap disable' (disable AP)\n'ap enable' (enable AP)", example: "ap xxxx"),
        SupportedCode(code: "goto", description: "Resume a job from a certain line. Open the job and start it normally. When it begins to execute, pause it. Once it is paused, input goto XXXX in the MDI window and the job jumps to that line. Hit resume to continue.\nBe very careful about the Z height and avoid collisions; you can lift the Z a bit after pausing the job.", example: "goto xxxx"),
        SupportedCode(code: "time", description: "Retrieve the current time of the control board, displayed in timestamp format", example: "time"),
        SupportedCode(code: "version", description: "Retrieve the current firmware version", example: "version"),
        SupportedCode(code: "wlan", description: "Connect/disconnect or scan the WiFi network.\n'wlan' (scan WiFi)\n'wlan ssid password' (connect to a certain WiFi AP)\n'wlan -d' (disconnect from WiFi AP)", example: "wlan xxxx"),
        SupportedCode(code: "check_4th", description: "Check the functionality of the 4th axis module (harmonic drive version) on the Carvera and Carvera Air. Checks the rotation limits of the module (Carvera & Carvera Air).\nAlso: 'enable_4th' enables the module, 'disable_4th' disables it (Carvera only).", example: "check_4th"),
        SupportedCode(code: "beep", description: "Enable or disable the beep tone played on the Carvera Air.\n'config-set sd switch.beep.enable false' (disable the tone)\n'config-set sd switch.beep.enable true' (enable the tone)\nReset the machine after running these commands for the change to take effect.", example: "config-set sd switch.beep.enable false")
    ]
}
