import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit

// MARK: - AmbientFilter

/// Core Image filter that adapts artwork white balance to ambient lighting.
///
/// `AmbientFilter` uses `CITemperatureAndTint` to simulate how artwork appears
/// under different ambient color temperatures. Display brightness is handled by
/// lightweight SwiftUI compositing so frequent sensor updates do not re-render
/// a 4K bitmap.
///
/// The filter pipeline is designed for 4K images displayed on Apple TV and retains
/// its `CIContext` across calls for optimal performance.
///
/// ## Color Temperature Mapping
///
/// The ``applyColorTemperature(to:colorTemperature:)`` method maps a Kelvin-like
/// color temperature value to the CITemperatureAndTint filter's neutral temperature:
///
/// | Input (K)  | Effect      | Target Neutral |
/// |------------|-------------|----------------|
/// | 6500       | Daylight    | (6500, 0)      |
/// | 5000       | Warm white  | (5000, 0)      |
/// | 2400       | Candlelight | (2400, 0)      |
///
/// ## Usage
///
/// ```swift
/// if let adjusted = await AmbientFilter.shared.applyColorTemperature(
///     to: originalImage,
///     colorTemperature: 3200
/// ) {
///     imageView.image = adjusted
/// }
/// ```
///
/// - Note: Rendering is actor-isolated so expensive Core Image work stays off
///   the main actor and the shared `CIContext` is used serially.
actor AmbientFilter {

    // MARK: - Singleton

    /// Shared instance used throughout the app.
    static let shared = AmbientFilter()

    /// Color temperature that leaves the source image unchanged.
    static let neutralColorTemperature = 6500.0

    /// Warmest color temperature accepted by the ambient filter.
    static let minimumColorTemperature = 2400.0

    /// Small tolerance used to avoid rendering at the neutral white point.
    private static let neutralTemperatureEpsilon = 0.001

    // MARK: - Private Properties

    /// Cached Core Image context for rendering. Metal-backed when available.
    ///
    /// `CIContext` is `Sendable` and thread-safe for rendering, so a single
    /// context is shared across all filter invocations.
    private let context: CIContext

    // MARK: - Initialization

    /// Creates a new ambient filter with a cached `CIContext`.
    init() {
        context = CIContext(options: [
            .useSoftwareRenderer: false,
            .highQualityDownsample: true,
        ])
    }

    // MARK: - Public API

    /// Applies an ambient color temperature adjustment to an image.
    ///
    /// `CITemperatureAndTint` shifts the white balance toward warm (low K) or
    /// neutral daylight (6500 K). Requests at the neutral daylight point return
    /// the original image directly to avoid a no-op full-frame render.
    ///
    /// - Parameters:
    ///   - image: The source `UIImage` to process.
    ///   - colorTemperature: Color temperature in Kelvin from 2400 (warm candlelight)
    ///     to 6500 (neutral daylight). Values are clamped to this range.
    /// - Returns: A new `UIImage` with white balance applied, the original image
    ///   when no adjustment is needed, or `nil` if rendering fails.
    func applyColorTemperature(to image: UIImage, colorTemperature: Double) -> UIImage? {
        guard let cgImage = image.cgImage else { return nil }

        let inputImage = CIImage(cgImage: cgImage)

        let clampedTemperature = min(
            max(colorTemperature, Self.minimumColorTemperature),
            Self.neutralColorTemperature
        )
        if abs(clampedTemperature - Self.neutralColorTemperature) <= Self.neutralTemperatureEpsilon {
            return image
        }

        // Treat the source as daylight-balanced and adapt it to the requested
        // display white point.
        let temperatureFilter = CIFilter.temperatureAndTint()
        temperatureFilter.inputImage = inputImage
        temperatureFilter.neutral = CIVector(x: Self.neutralColorTemperature, y: 0)
        temperatureFilter.targetNeutral = CIVector(x: CGFloat(clampedTemperature), y: 0)

        guard let outputImage = temperatureFilter.outputImage else { return nil }

        // Render to CGImage
        guard let renderedCGImage = context.createCGImage(
            outputImage,
            from: inputImage.extent
        ) else { return nil }

        return UIImage(cgImage: renderedCGImage, scale: image.scale, orientation: image.imageOrientation)
    }
}
