import SwiftUI

/// The only screen. One very large button and the last thing the assistant said.
/// Every word shown here is Danish.
struct TalkView: View {
    @ObservedObject var model: TalkViewModel

    var body: some View {
        VStack(spacing: 40) {
            Spacer()

            Text(model.spokenText)
                .font(.system(size: 40, weight: .medium, design: .rounded))
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.5)
                .padding(.horizontal, 40)
                .accessibilityAddTraits(.updatesFrequently)

            Spacer()

            Button(action: model.buttonTapped) {
                ZStack {
                    Circle()
                        .fill(model.state.color)
                        .shadow(radius: 12)
                    Text(model.state.label)
                        .font(.system(size: 44, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(24)
                }
                .frame(maxWidth: 420, maxHeight: 420)
                .aspectRatio(1, contentMode: .fit)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(model.state.label)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(red: 0.98, green: 0.96, blue: 0.92).ignoresSafeArea())
        .foregroundStyle(Color(red: 0.13, green: 0.13, blue: 0.16))
        .task { await model.prepare() }
    }
}

extension TalkViewModel.State {
    var label: String {
        switch self {
        case .idle: return "Tryk og tal"
        case .listening: return "Jeg lytter"
        case .thinking: return "Et øjeblik"
        case .speaking: return "Jeg svarer"
        case .needsPermission: return "Tryk for at give lov"
        }
    }

    var color: Color {
        switch self {
        case .idle, .needsPermission: return Color(red: 0.10, green: 0.45, blue: 0.35)
        case .listening: return Color(red: 0.80, green: 0.25, blue: 0.20)
        case .thinking: return Color(red: 0.45, green: 0.45, blue: 0.50)
        case .speaking: return Color(red: 0.15, green: 0.35, blue: 0.65)
        }
    }
}
