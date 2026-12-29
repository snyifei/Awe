// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation

/// 整个 App 的声音都按「放视频」来：静音键不管，别的 App 的声音会被打断
enum AudioSession {
    /// 每次都确保会话是激活的：只激活一次的话，第一次失败（比如刚启动时）后面就再也激活不了，
    /// 音量键变化也通知不到 App
    static func activate() {
        #if os(iOS)
        let s = AVAudioSession.sharedInstance()
        if s.category != .playback { try? s.setCategory(.playback, mode: .moviePlayback) }
        try? s.setActive(true)
        #endif
    }

    /// 被电话之类的打断以后要重新打开
    static func reactivate() { activate() }
}
