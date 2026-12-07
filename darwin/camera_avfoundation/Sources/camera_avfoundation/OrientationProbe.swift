// Fork(xcc3641): one-shot check that the portrait-pinned video connection
// really delivers portrait buffers. Armed when a video connection is built,
// fired by the first frame. Pure reporting — the host app forwards
// `notification` to its crash reporter when `mismatch` is true.

import AVFoundation
import Foundation

final class OrientationProbe {
  static let notification = Notification.Name("CameraAVFoundationOrientationProbe")

  private var armed: [String: Any]?

  /// [defaultAngle] is the connection's rotation before the fork touched it.
  func arm(device: CaptureDevice, defaultAngle: CGFloat?, previewSize: CGSize?) {
    var info: [String: Any] = [
      "model": Self.model,
      "position": device.position == .front ? "front" : "back",
      "device_type": device.deviceType.rawValue,
    ]
    if let defaultAngle { info["default_angle"] = Double(defaultAngle) }
    if let previewSize {
      info["preview_size"] = "\(Int(previewSize.width))x\(Int(previewSize.height))"
    }
    armed = info
  }

  /// Capture session queue only. Posts once per `arm`.
  func firstFrame(_ buffer: CVPixelBuffer, connection: AVCaptureConnection) {
    guard var info = armed else { return }
    armed = nil
    let width = CVPixelBufferGetWidth(buffer)
    let height = CVPixelBufferGetHeight(buffer)
    info["buffer_size"] = "\(width)x\(height)"
    info["orientation"] = connection.videoOrientation.rawValue
    if #available(iOS 17.0, *) {
      info["angle"] = Double(connection.videoRotationAngle)
    }
    info["mismatch"] = width > height
    NSLog("[camera_avfoundation] orientation probe %@", info.description)
    NotificationCenter.default.post(name: Self.notification, object: nil, userInfo: info)
  }

  static func defaultAngle(of connection: AVCaptureConnection) -> CGFloat? {
    if #available(iOS 17.0, *) { return connection.videoRotationAngle }
    return nil
  }

  private static let model: String = {
    var info = utsname()
    uname(&info)
    return withUnsafeBytes(of: &info.machine) { raw in
      String(decoding: raw.prefix(while: { $0 != 0 }), as: UTF8.self)
    }
  }()
}
