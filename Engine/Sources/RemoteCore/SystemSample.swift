import Foundation

/// Aggregate Mac readings only. The viewer supplies its own receipt time.
public struct SystemSample: Codable, Equatable, Sendable {
    public enum Thermal: String, Codable, Sendable {
        case nominal, fair, serious, critical, unknown
    }

    public let cpuPercent: Double?
    public let memoryUsed: UInt64?
    public let memoryTotal: UInt64
    public let thermal: Thermal
    public let batteryCelsius: Double?
    public let watts: Double?
    public let batteryPercent: Int?
    public let externalPower: Bool?

    public init(cpuPercent: Double?, memoryUsed: UInt64?, memoryTotal: UInt64, thermal: Thermal,
                batteryCelsius: Double?, watts: Double?, batteryPercent: Int?, externalPower: Bool?) {
        self.cpuPercent = cpuPercent
        self.memoryUsed = memoryUsed
        self.memoryTotal = memoryTotal
        self.thermal = thermal
        self.batteryCelsius = batteryCelsius
        self.watts = watts
        self.batteryPercent = batteryPercent
        self.externalPower = externalPower
    }

    public var valid: Bool {
        memoryTotal > 0 && (memoryUsed ?? 0) <= memoryTotal &&
        (0...100).contains(cpuPercent ?? 0) && (0...100).contains(batteryPercent ?? 0) &&
        (-40...120).contains(batteryCelsius ?? 0) && (0...3000).contains(watts ?? 0)
    }
}

public struct SystemReading: Codable, Equatable, Sendable {
    public let date: Date
    public let sample: SystemSample

    public init(date: Date, sample: SystemSample) {
        self.date = date
        self.sample = sample
    }
}
