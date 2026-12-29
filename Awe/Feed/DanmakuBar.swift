// SPDX-License-Identifier: GPL-3.0-only
import AweCore
import MediaPlayer
import SwiftUI

/// 静音键（原弹幕开关的位置）：打开默认静音，点一下开启声音，再点静音
struct MuteSwitch: View {
    let pool: PlayerPool
    var body: some View {
        let muted = pool.clock.isMuted
        Button { pool.toggleMute() } label: {
            Image(systemName: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(muted ? 0.85 : 0.6))
                .shadow(color: .black.opacity(0.3), radius: 1.5)
                .frame(width: 44, height: 44, alignment: .leading).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .animation(.smooth(duration: 0.2), value: muted)
        .accessibilityLabel("静音")
        .accessibilityValue(muted ? "静音中" : "有声音")
        // 隐藏的系统音量视图：没有它，音量键变化不通知 App，静音时按音量键出声就失效
        .background { VolumeView().frame(width: 1, height: 1).opacity(0.01) }
    }
}

/// 底下那条玻璃变成的输入框。发出去的弹幕落在按下发送的那一秒
struct DanmakuBar: View {
    var placeholder = "发条弹幕"
    /// 发出去；抛错时文字留着
    let send: (String) async throws -> Void
    let close: () -> Void
    @Environment(Router.self) private var router
    @State private var draft = Draft()
    @State private var showsEmoticons = false
    @State private var isSending = false

    private var words: String { draft.trimmed }

    var body: some View {
        VStack(spacing: 8) {
            HStack(alignment: .bottom, spacing: 0) {
                EmoticonField(draft: draft, placeholder: placeholder, maxLines: 3, submit: submit)
                    .padding(.leading, 20).padding(.vertical, 16)
                Button(showsEmoticons ? "键盘" : "表情", systemImage: showsEmoticons ? "keyboard" : "face.smiling") { toggle() }
                    .labelStyle(.iconOnly).font(.system(size: 20)).foregroundStyle(.white.opacity(0.7)).buttonStyle(.plain)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 46, height: 54).contentShape(.rect)
                Button(action: submit) {
                    Group { if isSending { ProgressView().tint(.black) } else { Image(systemName: "arrow.up").font(.system(size: 17, weight: .semibold)) } }
                        .foregroundStyle(.black)
                        .frame(width: 38, height: 38)
                        .background(.white.opacity(words.isEmpty ? 0.35 : 1), in: .circle)
                        .frame(width: 50, height: 54).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(words.isEmpty || isSending)
                .accessibilityLabel("发送")
            }
            .foregroundStyle(.white)
            .frame(minHeight: 54)
            .glassEffect(.regular, in: .rect(cornerRadius: 27))
            if showsEmoticons {
                EmoticonGrid { draft.insert($0) } delete: { draft.deleteBackward() }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.smooth(duration: 0.28), value: showsEmoticons)
        .onAppear { draft.focus() }
        .onChange(of: draft.isFocused) { _, on in
            if on { showsEmoticons = false } else if !showsEmoticons, !isSending { close() }
        }
    }

    private func toggle() {
        if showsEmoticons { draft.focus() } else { showsEmoticons = true; draft.blur() }
    }

    private func submit() {
        let words = words
        guard !words.isEmpty, !isSending else { return }
        isSending = true
        Task {
            defer { isSending = false }
            do {
                try await send(words)
                close()
            } catch { router.handle(error); draft.focus() }
        }
    }
}

/// 隐藏的 MPVolumeView，只为让音量键事件通知到 App
private struct VolumeView: UIViewRepresentable {
    func makeUIView(context: Context) -> MPVolumeView {
        let v = MPVolumeView(frame: .zero)
        v.showsRouteButton = false
        return v
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {}
}
