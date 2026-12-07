// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import AVFoundation
import UIKit

/// Fork(xcc3641): what the app, scene and audio session looked like when a take
/// was refused, to pin down the system trigger behind `multiple_foreground_apps`
/// interruptions and `'!pri'` activation failures. Refusals run on the capture
/// queue; UIKit state is main-thread only, so it is cached from notifications
/// rather than read with `main.sync` (COCOCUT-23 deadlocked on that).
final class RefusalEnvironment {
  static let shared = RefusalEnvironment()

  private let lock = NSLock()
  private var uiState: [String: Any] = [:]
  private var uiStateAt: CFAbsoluteTime?
  /// A system audio interruption (reason `.default`, which is what a phone or
  /// VoIP call raises) has begun and not yet ended. Stands in for CallKit's
  /// `CXCallObserver`, which the app must not link (CallKit is off-limits in
  /// the China mainland storefront).
  private var systemInterruptionActive = false

  private init() {
    let names: [Notification.Name] = [
      UIApplication.didBecomeActiveNotification,
      UIApplication.willResignActiveNotification,
      UIApplication.didEnterBackgroundNotification,
      UIApplication.willEnterForegroundNotification,
      UIScene.didActivateNotification,
      UIScene.willDeactivateNotification,
      UIScreen.capturedDidChangeNotification,
    ]
    for name in names {
      NotificationCenter.default.addObserver(
        forName: name, object: nil, queue: .main
      ) { [weak self] _ in self?.refreshUIState() }
    }
    NotificationCenter.default.addObserver(
      forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
    ) { [weak self] note in self?.recordInterruption(note) }
    if Thread.isMainThread {
      refreshUIState()
    } else {
      DispatchQueue.main.async { [weak self] in self?.refreshUIState() }
    }
  }

  /// Safe from any queue. UIKit fields are the last cached values, with their
  /// age; audio fields are read live, the call flag is the last interruption seen.
  func snapshot() -> [String: Any] {
    lock.lock()
    var info = uiState
    let at = uiStateAt
    lock.unlock()
    info["env_ui_state_age_s"] = at.map { CFAbsoluteTimeGetCurrent() - $0 } ?? -1
    let session = AVAudioSession.sharedInstance()
    info["env_audio_category"] = session.category.rawValue
    info["env_audio_category_options"] = session.categoryOptions.rawValue
    info["env_other_audio_playing"] = session.isOtherAudioPlaying
    info["env_audio_inputs"] = session.currentRoute.inputs
      .map { $0.portType.rawValue }.joined(separator: ",")
    lock.lock()
    info["env_call_active"] = systemInterruptionActive
    lock.unlock()
    return info
  }

  private func recordInterruption(_ note: Notification) {
    guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
      let type = AVAudioSession.InterruptionType(rawValue: raw)
    else { return }
    var active = false
    if type == .began {
      active = true
      if #available(iOS 14.5, *),
        let rawReason = note.userInfo?[AVAudioSessionInterruptionReasonKey] as? UInt,
        let reason = AVAudioSession.InterruptionReason(rawValue: rawReason)
      {
        active = reason == .default
      }
    }
    lock.lock()
    systemInterruptionActive = active
    lock.unlock()
  }

  private func refreshUIState() {
    let app = UIApplication.shared
    var state: [String: Any] = ["env_app_state": Self.name(app.applicationState)]
    let scenes = app.connectedScenes.compactMap { $0 as? UIWindowScene }
    state["env_scene_count"] = scenes.count
    if let scene = scenes.first(where: { $0.activationState == .foregroundActive })
      ?? scenes.first
    {
      state["env_scene_state"] = Self.name(scene.activationState)
      if #available(iOS 17.0, *) {
        state["env_screen_captured"] = scene.traitCollection.sceneCaptureState == .active
      } else {
        state["env_screen_captured"] = scene.screen.isCaptured
      }
    }
    lock.lock()
    uiState = state
    uiStateAt = CFAbsoluteTimeGetCurrent()
    lock.unlock()
  }

  private static func name(_ state: UIApplication.State) -> String {
    switch state {
    case .active: return "active"
    case .inactive: return "inactive"
    case .background: return "background"
    @unknown default: return "unknown"
    }
  }

  private static func name(_ state: UIScene.ActivationState) -> String {
    switch state {
    case .foregroundActive: return "foreground_active"
    case .foregroundInactive: return "foreground_inactive"
    case .background: return "background"
    case .unattached: return "unattached"
    @unknown default: return "unknown"
    }
  }
}
