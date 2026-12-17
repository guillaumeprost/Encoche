import SwiftUI

/// Aperçu de l'écran de verrouillage dans les réglages : un Mac verrouillé en miniature,
/// qui suit les réglages (cadenas dans l'encoche, activités sous l'horloge, lecteur en bas).
struct LockScreenPreview: View {
    @Environment(AppSettings.self) private var settings

    var body: some View {
        let enabled = settings.showOnLockScreen
        TimelineView(.everyMinute) { context in
            ZStack(alignment: .top) {
                LinearGradient(
                    colors: [
                        Color(red: 0.25, green: 0.10, blue: 0.50), Color(red: 0.36, green: 0.16, blue: 0.75),
                        Color(red: 0.55, green: 0.35, blue: 0.90),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing)

                VStack(spacing: 0) {
                    notch(enabled: enabled)
                    Text(context.date, format: .dateTime.weekday(.abbreviated).day().month(.abbreviated))
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.top, 22)
                    Text(context.date, format: .dateTime.hour().minute())
                        .font(.system(size: 52, weight: .bold, design: .rounded))
                        .monospacedDigit()
                    if enabled && settings.lockScreenActivities {
                        activityCard.padding(.top, 10).transition(.opacity.combined(with: .scale(scale: 0.95)))
                    }
                    Spacer(minLength: 0)
                    if enabled && settings.lockScreenMusic {
                        musicCard.padding(.bottom, 14).transition(.opacity.combined(with: .move(edge: .bottom)))
                    }
                }
                .foregroundStyle(.white.opacity(0.9))
            }
            .frame(height: 300)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))
            .animation(.snappy, value: enabled)
            .animation(.snappy, value: settings.lockScreenActivities)
            .animation(.snappy, value: settings.lockScreenMusic)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Aperçu de l'écran de verrouillage")
    }

    private func notch(enabled: Bool) -> some View {
        ZStack(alignment: .leading) {
            NotchShape(topRadius: 4, bottomRadius: 8).fill(.black)
            Image(systemName: "lock.fill")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.leading, 10)
                .opacity(enabled ? 1 : 0)
        }
        .frame(width: enabled ? 150 : 110, height: 22)
    }

    private var activityCard: some View {
        HStack(spacing: 8) {
            Image(systemName: "timer").foregroundStyle(.orange)
            Text("Minuteur").font(.system(size: 11, weight: .medium))
            Spacer()
            Text("12:34").font(.system(size: 13, weight: .semibold)).monospacedDigit()
        }
        .padding(.horizontal, 12)
        .frame(width: 200, height: 36)
        .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var musicCard: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.25)).frame(width: 28, height: 28)
                .overlay(Image(systemName: "music.note").font(.system(size: 11)))
            VStack(alignment: .leading, spacing: 1) {
                Text("En lecture").font(.system(size: 11, weight: .semibold))
                Text("Artiste").font(.system(size: 10)).opacity(0.7)
            }
            Spacer()
            Image(systemName: "pause.fill").font(.system(size: 12))
        }
        .padding(.horizontal, 10)
        .frame(width: 220, height: 44)
        .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
