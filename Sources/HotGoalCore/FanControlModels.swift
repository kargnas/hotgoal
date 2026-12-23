import Foundation

// Asymmetric slew limits are adapted from leaperone/smctl (MIT); see THIRD_PARTY_NOTICES.md.

public let fanHelperMachServiceName = "as.kargn.hotgoal.helper"
public let fanHelperBundleIdentifier = "as.kargn.hotgoal.helper"
public let mainAppBundleIdentifier = "as.kargn.hotgoal"
public let fanHelperPlistName = "as.kargn.hotgoal.helper.plist"

public struct FanSnapshot: Codable, Equatable, Sendable {
    public let index: Int
    public let currentRPM: Int
    public let minimumRPM: Int
    public let maximumRPM: Int
    public let targetRPM: Int?
    public let mode: Int

    public init(
        index: Int,
        currentRPM: Int,
        minimumRPM: Int,
        maximumRPM: Int,
        targetRPM: Int?,
        mode: Int
    ) {
        self.index = index
        self.currentRPM = currentRPM
        self.minimumRPM = minimumRPM
        self.maximumRPM = maximumRPM
        self.targetRPM = targetRPM
        self.mode = mode
    }

    public var isValid: Bool {
        index >= 0 &&
            currentRPM >= 0 &&
            minimumRPM >= 0 &&
            maximumRPM > minimumRPM &&
            targetRPM.map { $0 >= 0 && $0 <= maximumRPM } != false &&
            [0, 1, 3].contains(mode)
    }

    public var isManual: Bool { mode == 1 }
}

public enum NoiseMode: String, CaseIterable, Codable, Sendable {
    case systemDefault
    case quiet
    case ultra

    public var title: String {
        self == .systemDefault ? "System Default" : rawValue.capitalized
    }
}

public enum FanControlMenuSection: Equatable, Sendable {
    case targetTemperature
    case presets

    public static let primaryOrder: [Self] = [.targetTemperature, .presets]

    public var title: String {
        switch self {
        case .targetTemperature: "Maintain Target Temperature"
        case .presets: "Preset Fan Modes"
        }
    }
}

public enum FanControl: Codable, Equatable, Sendable {
    case noise(NoiseMode)
    case targetTemperature(Double)

    /// Case temperatures in °C.
    public static let targetTemperatureChoices = stride(from: 36.0, through: 42.0, by: 2.0).map { $0 }

    public var isValid: Bool {
        switch self {
        case .noise:
            true
        case let .targetTemperature(target):
            Self.targetTemperatureChoices.contains(target)
        }
    }

    // Manual SMC targets can reset across sleep, so every non-default control is reconciled.
    public var requiresContinuousControl: Bool {
        if case .noise(.systemDefault) = self { return false }
        return true
    }

    public var noiseMode: NoiseMode? {
        guard case let .noise(mode) = self else { return nil }
        return mode
    }

    public var targetTemperature: Double? {
        guard case let .targetTemperature(target) = self else { return nil }
        return target
    }
}

public struct FanControlStatus: Codable, Equatable, Sendable {
    public let control: FanControl?
    public let fans: [FanSnapshot]

    public init(control: FanControl?, fans: [FanSnapshot]) {
        self.control = control
        self.fans = fans
    }

    public var isValid: Bool {
        control?.isValid != false && fans.allSatisfy(\.isValid)
    }
}

public enum TargetTemperatureController {
    /// The SMC firmware slows the CPU to cool the case, not the CPU: once a case zone passes
    /// 46.5 °C, it cuts chip power until the zone is back at 45 °C. Those limits are the same on
    /// the M1 Max through M5 Max MacBook Pros checked, so the fans must be at maximum by 45 °C.
    public static let caseLimit = 45.0
    /// The fans leave minimum speed this far below the target and reach maximum this far above it.
    public static let caseBand = 1.5
    /// Quiet is the same control at the warmest target that still keeps the case under its limit.
    public static let quietTarget = caseLimit - caseBand

    /// The case takes minutes to warm up while the CPU takes seconds, so a cool case says nothing
    /// about the CPU. An all-core load on an M4 Max at minimum fan speed reached a 96 °C die
    /// average with the case still at 41 °C. macOS holds that average at 97 °C.
    public static let cpuGuardStart = 90.0
    public static let cpuGuardFull = 100.0

    public static func targets(
        caseCelsius: Double,
        target: Double,
        cpuAverage: Double?,
        fans: [FanSnapshot]
    ) -> [Int] {
        let caseDemand = (caseCelsius - (target - caseBand)) / (2 * caseBand)
        let cpuDemand = cpuAverage.map { ($0 - cpuGuardStart) / (cpuGuardFull - cpuGuardStart) } ?? 0
        let demand = min(max(caseDemand, cpuDemand, 0), 1)
        // Every degree adds the same noise, not the same RPM, because extra RPM cools most near
        // minimum speed: on an M4 Max, 1,350 to 2,180 RPM took 8 °C off the CPU and 2,900 to
        // 4,300 RPM only 4 °C.
        return fans.map { fan in
            let minimum = max(Double(fan.minimumRPM), 1)
            return Int((minimum * pow(Double(fan.maximumRPM) / minimum, demand)).rounded())
        }
    }
}

public struct TemperatureAverage: Sendable {
    public static let sampleCount = 10
    public static let maximumSampleGap: TimeInterval = 2

    private var samples: [Double] = []
    private var previousSampleTime: TimeInterval?

    public init() {}

    public mutating func append(_ celsius: Double, at time: TimeInterval) -> Double? {
        guard celsius.isFinite else { return nil }
        if let previousSampleTime, time - previousSampleTime > Self.maximumSampleGap {
            samples.removeAll(keepingCapacity: true)
        }
        previousSampleTime = time
        samples.append(celsius)
        if samples.count > Self.sampleCount { samples.removeFirst() }
        guard samples.count == Self.sampleCount else { return nil }
        return samples.reduce(0, +) / Double(samples.count)
    }
}

public struct FanTargetStabilizer: Sendable {
    // Fan noise follows the logarithm of speed (the fan law puts it near 50·log10 of the RPM
    // ratio, in decibels), so each rise limit is a fixed number of decibels per second and sounds
    // equally smooth near minimum and near maximum speed.
    // Rising takes about a minute from minimum to maximum, so fans fade in under load.
    // Falling is not limited: a sudden drop in noise is welcome where a sudden rise is not, so
    // a lower target lands on the same tick the controller asks for it.
    public static let riseDecibelsPerSecond = 0.5
    // Steps scale with the current speed, so a stopped fan ramps as if it already ran this fast.
    static let rampFloorRPM = 1_000.0

    private var previousTargets: [Int]?
    private var previousUpdateTime: TimeInterval?

    public init() {}

    public mutating func limitTargets(
        _ requestedTargets: [Int],
        for fans: [FanSnapshot],
        at time: TimeInterval
    ) -> [Int] {
        // Without history (control just applied, or resumed after a failed tick), ramp one control
        // period from the speed the fans run at now, so the first write stays on the ramp too.
        // A fan that macOS has stopped runs below its minimum, and AppleSMC takes no target below
        // the minimum, so that fan starts at its minimum.
        let startTargets = previousTargets.flatMap { $0.count == requestedTargets.count ? $0 : nil }
            ?? fans.map { max($0.currentRPM, $0.minimumRPM) }
        // A wake or stalled timer must not turn elapsed time into one large RPM jump.
        let elapsed = previousUpdateTime.map { min(max(0, time - $0), 2) } ?? 1
        let riseFactor = pow(10, Self.riseDecibelsPerSecond * elapsed / 50) - 1
        let limited = zip(startTargets, requestedTargets).map { previous, requested in
            guard requested > previous else { return requested }
            let speed = max(Double(previous), Self.rampFloorRPM)
            return min(requested, previous + Int(speed * riseFactor))
        }
        previousTargets = limited
        previousUpdateTime = time
        return limited
    }
}

public enum FanControlCodec {
    public static func encode(_ control: FanControl) throws -> Data {
        guard control.isValid else { throw FanControlError.invalidControl }
        return try JSONEncoder().encode(control)
    }

    public static func decodeControl(_ data: Data) throws -> FanControl {
        let control = try JSONDecoder().decode(FanControl.self, from: data)
        guard control.isValid else { throw FanControlError.invalidControl }
        return control
    }

    public static func encode(_ status: FanControlStatus) throws -> Data {
        try JSONEncoder().encode(status)
    }

    public static func decodeStatus(_ data: Data) throws -> FanControlStatus {
        let status = try JSONDecoder().decode(FanControlStatus.self, from: data)
        guard status.isValid else {
            throw FanControlError.invalidSnapshot
        }
        return status
    }
}

public enum FanControlError: Error, Equatable, Sendable {
    case invalidControl
    case invalidSnapshot
}

@objc public protocol FanHelperProtocol {
    func getStatus(reply: @escaping (Data?, String?) -> Void)
    func setControl(_ control: Data, reply: @escaping (Bool, String?) -> Void)
}
