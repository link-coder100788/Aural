import CAural
import CoreAudio
import Foundation

struct CoreAudioErrorLocal: LocalizedError {
    let operation: String
    let status: OSStatus
    var errorDescription: String? { "\(operation) failed (OSStatus \(status))." }
}

enum TapErrorLocal: LocalizedError {
    case selfProcessUnavailable
    var errorDescription: String? {
        "Couldn't find Aural's own audio process, so system audio can't be captured without risking feedback."
    }
}

private let systemObject = AudioObjectID(kAudioObjectSystemObject)
private let unknownObject = AudioObjectID(kAudioObjectUnknown)

private func address(_ selector: AudioObjectPropertySelector,
                     scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
    AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
}

private func check(_ status: OSStatus, _ operation: String) throws {
    if status != noErr { throw CoreAudioErrorLocal(operation: operation, status: status) }
}

private func stringProperty(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> String? {
    var addr = address(selector)
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    var ref: Unmanaged<CFString>?
    guard AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &ref) == noErr else { return nil }
    return ref?.takeRetainedValue() as String?
}

private func streamCount(_ id: AudioObjectID, scope: AudioObjectPropertyScope) -> Int {
    var addr = address(kAudioDevicePropertyStreams, scope: scope)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size) == noErr else { return 0 }
    return Int(size) / MemoryLayout<AudioObjectID>.size
}

enum AudioDevices {
    struct Output: Identifiable, Hashable {
        let id: AudioObjectID
        let uid: String
        let name: String
        /// Input streams the device itself adds to an aggregate (they precede the tap's).
        let inputStreams: Int
    }

    static func outputs() -> [Output] {
        var addr = address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(systemObject, &addr, 0, nil, &size) == noErr else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &ids) == noErr else { return [] }
        return ids.compactMap(makeOutput)
    }

    /// `nil` resolves the current system default output.
    static func output(uid: String?) -> Output? {
        if let uid { return outputs().first { $0.uid == uid } }
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice)
        var id = unknownObject
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(systemObject, &addr, 0, nil, &size, &id) == noErr, id != unknownObject
        else { return nil }
        return makeOutput(id)
    }

    private static func makeOutput(_ id: AudioObjectID) -> Output? {
        guard streamCount(id, scope: kAudioObjectPropertyScopeOutput) > 0,
              let uid = stringProperty(id, kAudioDevicePropertyDeviceUID),
              let name = stringProperty(id, kAudioObjectPropertyName)
        else { return nil }
        return Output(id: id, uid: uid, name: name,
                      inputStreams: streamCount(id, scope: kAudioObjectPropertyScopeInput))
    }
}

/// Global system-audio tap → private aggregate device (with the output device as
/// clock and destination) → IOProc → Rust engine. The tap mutes the original
/// audio while active, so you only hear the processed signal.
final class SystemAudioTap {
    private var tapID = unknownObject
    private var aggregateID = unknownObject
    private var procID: AudioDeviceIOProcID?

    /// Builds the tap and aggregate device and returns the device sample rate.
    func prepare(output: AudioDevices.Output) throws -> Double {
        stop()

        // Excluding ourselves prevents re-capturing our own output (feedback),
        // so refuse to continue if we can't identify our process.
        guard let me = Self.processObject(for: getpid()) else { throw TapErrorLocal.selfProcessUnavailable }

        let desc = CATapDescription(stereoGlobalTapButExcludeProcesses: [me])
        desc.name = "Aural"
        desc.isPrivate = true
        desc.muteBehavior = .mutedWhenTapped
        try check(AudioHardwareCreateProcessTap(desc, &tapID), "Creating the system audio tap")

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Aural",
            kAudioAggregateDeviceUIDKey: "com.aural.tap.\(UUID().uuidString)",
            kAudioAggregateDeviceMainSubDeviceKey: output.uid,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output.uid]],
            kAudioAggregateDeviceTapListKey: [[
                kAudioSubTapUIDKey: desc.uuid.uuidString,
                kAudioSubTapDriftCompensationKey: true,
            ]],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &aggregateID),
                  "Creating the aggregate device")
        return Self.nominalRate(aggregateID) ?? 48_000
    }

    func start(engine: LiveEngine) throws {
        // Capture only a raw pointer, so the real-time block never touches ARC.
        let raw = engine.raw
        try check(AudioDeviceCreateIOProcIDWithBlock(&procID, aggregateID, nil) { _, input, _, output, _ in
            aural_engine_process(
                raw,
                UnsafeRawPointer(input).assumingMemoryBound(to: AuralAudioBufferList.self),
                UnsafeMutableRawPointer(output).assumingMemoryBound(to: AuralAudioBufferList.self))
        }, "Creating the IO proc")
        try check(AudioDeviceStart(aggregateID, procID), "Starting audio")
    }

    /// Must be called before the engine is released.
    func stop() {
        if let procID {
            AudioDeviceStop(aggregateID, procID)
            AudioDeviceDestroyIOProcID(aggregateID, procID)
            self.procID = nil
        }
        if aggregateID != unknownObject {
            AudioHardwareDestroyAggregateDevice(aggregateID)
            aggregateID = unknownObject
        }
        if tapID != unknownObject {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = unknownObject
        }
    }

    private static func processObject(for pid: pid_t) -> AudioObjectID? {
        var addr = address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var object = unknownObject
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(systemObject, &addr, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != unknownObject ? object : nil
    }

    private static func nominalRate(_ id: AudioObjectID) -> Double? {
        var addr = address(kAudioDevicePropertyNominalSampleRate)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(id, &addr, 0, nil, &size, &rate) == noErr && rate > 0 ? rate : nil
    }
}
