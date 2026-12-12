import AVFoundation

enum AVCaptureDeviceDefaults {
    static func defaultMicrophoneID() -> String? {
        AVCaptureDevice.default(for: .audio)?.uniqueID
    }
}
