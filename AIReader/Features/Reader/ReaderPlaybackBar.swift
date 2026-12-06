import SwiftUI
import ReaderCore

/// Playback status and sentence updates invalidate this bar, not the PDF canvas.
@MainActor
struct ReaderPlaybackBar: View {
    @Environment(AppStore.self) private var store
    let document: ReaderDocument
    let startingParagraph: Int?
    let locateReading: (SpeechSegment) -> Void
    @State private var showingSpeed = false
    @State private var showingVoiceSettings = false

    var body: some View {
        let active = store.playback.documentID == document.id
        let canResume = active && (store.playback.isActive || store.playback.state == .paused)
        let supported = document.language == "zh-CN" && !document.text.isEmpty && (startingParagraph != nil || canResume)
        return VStack(spacing: 6) {
            HStack(spacing: 12) {
                Menu {
                    ForEach(SpeechVoice.allCases) { voice in
                        Button {
                            Task {
                                guard store.playback.canChangeVoice else { return }
                                var preferences = store.preferences
                                preferences.voice = voice
                                await store.savePreferences(preferences)
                            }
                        } label: {
                            if store.preferences.voice == voice { Label(voice.name, systemImage: "checkmark") }
                            else { Text(voice.name) }
                        }
                        .accessibilityIdentifier("reader.voice.\(voice.rawValue)")
                    }
                    Divider()
                    Button("音色设置与试听", systemImage: "waveform") { showingVoiceSettings = true }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "person.wave.2")
                        Text(store.preferences.voice.name).lineLimit(1)
                        Image(systemName: "chevron.down").imageScale(.small)
                    }
                    .font(.caption.weight(.medium))
                    .frame(minHeight: 44)
                }
                .disabled(!store.playback.canChangeVoice)
                .accessibilityLabel("朗读音色")
                .accessibilityValue(store.preferences.voice.name)
                .accessibilityHint(store.playback.canChangeVoice ? "选择朗读音色" : "暂停或停止朗读后可切换")
                .accessibilityIdentifier("reader.voice")
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(supported ? (active ? store.playback.status : "中文 · 离线朗读") : (document.language == "zh-CN" ? "当前页之后没有可朗读文字" : "当前仅支持简体中文资料"))
                        .font(.caption).foregroundStyle(AppTheme.secondaryText)
                        .multilineTextAlignment(.trailing).lineLimit(2)
                        .accessibilityIdentifier("reader.speechStatus")
                    if active && store.playback.hasSession {
                        Button {
                            if let sentence = store.playback.highlightedSentence { locateReading(sentence) }
                        } label: {
                            Label("当前阅读位置", systemImage: "location.fill")
                                .font(.caption).frame(minHeight: 44)
                        }
                        .disabled(store.playback.highlightedSentence == nil)
                        .accessibilityHint(document.kind == .pdf ? "跳转到正在朗读的 PDF 原文" : "跳转到正在朗读的文本")
                        .accessibilityIdentifier("reader.currentPosition")
                    }
                }
            }
            .padding(.horizontal, 24)
            HStack(spacing: 12) {
                Color.clear.frame(width: 48, height: 44).accessibilityHidden(true)
                Button { store.playback.skip(-1) } label: { Image(systemName: "backward.end.fill").frame(width: 44, height: 44) }
                    .disabled(!active || store.playback.segmentIndex == 0).accessibilityLabel("上一句").accessibilityIdentifier("reader.previous")
                Button {
                    store.playback.toggle(document: document, paragraph: startingParagraph ?? 0, voice: store.preferences.voice, rate: document.playbackRate ?? store.preferences.defaultRate)
                } label: {
                    ZStack {
                        Circle().fill(AppTheme.accent).frame(width: 52, height: 52)
                        if active && store.playback.state == .preparing { ProgressView().tint(.white) }
                        else { Image(systemName: active && store.playback.isActive ? "pause.fill" : "play.fill").foregroundStyle(.white) }
                    }
                }
                .disabled(!supported).accessibilityLabel(active && store.playback.isActive ? "暂停" : "播放")
                .accessibilityIdentifier("reader.play")
                Button { store.playback.skip(1) } label: { Image(systemName: "forward.end.fill").frame(width: 44, height: 44) }
                    .disabled(!active || store.playback.segmentIndex + 1 >= store.playback.segmentCount).accessibilityLabel("下一句").accessibilityIdentifier("reader.next")
                Button { showingSpeed = true } label: { Text(String(format: "%.2g×", document.playbackRate ?? store.preferences.defaultRate)).frame(minWidth: 48, minHeight: 44) }.accessibilityLabel("语速")
            }
            if active && store.playback.hasSession {
                Button("停止朗读") { store.playback.stop() }.font(.caption).frame(minHeight: 44).accessibilityIdentifier("reader.stop")
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 8).padding(.bottom, 8).background(AppTheme.surface)
        .sheet(isPresented: $showingSpeed) { SpeedSheet(documentID: document.id) }
        .sheet(isPresented: $showingVoiceSettings) {
            NavigationStack { VoiceSettingsView().toolbar { ToolbarItem(placement: .topBarTrailing) { Button("完成") { showingVoiceSettings = false }.frame(minWidth: 44, minHeight: 44) } } }
        }
    }

}
