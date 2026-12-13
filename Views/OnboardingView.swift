import SwiftUI

struct OnboardingView: View {
    @EnvironmentObject private var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            Text(Strings.onboardingTitle)
                .font(.largeTitle.weight(.bold))
                .padding(.top, 32)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    ForEach(Strings.tips, id: \.title) { tip in
                        HStack(alignment: .top, spacing: 16) {
                            Image(systemName: tip.icon)
                                .font(.title2)
                                .foregroundStyle(Theme.accent)
                                .frame(width: 36)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tip.title).font(.headline)
                                Text(tip.text).foregroundStyle(Theme.muted)
                            }
                        }
                    }
                }
            }
            Button {
                settings.didOnboard = true
            } label: {
                Text(Strings.start)
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 16)
                    .foregroundStyle(Theme.background)
                    .background(Theme.accent, in: Capsule())
            }
        }
        .padding(24)
        .background(Theme.background.ignoresSafeArea())
    }
}
