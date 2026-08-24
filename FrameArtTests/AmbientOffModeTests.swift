import Testing
import CoreGraphics
import Foundation
import UIKit
@testable import FrameArtKit

/// Regression tests for ambient off mode color temperature handling.
@Suite("Ambient Off Mode")
struct AmbientOffModeTests {

    @Test("Off mode leaves color temperature neutral")
    @MainActor
    func offModeLeavesColorTemperatureNeutral() async throws {
        let state = FrameArtState()
        state.ambientMode = .off
        state.brightness = 0.25
        state.colorTemperature = 2700
        state.isEcoMode = true

        let controller = AmbientController()
        controller.configure(appState: state, bridge: OffModeHomeKitBridge())

        await controller.switchMode(to: .off)

        #expect(state.brightness == 1.0)
        #expect(state.colorTemperature == AmbientFilter.neutralColorTemperature)
        #expect(state.isEcoMode == false)

        let image = Self.makeImage(color: .gray)
        let filtered = try #require(await AmbientFilter().applyColorTemperature(
            to: image,
            colorTemperature: state.colorTemperature
        ))
        #expect(filtered === image)
    }

    @Test("Neutral color temperature returns the source image")
    func neutralColorTemperatureReturnsSourceImage() async throws {
        let image = Self.makeImage(color: .gray)

        let filtered = try #require(await AmbientFilter().applyColorTemperature(
            to: image,
            colorTemperature: AmbientFilter.neutralColorTemperature - 0.0005
        ))

        #expect(filtered === image)
    }

    @Test("Warm color temperature still adjusts image")
    func warmColorTemperatureAdjustsImage() async throws {
        let image = Self.makeImage(color: .gray)
        let originalPixel = try Self.pixel(in: image)

        let filtered = try #require(await AmbientFilter().applyColorTemperature(
            to: image,
            colorTemperature: 2700
        ))
        let filteredPixel = try Self.pixel(in: filtered)

        #expect(filtered !== image)
        #expect(Self.pixelDistance(originalPixel, filteredPixel) > 0.01)
        #expect(filteredPixel.red > filteredPixel.blue)
    }

    @Test("Color temperature clamps to documented bounds")
    func colorTemperatureClampsToDocumentedBounds() async throws {
        let image = Self.makeImage(color: .gray)
        let filter = AmbientFilter()

        let belowMinimum = try #require(await filter.applyColorTemperature(
            to: image,
            colorTemperature: 1000
        ))
        let atMinimum = try #require(await filter.applyColorTemperature(
            to: image,
            colorTemperature: AmbientFilter.minimumColorTemperature
        ))
        let aboveMaximum = try #require(await filter.applyColorTemperature(
            to: image,
            colorTemperature: 9000
        ))

        #expect(Self.pixelDistance(try Self.pixel(in: belowMinimum), try Self.pixel(in: atMinimum)) < 0.01)
        #expect(aboveMaximum === image)
    }
}

private extension AmbientOffModeTests {

    struct Pixel {
        let red: Double
        let green: Double
        let blue: Double
        let alpha: Double
    }

    @MainActor
    final class OffModeHomeKitBridge: HomeKitBridgeProtocol {
        var selectedRoomName: String?
        var availableSensorRooms: [SensorRoom] = []

        func requestAuthorization() {}
        func currentLux() async -> Double? { nil }
        func isOccupied() async -> Bool? { nil }
        func startOccupancyMonitoring(onChange: @escaping @MainActor (Bool) -> Void) {}
        func stopOccupancyMonitoring() {}
        func areLightsOn(ids: Set<String>) async -> Bool? { nil }
        func averageBrightness(ids: Set<String>) async -> Double? { nil }
    }

    static func makeImage(color: UIColor, size: CGSize = CGSize(width: 8, height: 8)) -> UIImage {
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { context in
            color.setFill()
            context.fill(CGRect(origin: .zero, size: size))
        }
    }

    static func pixel(in image: UIImage) throws -> Pixel {
        let width = 1
        let height = 1
        var bytes = [UInt8](repeating: 0, count: 4)
        let bytesPerRow = bytes.count
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let cgImage = try #require(image.cgImage)
        let bitmapInfo = CGBitmapInfo.byteOrder32Big.rawValue
            | CGImageAlphaInfo.premultipliedLast.rawValue

        try bytes.withUnsafeMutableBytes { rawBuffer in
            let context = try #require(CGContext(
                data: rawBuffer.baseAddress,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: bytesPerRow,
                space: colorSpace,
                bitmapInfo: bitmapInfo
            ))
            context.interpolationQuality = .none
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        }

        return Pixel(
            red: Double(bytes[0]) / 255.0,
            green: Double(bytes[1]) / 255.0,
            blue: Double(bytes[2]) / 255.0,
            alpha: Double(bytes[3]) / 255.0
        )
    }

    static func pixelDistance(_ lhs: Pixel, _ rhs: Pixel) -> Double {
        abs(lhs.red - rhs.red)
            + abs(lhs.green - rhs.green)
            + abs(lhs.blue - rhs.blue)
            + abs(lhs.alpha - rhs.alpha)
    }
}
