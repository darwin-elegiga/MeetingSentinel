import CoreAudio
import Foundation

/// A failed Core Audio call. The message names the operation and the OSStatus,
/// which is what you need to look it up; it never contains audio or transcript data.
struct CoreAudioError: LocalizedError {
    let operation: String
    let status: OSStatus

    var errorDescription: String? {
        "\(operation) falló (código \(status) \(status.fourCharCode))"
    }
}

struct UnsupportedTapFormatError: LocalizedError {
    let description: String
    var errorDescription: String? {
        "El formato de audio del tap no es Float32: \(description)"
    }
}

func checkCoreAudio(_ status: OSStatus, _ operation: String) throws {
    guard status == noErr else { throw CoreAudioError(operation: operation, status: status) }
}

extension OSStatus {
    /// Core Audio errors are usually four ASCII characters ('who?', '!dev', ...).
    var fourCharCode: String {
        let bytes = withUnsafeBytes(of: UInt32(bitPattern: self).bigEndian, Array.init)
        guard bytes.allSatisfy({ (0x20...0x7E).contains($0) }) else { return "" }
        return "'" + String(decoding: bytes, as: UTF8.self) + "'"
    }
}

/// Thin, typed access to Core Audio object properties.
enum CoreAudioProperty {
    static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    static func scalar<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, as type: T.Type) throws -> T {
        var address = address(selector)
        var size = UInt32(MemoryLayout<T>.size)
        let value = UnsafeMutablePointer<T>.allocate(capacity: 1)
        defer { value.deallocate() }
        try checkCoreAudio(AudioObjectGetPropertyData(object, &address, 0, nil, &size, value), "Leer propiedad \(selector)")
        return value.pointee
    }

    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var address = address(selector)
        var size = UInt32(MemoryLayout<CFString?>.size)
        // Core Audio returns CFString properties retained (+1); storing into an optional
        // strong reference hands that ownership to ARC.
        var value: CFString?
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(object, &address, 0, nil, &size, $0)
        }
        try checkCoreAudio(status, "Leer texto \(selector)")
        return (value as String?) ?? ""
    }

    static func objectList(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> [AudioObjectID] {
        var address = address(selector)
        var size: UInt32 = 0
        try checkCoreAudio(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size), "Tamaño de lista \(selector)")
        var ids = [AudioObjectID](repeating: kAudioObjectUnknown, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try checkCoreAudio(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids), "Leer lista \(selector)")
        return ids
    }
}
