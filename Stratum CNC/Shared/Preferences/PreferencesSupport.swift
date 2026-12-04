//
//  PreferencesSupport.swift
//  Stratum CNC
//
//  Helpers on top of RCPreferences, which only stores String, [String], Double, Int and Bool.
//  The three preference models (`SettingsPreferences`, `CAMPreferences`, `ControllerPreferences`)
//  each have their own key enum next to them; the keys that are built at runtime live here.
//

import SwiftUI
import RCPreferences

// MARK: - Structs as JSON

extension RCPreferences {

    /// Reads a Codable value stored as a JSON string. Nil when nothing is stored or it no longer decodes.
    func decoded<T: Decodable>(_ type: T.Type, forKey key: E) -> T? {
        let json = string(key)
        guard !json.isEmpty, let data = json.data(using: .utf8) else {
            return nil
        }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    /// Stores a Codable value as a JSON string (RCPreferences has no `Data` support).
    func setEncoded<T: Encodable>(_ value: T, forKey key: E) {
        guard let data = try? JSONEncoder().encode(value),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        set(json, forKey: key)
    }
}

// MARK: - Inspector keys

/// Keys that depend on a title or a field name, so they can't be cases of a fixed enum.
enum InspectorKey: RCPreferencesProtocol {

    /// Whether an inspector section is collapsed. One per section title.
    case sectionCollapsed(String)
    /// Whether a number field takes only the decimals. One per field name, so a field's compact
    /// form (which has no checkbox) follows what its full form was last set to.
    case decimalEntry(String)

    var rawValue: String {
        switch self {
            case .sectionCollapsed(let title): return "inspector.sectionCollapsed.\(title)"
            case .decimalEntry(let name): return "inspector.decimalEntry.\(name)"
        }
    }

    func defaultValue() -> Any {
        false
    }
}

/// A Bool remembered across launches, for a view's own little bit of state (is this section
/// collapsed). The replacement for `@AppStorage` with a computed key.
@propertyWrapper
struct StoredFlag: DynamicProperty {

    @State private var value: Bool
    private let key: InspectorKey

    init(_ key: InspectorKey) {
        self.key = key
        _value = State(initialValue: RCPreferences<InspectorKey>().bool(key))
    }

    var wrappedValue: Bool {
        get {
            value
        }
        nonmutating set {
            value = newValue
            RCPreferences<InspectorKey>().set(newValue, forKey: key)
        }
    }

    var projectedValue: Binding<Bool> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}
