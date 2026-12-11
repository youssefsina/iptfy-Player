import SwiftUI

/// Streamly's mark: a rounded play triangle cut into five horizontal
/// "stream" bands. Same geometry as the app icon (scripts/brand/make-icon.swift).
struct BrandMarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        let height = min(rect.height, rect.width / 0.92)
        let width = height * 0.92
        let frame = CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
        let a = CGPoint(x: frame.minX, y: frame.minY), b = CGPoint(x: frame.maxX, y: frame.midY), c = CGPoint(x: frame.minX, y: frame.maxY)
        let radius = height * 0.09
        var triangle = Path()
        triangle.move(to: CGPoint(x: frame.minX, y: frame.midY))
        triangle.addArc(tangent1End: a, tangent2End: b, radius: radius)
        triangle.addArc(tangent1End: b, tangent2End: c, radius: radius)
        triangle.addArc(tangent1End: c, tangent2End: a, radius: radius)
        triangle.closeSubpath()

        let gap = height * 0.045
        let band = (height - gap * 4) / 5
        var bands = Path()
        for index in 0..<5 {
            bands.addRect(CGRect(x: frame.minX - 1, y: frame.minY + CGFloat(index) * (band + gap), width: width + 2, height: band))
        }
        return triangle.intersection(bands)
    }
}

/// The mark on the icon's indigo squircle (sidebar header, onboarding, About).
struct BrandMark: View {
    var size: CGFloat = 28

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.225, style: .continuous)
            .fill(LinearGradient(colors: [Color(nsColor: NSColor(hex: 0x7A7DF7)), Color(nsColor: NSColor(hex: 0x4F46E5)),
                                          Color(nsColor: NSColor(hex: 0x1E1B4B))],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay {
                BrandMarkShape()
                    .fill(.white)
                    .frame(width: size * 0.5, height: size * 0.54)
                    .offset(x: size * 0.04)
            }
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(size > 40 ? 0.25 : 0), radius: size * 0.08, y: size * 0.03)
            .accessibilityHidden(true)
    }
}

/// Mark + wordmark, used in the sidebar header.
struct BrandLockup: View {
    var body: some View {
        HStack(spacing: AppSpacing.xs) {
            BrandMark(size: 22)
            Text("iptfy Player")
                .font(.system(size: 15, weight: .bold, design: .rounded))
                .foregroundStyle(AppColors.textPrimary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("iptfy Player")
    }
}
