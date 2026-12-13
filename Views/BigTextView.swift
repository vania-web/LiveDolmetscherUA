import SwiftUI

struct BigText: Identifiable {
    let id = UUID()
    let text: String
}

/// The reply in huge letters, to show it to the other person.
struct BigTextView: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.white.ignoresSafeArea()
            ScrollView {
                Text(text)
                    .font(.system(size: 42, weight: .bold))
                    .foregroundStyle(.black)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(24)
                    .padding(.top, 56)
            }
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.largeTitle)
                    .foregroundStyle(.gray)
            }
            .padding()
            .accessibilityLabel(Strings.done)
        }
    }
}
