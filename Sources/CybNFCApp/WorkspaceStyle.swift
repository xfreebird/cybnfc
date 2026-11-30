import SwiftUI
import AppKit

enum WorkspaceStyle {
    static let accent = adaptive(light: 0x5742C0, dark: 0xB3A4FF)
    static let actionFill = adaptive(light: 0x5742C0, dark: 0x6045AE)
    static let canvas = adaptive(light: 0xF7F7FB, dark: 0x17171D)
    static let surface = adaptive(light: 0xFFFFFF, dark: 0x23232C)
    static let stroke = adaptive(light: 0xDFDFE8, dark: 0x41414C)
    static let success = adaptive(light: 0x1A7257, dark: 0x72DAB1)

    private static func adaptive(light: Int, dark: Int) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let value = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat((value >> 16) & 255) / 255,
                           green: CGFloat((value >> 8) & 255) / 255,
                           blue: CGFloat(value & 255) / 255, alpha: 1)
        })
    }
}

struct TagStillLife: View {
    private static let artwork: NSImage? = {
        let url = Bundle.main.url(forResource: "TagStillLife", withExtension: "jpg")
            ?? Bundle.module.url(forResource: "TagStillLife", withExtension: "jpg")
        return url.flatMap { NSImage(contentsOf: $0) }
    }()

    var body: some View {
        if let image = Self.artwork {
            Image(nsImage: image)
                .resizable()
                .mask(edgeFade(from: .leading, to: .trailing))
                .mask(edgeFade(from: .top, to: .bottom))
                .aspectRatio(image.size.width / image.size.height, contentMode: .fit)
                .accessibilityHidden(true)
        }
    }

    private func edgeFade(from start: UnitPoint, to end: UnitPoint) -> LinearGradient {
        LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.08),
                               .init(color: .black, location: 0.92), .init(color: .clear, location: 1)],
                       startPoint: start, endPoint: end)
    }
}

enum WorkspaceStepStatus {
    case active, upcoming, complete, skipped

    var label: String {
        switch self {
        case .active: "Current step"
        case .upcoming: "Upcoming"
        case .complete: "Complete"
        case .skipped: "Skipped"
        }
    }

    var color: Color {
        switch self {
        case .active: WorkspaceStyle.accent
        case .complete: WorkspaceStyle.success
        case .skipped, .upcoming: .secondary
        }
    }
}

struct WorkspaceStep<Content: View>: View {
    let number: Int
    let title: String
    let status: WorkspaceStepStatus
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 15) {
            Group {
                if status == .complete {
                    Image(systemName: "checkmark").font(.system(size: 13, weight: .bold))
                } else {
                    Text(String(number)).font(.system(size: 14, weight: .semibold, design: .rounded))
                }
            }
            .foregroundStyle(status.color)
            .frame(width: 30, height: 30)
            .background(status.color.opacity(0.12), in: Circle())
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .accessibilityLabel("Step \(number). \(title)")
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 4)
                    Text(status.label)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(status.color)
                }
                content
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(WorkspaceStyle.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(status == .active ? WorkspaceStyle.accent.opacity(0.55) : WorkspaceStyle.stroke)
        }
        .accessibilityElement(children: .contain)
    }
}
