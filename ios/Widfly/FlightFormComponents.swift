import SwiftUI
import WidflyKit

struct WidflyFormSection<Content: View, Trailing: View>: View {
    let title: String
    let footer: String?
    @ViewBuilder let trailing: () -> Trailing
    @ViewBuilder let content: () -> Content

    init(
        _ title: String,
        footer: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.title = title
        self.footer = footer
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(title.uppercased())
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.mutedText)
                Spacer()
                trailing()
            }
            .padding(.horizontal, 4)

            VStack(spacing: 0) {
                content()
            }
            .padding(.horizontal, 14)
            .background(
                RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                    .fill(Theme.cardFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: Theme.cardCornerRadius, style: .continuous)
                            .strokeBorder(Theme.cardStroke, lineWidth: 0.7)
                    )
            )

            if let footer {
                Text(footer)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.mutedText)
                    .padding(.horizontal, 4)
            }
        }
    }
}

extension WidflyFormSection where Trailing == EmptyView {
    init(
        _ title: String,
        footer: String? = nil,
        @ViewBuilder content: @escaping () -> Content
    ) {
        self.init(title, footer: footer, trailing: { EmptyView() }, content: content)
    }
}

struct WidflyFormDivider: View {
    var body: some View {
        Rectangle()
            .fill(Theme.cardStroke.opacity(0.7))
            .frame(height: 0.6)
    }
}

struct WidflyDurationFilter: View {
    @Binding var isEnabled: Bool
    @Binding var maxHours: Double

    @State private var isDragging = false

    private let minHours: Double = 2
    private let maxLimitHours: Double = 30
    private let unlimitedValue: Double = 30.5
    private let step: Double = 0.5
    private let thumbSize: CGFloat = 32

    private var sliderValue: Double {
        guard isEnabled else { return unlimitedValue }
        let clamped = min(max(maxHours, minHours), maxLimitHours)
        return (clamped / step).rounded() * step
    }

    private var progress: CGFloat {
        CGFloat((sliderValue - minHours) / (unlimitedValue - minHours))
    }

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Max Flight Duration")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(displayValue)
                    .font(.system(size: 18, weight: .heavy).monospacedDigit())
                    .foregroundStyle(isEnabled ? Theme.amber : .white.opacity(0.85))
                    .contentTransition(.numericText())
            }

            GeometryReader { proxy in
                let usableWidth = max(1, proxy.size.width - thumbSize)
                let thumbCenterX = (thumbSize / 2) + usableWidth * progress

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.16))
                        .frame(height: 5)
                        .padding(.horizontal, thumbSize / 2)

                    Capsule()
                        .fill(isEnabled ? Theme.amber : Theme.amber.opacity(0.45))
                        .frame(width: max(5, usableWidth * progress), height: 5)
                        .padding(.leading, thumbSize / 2)

                    ZStack {
                        Circle()
                            .fill(Theme.amber)
                            .overlay(
                                Circle()
                                    .strokeBorder(Theme.background, lineWidth: 2.5)
                            )
                            .shadow(color: .black.opacity(0.35), radius: 5, y: 2)

                        Image(systemName: "airplane")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Theme.background)
                    }
                    .frame(width: thumbSize, height: thumbSize)
                    .scaleEffect(isDragging ? 1.1 : 1.0)
                    .position(x: thumbCenterX, y: proxy.size.height / 2)
                    .animation(.interactiveSpring(response: 0.2, dampingFraction: 0.75), value: isDragging)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { gesture in
                            if !isDragging { isDragging = true }
                            let rawFraction = (gesture.location.x - thumbSize / 2) / usableWidth
                            let clampedFraction = min(max(Double(rawFraction), 0), 1)
                            let rawValue = minHours + clampedFraction * (unlimitedValue - minHours)
                            let snapped = (rawValue / step).rounded() * step
                            apply(snapped)
                        }
                        .onEnded { _ in
                            isDragging = false
                        }
                )
            }
            .frame(height: 36)

            HStack {
                Text("2h")
                Spacer()
                Text("8h")
                Spacer()
                Text("16h")
                Spacer()
                Text("24h")
                Spacer()
                Text("Any")
            }
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .foregroundStyle(Theme.mutedText)
            .padding(.horizontal, 4)
        }
        .padding(.vertical, 14)
        .sensoryFeedback(.selection, trigger: sliderValue)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Max Flight Duration")
        .accessibilityValue(displayValue)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment:
                apply(min(unlimitedValue, sliderValue + step))
            case .decrement:
                apply(max(minHours, sliderValue - step))
            @unknown default:
                break
            }
        }
    }

    private func apply(_ value: Double) {
        if value > maxLimitHours {
            isEnabled = false
        } else {
            isEnabled = true
            maxHours = min(max(value, minHours), maxLimitHours)
        }
    }

    private var displayValue: String {
        guard isEnabled else { return "Any" }
        let total = Int((sliderValue * 60).rounded())
        let hours = total / 60
        let minutes = total % 60
        return minutes == 0 ? "≤ \(hours)h" : "≤ \(hours)h \(minutes)m"
    }
}

struct WidflyBaggageFilter: View {
    @Binding var selection: BaggageSelection

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("Baggage")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Text(selection.shortLabel)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(selection.isLight ? Theme.mutedText : Theme.amber)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }

            HStack(spacing: 8) {
                baggageTile(
                    title: "Light",
                    subtitle: "Personal",
                    systemName: "backpack.fill",
                    isSelected: selection.isLight,
                    showsCheckmark: false
                ) {
                    selection = .light
                }

                baggageTile(
                    title: "Cabin",
                    subtitle: "8 kg",
                    systemName: "suitcase.rolling.fill",
                    isSelected: selection.includeCabinBag,
                    showsCheckmark: true
                ) {
                    selection.includeCabinBag.toggle()
                }

                baggageTile(
                    title: "Checked",
                    subtitle: "20 kg",
                    systemName: "suitcase.fill",
                    isSelected: selection.includeCheckedBag,
                    showsCheckmark: true
                ) {
                    selection.includeCheckedBag.toggle()
                }
            }
        }
        .padding(.vertical, 14)
        .sensoryFeedback(.selection, trigger: selection)
    }

    private func baggageTile(
        title: String,
        subtitle: String,
        systemName: String,
        isSelected: Bool,
        showsCheckmark: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            ZStack(alignment: .topTrailing) {
                VStack(spacing: 5) {
                    Image(systemName: systemName)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(isSelected ? Theme.amber : Theme.mutedText)

                    Text(title)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(isSelected ? .white : .white.opacity(0.85))
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(Theme.mutedText)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .padding(.horizontal, 6)

                if showsCheckmark && isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.amber)
                        .padding(6)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isSelected ? Theme.amber.opacity(0.16) : Theme.background.opacity(0.72))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isSelected ? Theme.amber : Theme.cardStroke.opacity(0.8),
                                lineWidth: isSelected ? 1.2 : 0.7
                            )
                    )
            )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityLabel("\(title), \(subtitle)")
    }
}

struct AirportField: View {
    let title: String
    let placeholder: String
    @Binding var text: String
    @FocusState private var isFocused: Bool

    private var suggestions: [Airport] {
        AirportLookup.suggestions(for: text)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.mutedText)

            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse")
                    .foregroundStyle(Theme.amber)

                TextField(placeholder, text: $text)
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .focused($isFocused)
                    .foregroundStyle(.white)
                    .tint(Theme.amber)
            }

            if isFocused,
               !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !suggestions.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, airport in
                        if index > 0 {
                            WidflyFormDivider()
                        }
                        Button {
                            text = airport.code
                            isFocused = false
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(airport.displayTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.white)
                                    Text(airport.displaySubtitle)
                                        .font(.caption)
                                        .foregroundStyle(Theme.mutedText)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: "arrow.up.left")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(Theme.amber)
                            }
                            .padding(.vertical, 9)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(Theme.background.opacity(0.88))
                )
            }
        }
        .padding(.vertical, 13)
        .accessibilityLabel(title)
    }
}
