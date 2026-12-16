import AppKit
import IOKit.ps
import CoreAudio
import AudioToolbox

@MainActor struct LocalActions {
    func execute(_ command: LocalCommand) async throws -> String {
        switch command {
        case .system: return ProcessInfo.processInfo.operatingSystemVersionString + " · " + String(ProcessInfo.processInfo.activeProcessorCount) + " logical cores · " + String(ProcessInfo.processInfo.physicalMemory / 1073741824) + " GB RAM."
        case .cancel: return "Cancelled."
        case .calculation(let value): return value
        case .folder(let alias):
            guard let data = UserDefaults.standard.data(forKey:"folder."+alias) else { throw ActionError.unavailable("Choose this folder or project in Settings → General first.") }
            var stale = false
            let url = try URL(resolvingBookmarkData:data,options:[.withSecurityScope,.withoutUI],relativeTo:nil,bookmarkDataIsStale:&stale)
            guard !stale, url.startAccessingSecurityScopedResource() else { throw ActionError.unavailable("Choose the folder again in General.") }
            defer { url.stopAccessingSecurityScopedResource() }
            guard NSWorkspace.shared.open(url) else { throw ActionError.unavailable("Unable to open the saved location.") }
            return "Opened "+alias+"."
        case .shortcut(let label):
            guard let name = UserDefaults.standard.string(forKey:"shortcut."+label), name.lowercased() == label else { throw ActionError.unavailable("Approve the shortcut name in General first.") }
            var url = URLComponents(string:"shortcuts://run-shortcut")
            url?.queryItems = [URLQueryItem(name:"name",value:name)]
            guard let target=url?.url, NSWorkspace.shared.open(target) else { throw ActionError.unavailable("Could not open Shortcuts.") }
            return "Sent the request to Shortcuts. Check the result there."
        case .mute(let muted):
            var device = AudioDeviceID(0), size = UInt32(MemoryLayout<UInt32>.size)
            var property = AudioObjectPropertyAddress(mSelector:kAudioHardwarePropertyDefaultOutputDevice,mScope:kAudioObjectPropertyScopeGlobal,mElement:kAudioObjectPropertyElementMain)
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject),&property,0,nil,&size,&device) == noErr else { throw ActionError.volume }
            property = AudioObjectPropertyAddress(mSelector:kAudioDevicePropertyMute,mScope:kAudioDevicePropertyScopeOutput,mElement:kAudioObjectPropertyElementMain)
            var value:UInt32 = muted ? 1 : 0
            guard AudioObjectSetPropertyData(device,&property,0,nil,size,&value) == noErr else { throw ActionError.volume }
            var check:UInt32 = 2
            guard AudioObjectGetPropertyData(device,&property,0,nil,&size,&check) == noErr, check == value else { throw ActionError.volume }
            return muted ? "Output muted." : "Output unmuted."
        case .time: return "It’s \(Date.now.formatted(date: .omitted, time: .shortened))."
        case .date: return Date.now.formatted(date: .complete, time: .omitted)
        case .help: return "Try system info • calculate 12 * 4 • mute • unmute • open folder Work • open project Demo • run shortcut Focus • time • date • battery status • available storage • open Xcode / Chrome / Outlook / Finder • open Apple / GitHub / NVIDIA / Google • set volume to 30%. Approve locations and Shortcuts in General. Volume and Shortcuts require confirmation."
        case .storage:
            let values = try URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            guard let bytes = values.volumeAvailableCapacityForImportantUsage else { throw ActionError.unavailable("Storage information is unavailable.") }
            return "\(ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)) available for important usage on your startup volume (includes reclaimable space)."
        case .battery:
            guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(), let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { throw ActionError.unavailable("Battery information is unavailable.") }
            for source in sources {
                if let d = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any], let level = d[kIOPSCurrentCapacityKey] as? Int, let maximum = d[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                    return "Battery at \(level * 100 / maximum)%. \((d[kIOPSIsChargingKey] as? Bool == true) ? "Charging." : (d[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue) ? "Connected to power." : "On battery power.")"
                }
            }
            throw ActionError.unavailable("No battery was reported by macOS.")
        case .openApp(let app):
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID) else { throw ActionError.unavailable("\(app.title) is not installed or registered with macOS.") }
            let config = NSWorkspace.OpenConfiguration()
            _ = try await NSWorkspace.shared.openApplication(at: url, configuration: config)
            return "Opened \(app.title)."
        case .openSite(let site):
            guard NSWorkspace.shared.open(site.url) else { throw ActionError.unavailable("macOS could not open that approved website.") }
            return "Asked your default browser to open \(site.url.host ?? site.rawValue)."
        case .volume(let percent):
            guard (0...100).contains(percent) else { throw ActionError.volume }
            var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var device = AudioDeviceID(0); var size = UInt32(MemoryLayout<AudioDeviceID>.size)
            guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { throw ActionError.volume }
            address = AudioObjectPropertyAddress(mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume, mScope: kAudioDevicePropertyScopeOutput, mElement: kAudioObjectPropertyElementMain)
            var volume = Float32(percent) / 100
            guard AudioObjectSetPropertyData(device, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume) == noErr else { throw ActionError.volume }
            var actual: Float32 = 0; size = UInt32(MemoryLayout<Float32>.size)
            guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &actual) == noErr, abs(actual - volume) < 0.02 else { throw ActionError.volume }
            return "Output volume set to \(percent)%."
        }
    }
}
enum ActionError: LocalizedError { case volume, unavailable(String)
    var errorDescription: String? { if case .unavailable(let reason) = self { return reason }; return "This output device does not support software volume control, or macOS could not verify the change. Use its hardware controls." }
}
