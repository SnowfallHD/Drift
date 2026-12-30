import RemoteCore
import SwiftUI

/// Both presentations use the same units, colors and fallbacks for missing sensors.
enum MacMetric: String, CaseIterable, Identifiable, Sendable {
    case cpu, memory, temperature, power
    var id: Self { self }
    var title: String {
        switch self {
        case .cpu: "CPU"
        case .memory: "Memory"
        case .temperature: "Battery temp"
        case .power: "Power"
        }
    }
    var symbol: String {
        switch self {
        case .cpu: "cpu"
        case .memory: "memorychip"
        case .temperature: "thermometer.medium"
        case .power: "bolt.fill"
        }
    }
    var color: Color {
        switch self {
        case .cpu: .signal
        case .memory: Color(red: 0.66, green: 0.61, blue: 1)
        case .temperature: Color(red: 1, green: 0.52, blue: 0.48)
        case .power: Color(red: 1, green: 0.79, blue: 0.38)
        }
    }
    func value(_ sample: SystemSample) -> Double? {
        switch self {
        case .cpu: sample.cpuPercent
        case .memory: sample.memoryUsed.map { 100 * Double($0) / Double(sample.memoryTotal) }
        case .temperature: sample.batteryCelsius
        case .power: sample.watts
        }
    }
    func formatted(_ sample: SystemSample) -> String {
        guard let value = value(sample) else { return "—" }
        return formatted(value: value)
    }
    func formatted(value: Double) -> String {
        switch self {
        case .cpu, .memory: return "\(Int(value.rounded()))%"
        case .temperature: return value.formatted(.number.precision(.fractionLength(1))) + "°C"
        case .power: return value.formatted(.number.precision(.fractionLength(1))) + " W"
        }
    }
}

extension SystemSample {
    var thermalLabel: String {
        switch thermal {
        case .nominal: "Normal"
        case .fair: "Elevated"
        case .serious: "Serious"
        case .critical: "Critical"
        case .unknown: "Unavailable"
        }
    }
    var powerLabel: String? {
        let source = externalPower.map { $0 ? "Plugged in" : "On battery" }
        let labels = [source, batteryPercent.map { "\($0)%" }].compactMap { $0 }
        return labels.isEmpty ? nil : labels.joined(separator: " · ")
    }
}
