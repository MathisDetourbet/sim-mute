// sim-mute: sends the audio output of booted iOS simulators to a silent host device (BlackHole), so that
// UI tests make no sound. Playback in the simulator is untouched: only where the Mac plays it changes.
//
// It talks to CoreSimulator's private audio route (SimAudioHostRoutable), the one the Simulator app's
// "I/O > Audio Output" menu uses. The route is not kept across a reboot of the simulator: run it after each boot.
import CoreAudio
import Foundation
import ObjectiveC

let silentDeviceUIDPrefix = "BlackHole"
let hostDefaultUID = "__sim__hostUseSystemDefaultDeviceUID"
let outputScope: UInt = 2

let usage = """
    usage: sim-mute [--unmute | --status] [udid ...]

      sim-mute                  mute every booted simulator
      sim-mute <udid> ...       mute these simulators
      sim-mute --unmute [udid]  follow the Mac's default output again
      sim-mute --status         where each booted simulator's output goes
    """

var arguments = Array(CommandLine.arguments.dropFirst())
if arguments.contains("--help") || arguments.contains("-h") { print(usage); exit(0) }
if let unknown = arguments.first(where: { $0.hasPrefix("-") && !["--unmute", "--status"].contains($0) }) {
    print("sim-mute: unknown option \(unknown)\n\(usage)"); exit(2)
}
let unmute = arguments.contains("--unmute")
let statusOnly = arguments.contains("--status")
arguments.removeAll { $0.hasPrefix("-") }

guard dlopen("/Library/Developer/PrivateFrameworks/CoreSimulator.framework/CoreSimulator", RTLD_NOW) != nil else {
    print("sim-mute: CoreSimulator not found"); exit(1)
}

func developerDirectory() -> String {
    let pipe = Pipe()
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/xcode-select")
    process.arguments = ["-p"]
    process.standardOutput = pipe
    try? process.run()
    process.waitUntilExit()
    return String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
}

/// The UIDs of the Mac's audio devices, read from CoreAudio.
func hostAudioDeviceUIDs() -> [String] {
    var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
    var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
    guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &devices) == noErr else { return [] }
    return devices.compactMap { device in
        var uidAddress = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var uid: Unmanaged<CFString>?
        var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &uidAddress, 0, nil, &uidSize, &uid) == noErr else { return nil }
        return uid?.takeRetainedValue() as String?
    }
}

func object(_ receiver: NSObject, _ selector: String) -> NSObject? {
    receiver.perform(NSSelectorFromString(selector))?.takeUnretainedValue() as? NSObject
}

let contextClass = NSClassFromString("SimServiceContext") as! NSObject.Type
let context = contextClass.perform(NSSelectorFromString("sharedServiceContextForDeveloperDir:error:"), with: developerDirectory() as NSString, with: nil).takeUnretainedValue() as! NSObject
let deviceSet = context.perform(NSSelectorFromString("defaultDeviceSetWithError:"), with: nil).takeUnretainedValue() as! NSObject
let booted = (deviceSet.value(forKey: "devices") as! [NSObject]).filter { ($0.value(forKey: "stateString") as? String) == "Booted" }
let wanted = Set(arguments.map { $0.uppercased() })
let targets = wanted.isEmpty ? booted : booted.filter { wanted.contains(($0.value(forKey: "UDID") as? UUID)?.uuidString ?? "") }
if targets.isEmpty { print("sim-mute: no booted simulator\(wanted.isEmpty ? "" : " among \(wanted.sorted().joined(separator: ", "))")"); exit(wanted.isEmpty ? 0 : 1) }

typealias Route = @convention(c) (AnyObject, Selector, UInt, NSString, DispatchQueue, @escaping @convention(block) (NSError?) -> Void) -> Void
let route = unsafeBitCast(dlsym(UnsafeMutableRawPointer(bitPattern: -2), "objc_msgSend"), to: Route.self)
let silentDeviceUID = hostAudioDeviceUIDs().first { $0.hasPrefix(silentDeviceUIDPrefix) }
var failures = 0

for device in targets {
    let name = (device.value(forKey: "name") as? String) ?? "?"
    let udid = (device.value(forKey: "UDID") as? UUID)?.uuidString ?? "?"
    let ports = ((device.value(forKey: "io") as? NSObject)?.value(forKey: "ioPorts") as? [NSObject]) ?? []
    let audio = ports.compactMap { object($0, "descriptor") }.first { $0.responds(to: NSSelectorFromString("guestOutputHostDeviceUID")) }
    guard let audio else { print("\(name) (\(udid)): no audio port"); failures += 1; continue }
    let current = (object(audio, "guestOutputHostDeviceUID") as? String) ?? "?"
    if statusOnly { print("\(name) (\(udid)): output -> \(current == hostDefaultUID ? "the Mac's default output" : current)"); continue }

    var target = hostDefaultUID
    if !unmute {
        guard let silent = silentDeviceUID else {
            print("\(name) (\(udid)): no BlackHole device on this Mac (brew install blackhole-2ch), output left as it is"); failures += 1; continue
        }
        target = silent
    }
    let done = DispatchSemaphore(value: 0)
    var failure: NSError?
    route(audio, NSSelectorFromString("routeGuestDeviceScope:toHostDeviceUID:completionQueue:completionHandler:"), outputScope, target as NSString, DispatchQueue.global()) { error in
        failure = error
        done.signal()
    }
    if done.wait(timeout: .now() + 10) != .success { print("\(name) (\(udid)): no answer from CoreSimulator"); failures += 1; continue }
    if let failure { print("\(name) (\(udid)): refused, \(failure.localizedDescription)"); failures += 1; continue }
    let after = (object(audio, "guestOutputHostDeviceUID") as? String) ?? "?"
    print("\(name) (\(udid)): output -> \(after == hostDefaultUID ? "the Mac's default output" : after)")
    if after != target { failures += 1 }
}
exit(failures == 0 ? 0 : 1)
