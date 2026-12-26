// The keyboard check is ported from ReiKey, Copyright (c) Objective-See, GPL-3.0, github.com/objective-see/ReiKey
import CoreAudio
import CoreGraphics
import CoreMediaIO
import Foundation

/// A program that can hear, see or read what you type right now.
public struct Snoop: Identifiable, Hashable, Sendable {
    public enum Sense: String, Sendable { case keyboard, microphone, camera }
    public let sense: Sense
    /// Empty for the camera: macOS doesn't say who is using it.
    public let program: String
    public var id: String { "\(sense.rawValue)|\(program)" }

    public static func current() -> [Snoop] {
        var found = (keyboard().map { Snoop(sense: .keyboard, program: $0) } + microphone().map { Snoop(sense: .microphone, program: $0) }).filter { !isPartOfMacOS($0.program) }
        if cameraIsOn() { found.append(Snoop(sense: .camera, program: "")) }
        return found.reduce(into: []) { list, snoop in if !list.contains(snoop) { list.append(snoop) } }
    }
    /// These folders are sealed, so nothing else can live there.
    private static func isPartOfMacOS(_ path: String) -> Bool { ["/System/", "/usr/libexec/", "/usr/sbin/"].contains { path.hasPrefix($0) } }

    /// Programs that see every key pressed in any app.
    private static func keyboard() -> [String] {
        var count: UInt32 = 0
        guard CGGetEventTapList(0, nil, &count) == .success, count > 0 else { return [] }
        var taps = [CGEventTapInformation](repeating: CGEventTapInformation(), count: Int(count))
        guard CGGetEventTapList(count, &taps, &count) == .success else { return [] }
        let keys: CGEventMask = 1 << CGEventType.keyDown.rawValue | 1 << CGEventType.keyUp.rawValue
        // processBeingTapped is 0 when the tap covers every app
        return taps.prefix(Int(count)).filter { $0.enabled && $0.eventsOfInterest & keys != 0 && $0.processBeingTapped == 0 && $0.tappingProcess != getpid() }.compactMap { Processes.path($0.tappingProcess) }
    }

    private static func microphone() -> [String] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyProcessObjectList, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let system = AudioObjectID(kAudioObjectSystemObject); var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var programs = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &programs) == noErr else { return [] }
        func value(_ program: AudioObjectID, _ selector: AudioObjectPropertySelector) -> Int32 {
            var address = AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain), value: Int32 = 0, size: UInt32 = 4
            return AudioObjectGetPropertyData(program, &address, 0, nil, &size, &value) == noErr ? value : 0
        }
        return programs.filter { value($0, kAudioProcessPropertyIsRunningInput) == 1 }.compactMap { Processes.path(value($0, kAudioProcessPropertyPID)) }
    }

    private static func cameraIsOn() -> Bool {
        func address(_ selector: Int) -> CMIOObjectPropertyAddress { CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal), mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)) }
        var devices = address(kCMIOHardwarePropertyDevices), running = address(kCMIODevicePropertyDeviceIsRunningSomewhere), size: UInt32 = 0, used: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &devices, 0, nil, &size) == noErr, size > 0 else { return false }
        var cameras = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        guard CMIOObjectGetPropertyData(system, &devices, 0, nil, size, &used, &cameras) == noErr else { return false }
        return cameras.contains { var on: UInt32 = 0; return CMIOObjectGetPropertyData($0, &running, 0, nil, 4, &used, &on) == noErr && on != 0 }
    }
}
