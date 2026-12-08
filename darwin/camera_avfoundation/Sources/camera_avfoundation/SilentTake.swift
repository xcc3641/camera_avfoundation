// Copyright 2013 The Flutter Authors
// Use of this source code is governed by a BSD-style license that can be
// found in the LICENSE file.

import Foundation

/// Fork(xcc3641): the host's one-shot permission to record the next take
/// without audio, after a take was refused because the mic was busy
/// (`audio_mic_busy` / `audio_session_interrupted`). Posted as a notification
/// so the host needs no compile-time link to this module; the fork acks by
/// setting `accepted` in the `reply` dictionary, so a host on an older fork
/// knows not to retry. Expires after a few seconds so a stale grant never
/// silences a later, unrelated take.
final class SilentTakeAllowance {
  static let shared = SilentTakeAllowance()
  static let notification = Notification.Name("CameraAVFoundationAllowSilentTake")
  private static let lifetime: CFAbsoluteTime = 3

  private let lock = NSLock()
  private var grantedAt: CFAbsoluteTime?

  private init() {
    NotificationCenter.default.addObserver(
      forName: SilentTakeAllowance.notification, object: nil, queue: nil
    ) { [weak self] note in
      guard let self else { return }
      self.lock.lock()
      self.grantedAt = CFAbsoluteTimeGetCurrent()
      self.lock.unlock()
      (note.userInfo?["reply"] as? NSMutableDictionary)?["accepted"] = true
    }
  }

  /// True once per grant, within its lifetime. Safe from any queue.
  func consume() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard let at = grantedAt else { return false }
    grantedAt = nil
    return CFAbsoluteTimeGetCurrent() - at <= SilentTakeAllowance.lifetime
  }
}
