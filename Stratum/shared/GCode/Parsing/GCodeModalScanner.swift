//
//  GCodeModalScanner.swift
//  Stratum CNC
//
//  Created by Cristian Baluta on 29.11.2026.
//

import Foundation

/// Reads a program line by line and keeps a `GCodeModalState`.
struct GCodeModalScanner {

    private(set) var state = GCodeModalState()
    /// Highest Z the program ever moves to, in millimeters: its retract /
    /// clearance height.
    private(set) var maxZ: Double?
    private var pendingTool: Int?

    mutating func apply(_ text: String) {
        let words = Self.words(in: text)
        guard !words.isEmpty else {
            return
        }

        var axes: [Character: Double] = [:]
        var machineCoordinates = false
        var positionLost = false

        // A tool word counts for an M6 on the same line whichever comes first.
        let lineTool = words.first(where: { $0.letter == "T" }).map { Int($0.value) }
        if let lineTool {
            pendingTool = lineTool
        }

        for word in words {
            switch word.letter {
            case "G":
                applyG(word.value, machineCoordinates: &machineCoordinates, positionLost: &positionLost)
            case "M":
                applyM(word.value)
            case "F":
                state.feed = word.value
            case "S":
                state.spindleSpeed = word.value
            case "X", "Y", "Z":
                axes[word.letter] = word.value
            default:
                break
            }
        }

        if positionLost {
            state.x = nil
            state.y = nil
            state.z = nil
            return
        }
        // `G53` moves in machine coordinates and says nothing about work position.
        guard !machineCoordinates else {
            return
        }

        let scale = state.units.scaleToMillimeters

        for (axis, value) in axes {
            let scaled = value * scale
            guard scaled.isFinite else {
                continue
            }
            switch axis {
                case "X":
                    state.x = Self.moved(state.x, to: scaled, absolute: state.absolute)
                case "Y":
                    state.y = Self.moved(state.y, to: scaled, absolute: state.absolute)
                default:
                    state.z = Self.moved(state.z, to: scaled, absolute: state.absolute)
                    if let z = state.z {
                        maxZ = max(maxZ ?? z, z)
                    }
            }
        }
    }

    private static func moved(_ current: Double?, to value: Double, absolute: Bool) -> Double? {
        if absolute {
            return value
        }
        // A relative move from an unknown position is still unknown.
        return current.map { $0 + value }
    }

    private mutating func applyG(_ value: Double,
                                 machineCoordinates: inout Bool,
                                 positionLost: inout Bool) {

        guard value == value.rounded() else {
            return
        } // G54.1, G92.1, ...

        switch Int(value) {
            case 0, 1, 2, 3: state.motion = Int(value)
            case 17, 18, 19: state.plane = Int(value)
            case 20: state.units = .inches
            case 21: state.units = .millimeters
            case 53: machineCoordinates = true
            case 54...59: state.workspace = Int(value)
            case 80: state.motion = nil
            case 81...89:
                state.motion = nil
                addWarning("The program uses a canned cycle (G\(Int(value))); it is not replayed on resume.")
            case 90: state.absolute = true
            case 91: state.absolute = false
            case 28, 30:
                positionLost = true
            case 92:
                positionLost = true
                addWarning("The program shifts the coordinate system with G92.")
            default: break
        }
    }

    private mutating func applyM(_ value: Double) {
        guard value == value.rounded() else {
            return
        }
        switch Int(value) {
            case 3: state.spindle = .clockwise
            case 4: state.spindle = .counterClockwise
            case 5: state.spindle = .off
            case 6:
                if let pendingTool {
                    state.tool = pendingTool
                }
            case 7, 8: state.airflow = true
            case 9: state.airflow = false
            default: break
        }
    }

    private mutating func addWarning(_ message: String) {
        if !state.warnings.contains(message) {
            state.warnings.append(message)
        }
    }

    // MARK: - Reading words

    struct Word: Equatable {
        let letter: Character
        let value: Double
    }

    /// Letter + number pairs of a line, comments removed. Words need no
    /// separator between them ("T1M6", "G0X10Y5").
    static func words(in text: String) -> [Word] {
        let characters = Array(stripComments(text).uppercased())
        var result: [Word] = []
        var i = 0

        while i < characters.count {
            let letter = characters[i]
            guard letter.isLetter else {
                i += 1
                continue
            }
            i += 1
            while i < characters.count, characters[i] == " " || characters[i] == "\t" {
                i += 1
            }

            var number = ""
            if i < characters.count, characters[i] == "-" || characters[i] == "+" {
                number.append(characters[i])
                i += 1
            }
            while i < characters.count, characters[i].isNumber || characters[i] == "." {
                number.append(characters[i])
                i += 1
            }
            if let value = Double(number), value.isFinite {
                result.append(Word(letter: letter, value: value))
            }
        }
        return result
    }

    static func stripComments(_ text: String) -> String {
        var output = ""
        var depth = 0

        for character in text {
            if depth == 0, character == ";" {
                break
            }
            if character == "(" {
                depth += 1
                continue
            }
            if character == ")" {
                depth = max(0, depth - 1)
                continue
            }
            if depth == 0 {
                output.append(character)
            }
        }
        return output
    }
}
