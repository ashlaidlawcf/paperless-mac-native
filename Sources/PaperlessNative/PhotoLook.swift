import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI

/// Light and color adjustments. Zero is unchanged; shadows run 0–1, the rest −1–1.
struct PhotoLook: Codable, Equatable, Sendable {
    var brightness = 0.0
    var shadows = 0.0
    var contrast = 0.0
    var color = 0.0

    static let neutral = PhotoLook()
    /// A starting point for e-ink, whose white is duller than a Mac display's.
    static let eInk = PhotoLook(brightness: 0.3, shadows: 0.35, contrast: 0.15, color: 0.25)

    // Filters run on display values, so the sliders feel even from dark to light.
    private static let context = CIContext(options: [
        .workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any,
    ])

    func apply(to image: CGImage) -> CGImage? {
        guard self != .neutral else { return image }
        var result = CIImage(cgImage: image)
        let extent = result.extent
        if shadows != 0 {
            let filter = CIFilter.highlightShadowAdjust()
            filter.inputImage = result
            filter.shadowAmount = Float(shadows)
            filter.highlightAmount = 1
            result = filter.outputImage ?? result
        }
        if brightness != 0 {
            // Gamma lifts the middle tones and leaves black and white where they are.
            let filter = CIFilter.gammaAdjust()
            filter.inputImage = result
            filter.power = Float(pow(2, -brightness))
            result = filter.outputImage ?? result
        }
        if contrast != 0 || color != 0 {
            let filter = CIFilter.colorControls()
            filter.inputImage = result
            filter.contrast = Float(1 + contrast * 0.5)
            filter.saturation = Float(1 + color)
            result = filter.outputImage ?? result
        }
        return Self.context.createCGImage(result, from: extent, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }
}

struct LookControls: View {
    @Binding var look: PhotoLook

    var body: some View {
        VStack(spacing: 8) {
            Grid(horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    slider("Brightness", "sun.max", $look.brightness, -1...1)
                    slider("Contrast", "circle.lefthalf.filled", $look.contrast, -1...1)
                }
                GridRow {
                    slider("Shadows", "shadow", $look.shadows, 0...1)
                    slider("Color", "paintpalette", $look.color, -1...1)
                }
            }
            HStack {
                Button("Brighten for E-Ink") { look = .eInk }
                    .help("A starting point for photos that look dark on the frame")
                Button("Reset Light & Color") { look = .neutral }
                    .disabled(look == .neutral)
            }
            .buttonStyle(.glass)
            .controlSize(.small)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
    }

    private func slider(_ name: String, _ symbol: String, _ value: Binding<Double>, _ range: ClosedRange<Double>) -> some View {
        HStack(spacing: 8) {
            Label(name, systemImage: symbol)
                .font(.callout)
                .frame(width: 110, alignment: .leading)
            Slider(value: value, in: range)
                .accessibilityLabel(name)
                .frame(minWidth: 120, maxWidth: 190)
        }
    }
}
