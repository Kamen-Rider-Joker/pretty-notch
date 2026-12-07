import SwiftUI

/// The Dynamic Island-inspired now-playing card.
///
/// It mirrors the system session rather than owning playback state. Artwork tint
/// drives the glow; the waveform stays live in both states, while the progress
/// timeline is only created while the panel is expanded.
struct NowPlayingView: View {
    @ObservedObject var model: AppModel

    private var tint: Color {
        Color(artworkTint: model.track?.tint)
    }

    var body: some View {
        Group {
            if let track = model.track {
                activeContent(track)
            } else {
                idleContent
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .stroke(Theme.cardStroke, lineWidth: 0.8)
        )
        .accessibilityElement(children: .contain)
    }

    // MARK: - Active

    private func activeContent(_ track: NowPlayingTrack) -> some View {
        let accent = Color(artworkTint: track.tint)

        return HStack(spacing: 14) {
            ArtworkView(image: track.artwork, tint: accent, size: 100)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 16.5, weight: .semibold))
                            .foregroundStyle(Theme.primaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(subtitle(for: track))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(Theme.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)

                        if let lyrics = model.lyrics, !lyrics.lines.isEmpty {
                            TimelineView(.periodic(from: .now, by: 0.35)) { timeline in
                                let line = lyrics.line(at: track.elapsed(at: timeline.date))
                                Text(line?.text ?? " ")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(accent.opacity(0.92))
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(height: 13, alignment: .leading)
                            }
                            .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 4)

                    WaveformView(
                        isPlaying: track.isPlaying,
                        color: accent,
                        barCount: 5,
                        animated: !model.reduceMotion
                    )
                    .frame(width: 42, height: 30)
                    .padding(.top, 1)
                }

                Spacer(minLength: 4)

                controls(for: track, accent: accent)
            }
        }
        .padding(12)
    }

    private func subtitle(for track: NowPlayingTrack) -> String {
        guard !track.album.isEmpty else { return track.artist }
        return "\(track.artist) · \(track.album)"
    }

    private func controls(for track: NowPlayingTrack, accent: Color) -> some View {
        HStack(spacing: 6) {
            MediaButton(systemName: "backward.fill", label: "上一首") {
                model.onPreviousTrack?()
            }

            PlayPauseButton(isPlaying: track.isPlaying, accent: accent) {
                model.onPlayPause?()
            }

            MediaButton(systemName: "forward.fill", label: "下一首") {
                model.onNextTrack?()
            }

            if track.duration > 0 {
                TimelineView(.periodic(from: .now, by: 0.5)) { timeline in
                    let elapsed = track.elapsed(at: timeline.date)
                    let progress = track.progress(at: timeline.date)

                    HStack(spacing: 7) {
                        Text(TrackTimeFormatter.string(from: elapsed))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 28, alignment: .trailing)

                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(Color.white.opacity(0.12))
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [accent, accent.opacity(0.65)],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(0, proxy.size.width * progress))
                            }
                        }
                        .frame(height: 3)
                        .accessibilityElement()
                        .accessibilityLabel("播放进度")
                        .accessibilityValue("\(Int(progress * 100))%")

                        Text(TrackTimeFormatter.string(from: track.duration))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(Theme.tertiaryText)
                            .frame(width: 28, alignment: .leading)
                    }
                }
            } else {
                Spacer(minLength: 0)
            }
        }
        .frame(height: 24)
    }

    // MARK: - Idle

    private var idleContent: some View {
        HStack(spacing: 14) {
            ArtworkView(image: nil, tint: Theme.violet, size: 100)

            VStack(alignment: .leading, spacing: 5) {
                Text(idleTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.primaryText)
                Text(idleDetail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(2)

                Spacer(minLength: 2)

                HStack(spacing: 5) {
                    Image(systemName: model.musicPermissionDenied ? "lock.fill" : "dot.radiowaves.left.and.right")
                        .font(.system(size: 9, weight: .semibold))
                    Text(model.musicPermissionDenied ? "系统设置 › 隐私与安全性 › 自动化" : "系统 Now Playing")
                        .font(.system(size: 10, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(model.musicPermissionDenied ? Theme.peach : Theme.tertiaryText)
            }

            Spacer(minLength: 4)

            WaveformView(isPlaying: false, color: Theme.secondaryText, barCount: 5)
                .frame(width: 38, height: 28)
                .opacity(0.7)
        }
        .padding(12)
    }

    private var idleTitle: String {
        if model.musicPermissionDenied { return "需要音乐访问权限" }
        if !model.musicAvailable { return "无法读取音乐" }
        return "暂无播放内容"
    }

    private var idleDetail: String {
        if model.musicPermissionDenied {
            return "允许 Pretty Notch 控制 Music、Spotify 或 QuickTime；QQ 音乐通过辅助功能读取。"
        }
        if !model.musicAvailable {
            return "系统未提供 Now Playing 接口，音乐信息暂不可用。"
        }
        return "在 Music、Spotify、QuickTime 或 QQ 音乐中开始播放，这里会自动同步。"
    }

    // MARK: - Surface

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color.white.opacity(0.058), Color.white.opacity(0.020)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            )
    }
}

// MARK: - Transport controls

private struct MediaButton: View {
    let systemName: String
    let label: String
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(isHovering ? Theme.primaryText : Theme.secondaryText)
                .frame(width: 21, height: 21)
                .background(
                    Circle().fill(Color.white.opacity(isHovering ? 0.10 : 0.04))
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(label))
        .help(label)
    }
}

private struct PlayPauseButton: View {
    let isPlaying: Bool
    let accent: Color
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(accent)
                .offset(x: isPlaying ? 0 : 0.7)
                .frame(width: 25, height: 25)
                .background(
                    Circle().fill(accent.opacity(isHovering ? 0.22 : 0.13))
                )
                .overlay(
                    Circle().stroke(accent.opacity(0.35), lineWidth: 0.8)
                )
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { isHovering = $0 }
        .accessibilityLabel(Text(isPlaying ? "暂停" : "播放"))
        .help(isPlaying ? "暂停" : "播放")
    }
}
