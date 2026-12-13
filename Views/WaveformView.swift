import SwiftUI

/// Upper half: incoming German. Lower half: outgoing translation.
struct WaveformView: View {
    @ObservedObject var levels: AudioLevels

    var body: some View {
        Canvas { context, size in
            draw(levels.input, color: Theme.muted, upward: true, in: size, context: &context)
            draw(levels.output, color: Theme.accent, upward: false, in: size, context: &context)
        }
        .accessibilityHidden(true)
    }

    private func draw(
        _ values: [Float], color: Color, upward: Bool, in size: CGSize, context: inout GraphicsContext
    ) {
        guard !values.isEmpty else { return }
        let step = size.width / CGFloat(values.count)
        let middle = size.height / 2
        for (index, value) in values.enumerated() {
            let height = max(2, CGFloat(value) * (middle - 1))
            let rect = CGRect(
                x: CGFloat(index) * step + step * 0.2,
                y: upward ? middle - height - 0.5 : middle + 0.5,
                width: step * 0.6,
                height: height
            )
            context.fill(Path(roundedRect: rect, cornerRadius: step * 0.3), with: .color(color))
        }
    }
}
