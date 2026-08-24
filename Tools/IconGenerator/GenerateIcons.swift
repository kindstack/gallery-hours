//
//  GenerateIcons.swift
//  FrameArt — Icon Generator
//
//  A standalone macOS command-line renderer that produces the complete tvOS
//  brand asset catalog for FrameArt: the layered parallax app icon, the App
//  Store icon, and both Top Shelf images.
//
//  ## Why this exists
//
//  tvOS app icons are not flat images. They are *layered image stacks* that
//  the system separates in 3D as the focus engine tilts them. Authoring those
//  by hand across four layers, two scale factors and four asset sizes is
//  tedious and error prone, so the artwork is generated procedurally instead.
//  Re-running this tool regenerates every pixel deterministically.
//
//  ## The artwork
//
//  The treatment is called *Night Window*: a thin, luminous gold aperture
//  holding a swirling post-impressionist night sky, surrounded by deep,
//  quiet darkness. The brushwork is produced by integrating streamlines
//  through a vortex flow field and painting each streamline as an impasto
//  stroke — a body colour flanked by a darker trough and a lighter crest,
//  which is what makes thick oil paint legible at small sizes.
//
//  All artwork here is original and generated from first principles. Vincent
//  van Gogh's *The Starry Night* (1889) is in the public domain; this is a
//  stylistic homage to that idiom, not a reproduction of the painting.
//
//  ## Determinism
//
//  Every random draw is taken through `SplitMix64.unit()`, which always
//  consumes exactly one 64-bit word. Ranges are then mapped by hand. This
//  matters: `Double.random(in:using:)` consumes a *variable* number of words
//  depending on the width of the range, which would desynchronise the stream
//  between the 1x, 2x and App Store renders and produce three different
//  compositions instead of one composition at three resolutions.
//
//  ## Usage
//
//      swift Tools/IconGenerator/GenerateIcons.swift [catalogPath] [--preview <png>]
//
//  The default catalog path is `FrameArt/Assets.xcassets`, resolved relative
//  to the current working directory. The tool writes the whole
//  `App Icon.brandassets` tree, including every `Contents.json`. Passing
//  `--preview` additionally writes a flattened composite of all four layers,
//  which is useful for reviewing the artwork without opening Xcode.
//
//  The catalog directory is deleted before it is rewritten, so stale slices
//  cannot linger and silently ship. Because that deletion is recursive, the
//  path must end in `.xcassets` and options are parsed explicitly rather than
//  positionally — a mistyped argument must never be able to remove a source
//  tree.
//
//  Requires macOS; it links AppKit for image encoding and is never compiled
//  into the tvOS app. `Tools/` is deliberately excluded from every target in
//  `project.yml`.
//

import AppKit
import CoreGraphics
import Foundation

// MARK: - Deterministic random numbers

/// A small, seedable pseudo-random generator based on SplitMix64.
///
/// Every helper funnels through ``unit()`` so that a given seed always
/// consumes the same number of words regardless of the ranges requested.
/// See the file header for why that property is required.
struct SplitMix64 {
    private var state: UInt64

    /// Creates a generator seeded with `seed`.
    init(seed: UInt64) {
        self.state = seed
    }

    /// Advances the generator and returns the next raw 64-bit word.
    private mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// Returns a uniformly distributed value in `0..<1`, consuming exactly
    /// one word of generator state.
    mutating func unit() -> Double {
        Double(next() >> 11) * 0x1p-53
    }

    /// Returns a uniformly distributed value in the closed range.
    mutating func range(_ lower: Double, _ upper: Double) -> Double {
        lower + (upper - lower) * unit()
    }

    /// Returns a uniformly distributed integer in the closed range.
    mutating func int(_ lower: Int, _ upper: Int) -> Int {
        guard upper > lower else { return lower }
        return lower + Int(unit() * Double(upper - lower + 1)) % (upper - lower + 1)
    }

    /// Returns a random element of `items`.
    mutating func pick<T>(_ items: [T]) -> T {
        items[min(items.count - 1, Int(unit() * Double(items.count)))]
    }
}

// MARK: - Colour

/// The Night Window palette, plus small colour utilities.
///
/// Colours are declared as 24-bit sRGB hex literals for legibility and
/// converted lazily; `CGColor` instances are cheap enough to build inline.
enum Palette {
    /// Builds an sRGB colour from a 24-bit hex literal.
    static func hex(_ value: UInt32, alpha: Double = 1.0) -> CGColor {
        CGColor(
            srgbRed: Double((value >> 16) & 0xFF) / 255.0,
            green: Double((value >> 8) & 0xFF) / 255.0,
            blue: Double(value & 0xFF) / 255.0,
            alpha: alpha
        )
    }

    /// Linearly interpolates between two sRGB colours.
    static func mix(_ a: CGColor, _ b: CGColor, _ t: Double) -> CGColor {
        let ca = a.components ?? [0, 0, 0, 1]
        let cb = b.components ?? [0, 0, 0, 1]
        let k = max(0.0, min(1.0, t))
        return CGColor(
            srgbRed: ca[0] + (cb[0] - ca[0]) * k,
            green: ca[1] + (cb[1] - ca[1]) * k,
            blue: ca[2] + (cb[2] - ca[2]) * k,
            alpha: ca[3] + (cb[3] - ca[3]) * k
        )
    }

    /// Returns the colour with a replaced alpha component.
    static func alpha(_ color: CGColor, _ value: Double) -> CGColor {
        color.copy(alpha: max(0.0, min(1.0, value))) ?? color
    }

    // Surrounding night
    static let voidDeep = hex(0x03060F)
    static let voidMid = hex(0x0A1430)
    static let voidSoft = hex(0x0D1A3E)

    // Sky inside the aperture
    static let nightMid = hex(0x102048)
    static let cobalt = hex(0x1B3E8F)
    static let cobaltBright = hex(0x2560B8)
    static let cerulean = hex(0x3C86D0)
    static let paleBlue = hex(0x8FC1E8)
    static let mist = hex(0xCFE3F5)

    // Gold and light
    static let gold = hex(0xF0BE4B)
    static let goldBright = hex(0xFFD974)
    static let goldRail = hex(0xF3CE79)
    static let cream = hex(0xFFF4CE)
    static let amber = hex(0xE39A32)
}

// MARK: - Vector maths

/// A minimal 2D vector.
struct V2 {
    var x: Double
    var y: Double

    static func + (lhs: V2, rhs: V2) -> V2 { V2(x: lhs.x + rhs.x, y: lhs.y + rhs.y) }
    static func - (lhs: V2, rhs: V2) -> V2 { V2(x: lhs.x - rhs.x, y: lhs.y - rhs.y) }
    static func * (lhs: V2, rhs: Double) -> V2 { V2(x: lhs.x * rhs, y: lhs.y * rhs) }

    /// The Euclidean length.
    var length: Double { (x * x + y * y).squareRoot() }

    /// The vector scaled to unit length, or the zero vector if degenerate.
    var normalized: V2 {
        let l = length
        return l < 1e-9 ? V2(x: 0, y: 0) : V2(x: x / l, y: y / l)
    }

    /// The vector rotated a quarter turn counter-clockwise.
    var perpendicular: V2 { V2(x: -y, y: x) }

    /// The equivalent `CGPoint`.
    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

/// A swirl centre in the flow field.
///
/// Streamlines orbit the centre at a rate given by ``strength`` while being
/// pulled inward or pushed outward by ``inflow``. Both effects decay
/// exponentially with distance over ``radius``.
struct Vortex {
    /// The centre of rotation, in canvas coordinates.
    var center: V2
    /// Angular strength; positive values rotate counter-clockwise.
    var strength: Double
    /// The exponential falloff distance, in canvas units.
    var radius: Double
    /// Radial bias. Negative values spiral inward.
    var inflow: Double
}

// MARK: - Icon layers

/// The parallax layers of the app icon, ordered back to front.
///
/// The tvOS focus engine offsets these independently as the icon tilts, so
/// each layer is rendered full-bleed with transparency where it is empty.
///
/// - Note: ``window`` deliberately contains *both* the swirl and the gold
///   rail. The swirl's rounded-rectangle clip is baked into its pixels, so
///   separating the two would let the clip silhouette slide out from behind
///   the rail during parallax and expose a hard, obviously wrong edge.
enum IconLayer: String, CaseIterable {
    /// The night gradient and the radial glow behind the aperture.
    case back = "Back"
    /// Sparse stars scattered through the surrounding darkness.
    case stars = "Stars"
    /// The gold aperture and the swirling sky it contains.
    case window = "Window"
    /// Bloom, rail sheen and drifting motes, floating in front of everything.
    case light = "Light"

    /// The layers ordered front-most first, matching the order that an
    /// `.imagestack` `Contents.json` expects.
    static var frontToBack: [IconLayer] { [.light, .window, .stars, .back] }
}

// MARK: - Painting engine

/// Renders the Night Window artwork at an arbitrary resolution.
///
/// All geometry is expressed as a fraction of the canvas, so a single
/// implementation serves the 400×240 home-screen icon, its 800×480 @2x
/// companion, and the 1280×768 App Store icon without any per-size tuning.
struct NightWindowRenderer {
    /// Canvas width in pixels.
    let width: Double
    /// Canvas height in pixels.
    let height: Double

    /// Creates a renderer for a canvas of the given pixel dimensions.
    init(width: Double, height: Double) {
        self.width = width
        self.height = height
    }

    /// The full canvas rectangle.
    private var canvas: CGRect {
        CGRect(x: 0, y: 0, width: width, height: height)
    }

    /// The rectangle occupied by the gold aperture.
    private var apertureRect: CGRect {
        CGRect(
            x: width * 0.205,
            y: height * 0.165,
            width: width * 0.590,
            height: height * 0.670
        )
    }

    /// The corner radius of the gold aperture.
    private var apertureRadius: Double { height * 0.055 }

    /// The stroked width of the gold rail.
    private var railWidth: Double { height * 0.026 }

    /// The rounded-rectangle path of the gold aperture, along the rail's
    /// centre line.
    private var aperturePath: CGPath {
        CGPath(
            roundedRect: apertureRect,
            cornerWidth: apertureRadius,
            cornerHeight: apertureRadius,
            transform: nil
        )
    }

    // MARK: Flow field

    /// Evaluates the combined vortex field at a point.
    private func flow(at point: V2, vortices: [Vortex], drift: V2) -> V2 {
        var accumulated = drift
        for vortex in vortices {
            let delta = point - vortex.center
            let distance = max(delta.length, 1.0)
            let falloff = exp(-distance / vortex.radius)
            accumulated = accumulated
                + delta.normalized.perpendicular * (vortex.strength * falloff)
                + delta.normalized * (vortex.inflow * falloff)
        }
        return accumulated.normalized
    }

    /// Integrates a streamline through the flow field using forward Euler.
    ///
    /// Integration stops early once the curve wanders well outside the
    /// canvas, which keeps stroke counts meaningful near the edges.
    private func streamline(
        from origin: V2,
        steps: Int,
        stepSize: Double,
        vortices: [Vortex],
        drift: V2
    ) -> [V2] {
        var points: [V2] = [origin]
        var cursor = origin
        for _ in 0..<steps {
            cursor = cursor + flow(at: cursor, vortices: vortices, drift: drift) * stepSize
            points.append(cursor)
            let escaped = cursor.x < -width * 0.4 || cursor.x > width * 1.4
                || cursor.y < -height * 0.4 || cursor.y > height * 1.4
            if escaped { break }
        }
        return points
    }

    /// Appends a polyline to `path`, smoothed with quadratic midpoint joins.
    private func addSmoothed(_ points: [V2], to path: CGMutablePath) {
        guard points.count > 1 else { return }
        path.move(to: points[0].cgPoint)
        guard points.count > 2 else {
            path.addLine(to: points[1].cgPoint)
            return
        }
        for index in 1..<(points.count - 1) {
            let midpoint = (points[index] + points[index + 1]) * 0.5
            path.addQuadCurve(to: midpoint.cgPoint, control: points[index].cgPoint)
        }
        path.addLine(to: points[points.count - 1].cgPoint)
    }

    /// Paints one impasto brush stroke.
    ///
    /// Three passes are drawn: a darker trough offset down-right, the body
    /// colour, and a narrower lighter crest offset up-left. The offsets are
    /// proportional to the stroke width, which is what preserves the sense of
    /// raised paint when the icon is scaled down.
    private func impasto(
        _ context: CGContext,
        points: [V2],
        color: CGColor,
        strokeWidth: Double,
        opacity: Double,
        crestStrength: Double = 0.55
    ) {
        guard points.count > 1 else { return }
        let body = CGMutablePath()
        addSmoothed(points, to: body)

        context.saveGState()
        context.setLineCap(.round)
        context.setLineJoin(.round)

        context.saveGState()
        context.translateBy(x: strokeWidth * 0.18, y: -strokeWidth * 0.18)
        context.setStrokeColor(
            Palette.alpha(Palette.mix(color, Palette.voidDeep, 0.55), opacity * 0.70)
        )
        context.setLineWidth(strokeWidth)
        context.addPath(body)
        context.strokePath()
        context.restoreGState()

        context.setStrokeColor(Palette.alpha(color, opacity))
        context.setLineWidth(strokeWidth)
        context.addPath(body)
        context.strokePath()

        context.saveGState()
        context.translateBy(x: -strokeWidth * 0.16, y: strokeWidth * 0.16)
        context.setStrokeColor(
            Palette.alpha(Palette.mix(color, Palette.mist, crestStrength), opacity * 0.80)
        )
        context.setLineWidth(strokeWidth * 0.34)
        context.addPath(body)
        context.strokePath()
        context.restoreGState()

        context.restoreGState()
    }

    /// Paints a field of swirling impasto strokes seeded within `bounds`.
    private func paintSwirl(
        _ context: CGContext,
        rng: inout SplitMix64,
        vortices: [Vortex],
        drift: V2,
        strokeCount: Int,
        widthRange: ClosedRange<Double>,
        stepRange: ClosedRange<Int>,
        stepSize: Double,
        colors: [CGColor],
        opacityRange: ClosedRange<Double>,
        bounds: CGRect
    ) {
        for _ in 0..<strokeCount {
            let origin = V2(
                x: rng.range(Double(bounds.minX), Double(bounds.maxX)),
                y: rng.range(Double(bounds.minY), Double(bounds.maxY))
            )
            let steps = rng.int(stepRange.lowerBound, stepRange.upperBound)
            let path = streamline(
                from: origin,
                steps: steps,
                stepSize: stepSize,
                vortices: vortices,
                drift: drift
            )
            guard path.count > 2 else { continue }
            let base = rng.pick(colors)
            let warmth = rng.unit()
            let tinted = Palette.mix(
                base,
                Palette.mix(Palette.paleBlue, Palette.gold, warmth),
                rng.range(0.0, 0.22)
            )
            impasto(
                context,
                points: path,
                color: tinted,
                strokeWidth: rng.range(widthRange.lowerBound, widthRange.upperBound),
                opacity: rng.range(opacityRange.lowerBound, opacityRange.upperBound)
            )
        }
    }

    /// Draws a glowing point of light: stacked haloes plus a solid core.
    private func star(
        _ context: CGContext,
        at point: V2,
        coreRadius: Double,
        haloRadius: Double,
        core: CGColor = Palette.cream,
        halo: CGColor = Palette.gold,
        intensity: Double = 1.0
    ) {
        context.saveGState()
        let ringCount = 7
        for ring in stride(from: ringCount, through: 1, by: -1) {
            let t = Double(ring) / Double(ringCount)
            let radius = haloRadius * t
            let ringAlpha = 0.16 * (1.0 - t) * intensity + 0.02
            context.setFillColor(
                Palette.alpha(Palette.mix(halo, core, 1.0 - t), ringAlpha)
            )
            context.fillEllipse(
                in: CGRect(
                    x: point.x - radius, y: point.y - radius,
                    width: radius * 2, height: radius * 2
                )
            )
        }
        context.setFillColor(Palette.alpha(core, min(1.0, 0.95 * intensity)))
        context.fillEllipse(
            in: CGRect(
                x: point.x - coreRadius, y: point.y - coreRadius,
                width: coreRadius * 2, height: coreRadius * 2
            )
        )
        context.restoreGState()
    }

    /// Fills a rectangle with a vertical gradient.
    private func verticalGradient(
        _ context: CGContext,
        in rect: CGRect,
        stops: [(Double, CGColor)]
    ) {
        guard let gradient = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: stops.map(\.1) as CFArray,
            locations: stops.map { CGFloat($0.0) }
        ) else { return }
        context.saveGState()
        context.addRect(rect)
        context.clip()
        context.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
        context.restoreGState()
    }

    // MARK: Layer rendering

    /// Draws a single parallax layer into `context`.
    ///
    /// - Parameters:
    ///   - context: A bitmap context sized to this renderer's canvas.
    ///   - layer: Which parallax layer to paint.
    func draw(_ context: CGContext, layer: IconLayer) {
        context.setShouldAntialias(true)
        context.setAllowsAntialiasing(true)
        context.interpolationQuality = .high

        switch layer {
        case .back: drawBackLayer(context)
        case .stars: drawStarsLayer(context)
        case .window: drawWindowLayer(context)
        case .light: drawLightLayer(context)
        }
    }

    /// Draws every layer into one context, producing the flattened artwork.
    ///
    /// Used for the preview sheet and as a sanity check that the layer
    /// decomposition still composites back to the intended design.
    func drawFlattened(_ context: CGContext) {
        for layer in IconLayer.allCases {
            draw(context, layer: layer)
        }
    }

    /// The opaque night backdrop and the glow that sits behind the aperture.
    private func drawBackLayer(_ context: CGContext) {
        verticalGradient(context, in: canvas, stops: [
            (0.0, Palette.voidDeep),
            (0.55, Palette.voidSoft),
            (1.0, Palette.hex(0x040711)),
        ])

        let center = CGPoint(x: canvas.midX, y: canvas.midY)
        guard let glow = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                Palette.alpha(Palette.cobaltBright, 0.42),
                Palette.alpha(Palette.cobalt, 0.12),
                Palette.alpha(Palette.voidDeep, 0.0),
            ] as CFArray,
            locations: [0.0, 0.55, 1.0]
        ) else { return }

        context.saveGState()
        context.drawRadialGradient(
            glow,
            startCenter: center, startRadius: 0,
            endCenter: center, endRadius: height * 0.78,
            options: []
        )
        context.restoreGState()
    }

    /// Sparse stars in the darkness around the aperture.
    ///
    /// These are kept off the backdrop so that parallax lets them drift over
    /// the gradient, which reads as real depth rather than a flat texture.
    private func drawStarsLayer(_ context: CGContext) {
        let placements: [(x: Double, y: Double, core: Double, halo: Double, intensity: Double)] = [
            (0.095, 0.780, 0.014, 0.070, 0.65),
            (0.905, 0.250, 0.012, 0.060, 0.55),
            (0.120, 0.180, 0.008, 0.040, 0.40),
            (0.880, 0.795, 0.009, 0.046, 0.45),
        ]
        for placement in placements {
            star(
                context,
                at: V2(x: width * placement.x, y: height * placement.y),
                coreRadius: height * placement.core,
                haloRadius: height * placement.halo,
                intensity: placement.intensity
            )
        }
    }

    /// The aperture: the swirling sky, clipped, plus the gold rail.
    private func drawWindowLayer(_ context: CGContext) {
        var rng = SplitMix64(seed: 0x1357_ACE0)
        let rect = apertureRect
        let path = aperturePath

        context.saveGState()
        context.addPath(path)
        context.clip()

        if let interior = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [Palette.hex(0x16357A), Palette.hex(0x0A1738)] as CFArray,
            locations: [0.0, 1.0]
        ) {
            context.drawLinearGradient(
                interior,
                start: CGPoint(x: rect.minX, y: rect.maxY),
                end: CGPoint(x: rect.maxX, y: rect.minY),
                options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
            )
        }

        let eye = V2(x: Double(rect.midX), y: Double(rect.midY))
        let vortices = [
            Vortex(center: eye, strength: 1.5, radius: height * 0.55, inflow: -0.38)
        ]
        let seedBounds = rect.insetBy(dx: -width * 0.10, dy: -height * 0.10)

        paintSwirl(
            context, rng: &rng, vortices: vortices, drift: V2(x: 0.18, y: 0.0),
            strokeCount: 150,
            widthRange: (height * 0.016)...(height * 0.040),
            stepRange: 26...58,
            stepSize: height * 0.019,
            colors: [Palette.cobalt, Palette.cobaltBright, Palette.cerulean, Palette.nightMid],
            opacityRange: 0.45...0.92,
            bounds: seedBounds
        )

        paintSwirl(
            context, rng: &rng, vortices: vortices, drift: V2(x: 0.18, y: 0.0),
            strokeCount: 34,
            widthRange: (height * 0.010)...(height * 0.024),
            stepRange: 20...48,
            stepSize: height * 0.019,
            colors: [Palette.gold, Palette.goldBright, Palette.cream],
            opacityRange: 0.35...0.75,
            bounds: rect
        )

        context.restoreGState()

        // The rail is drawn last and in this same layer so that it always
        // covers the clipped edge of the swirl, at every parallax offset.
        context.saveGState()
        context.setLineWidth(railWidth)
        context.setStrokeColor(Palette.alpha(Palette.goldRail, 0.95))
        context.setShadow(
            offset: .zero,
            blur: height * 0.06,
            color: Palette.alpha(Palette.gold, 0.55)
        )
        context.addPath(path)
        context.strokePath()
        context.restoreGState()
    }

    /// Light that floats in front of the window: the core bloom, a sheen
    /// sliding across the rail, and a few drifting motes.
    private func drawLightLayer(_ context: CGContext) {
        let rect = apertureRect
        let eye = V2(x: Double(rect.midX), y: Double(rect.midY))

        star(
            context,
            at: eye,
            coreRadius: height * 0.040,
            haloRadius: height * 0.200,
            intensity: 1.0
        )

        drawRailSheen(context)

        var rng = SplitMix64(seed: 0x2468_BD31)
        for _ in 0..<7 {
            let point = V2(x: width * rng.unit(), y: height * rng.unit())
            // Keep motes out of the aperture so they do not muddy the swirl.
            if rect.insetBy(dx: -width * 0.02, dy: -height * 0.02).contains(point.cgPoint) {
                continue
            }
            star(
                context,
                at: point,
                coreRadius: height * rng.range(0.003, 0.006),
                haloRadius: height * rng.range(0.014, 0.028),
                intensity: rng.range(0.20, 0.40)
            )
        }
    }

    /// Strokes a bright highlight along the rail, faded out diagonally.
    ///
    /// The fade is applied by drawing into a transparency layer and then
    /// compositing an alpha gradient with `.destinationIn`, which masks the
    /// stroke without needing a separate mask image. Because this lives on
    /// the front-most parallax layer, the highlight slides across the rail as
    /// the icon tilts, reading as a genuine specular reflection.
    private func drawRailSheen(_ context: CGContext) {
        guard let fade = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                Palette.alpha(Palette.cream, 1.0),
                Palette.alpha(Palette.cream, 0.35),
                Palette.alpha(Palette.cream, 0.0),
            ] as CFArray,
            locations: [0.0, 0.45, 1.0]
        ) else { return }

        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)

        context.setLineWidth(railWidth * 0.45)
        context.setLineCap(.round)
        context.setStrokeColor(Palette.alpha(Palette.hex(0xFFF6DA), 0.85))
        context.addPath(aperturePath)
        context.strokePath()

        context.setBlendMode(.destinationIn)
        context.drawLinearGradient(
            fade,
            start: CGPoint(x: apertureRect.minX, y: apertureRect.maxY),
            end: CGPoint(x: apertureRect.maxX, y: apertureRect.minY),
            options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
        )
        context.setBlendMode(.normal)

        context.endTransparencyLayer()
        context.restoreGState()
    }

    // MARK: Top Shelf

    /// Renders a flat, full-bleed Top Shelf banner.
    ///
    /// Top Shelf images are far wider than the icon (up to 3.2:1), so the
    /// icon composition is not simply stretched. Instead the swirl runs
    /// full-bleed across the whole banner, the aperture motif is placed
    /// right of centre to carry the branding, and the lower left is kept
    /// deliberately dark and quiet because tvOS draws titles over it.
    func drawTopShelf(_ context: CGContext) {
        var rng = SplitMix64(seed: 0x5EED_7A11)

        context.setShouldAntialias(true)
        context.interpolationQuality = .high

        verticalGradient(context, in: canvas, stops: [
            (0.0, Palette.hex(0x03060F)),
            (0.5, Palette.hex(0x0B1734)),
            (1.0, Palette.hex(0x050A1C)),
        ])

        let focus = V2(x: width * 0.685, y: height * 0.520)
        let vortices = [
            Vortex(center: focus, strength: 1.45, radius: height * 0.85, inflow: -0.34),
            Vortex(center: V2(x: width * 0.20, y: height * 0.70), strength: 0.55, radius: height * 0.55, inflow: -0.10),
        ]
        let bleed = canvas.insetBy(dx: -width * 0.08, dy: -height * 0.20)

        paintSwirl(
            context, rng: &rng, vortices: vortices, drift: V2(x: 0.32, y: 0.02),
            strokeCount: 520,
            widthRange: (height * 0.014)...(height * 0.038),
            stepRange: 30...78,
            stepSize: height * 0.018,
            colors: [Palette.voidMid, Palette.nightMid, Palette.cobalt, Palette.cobaltBright, Palette.cerulean],
            opacityRange: 0.35...0.85,
            bounds: bleed
        )

        paintSwirl(
            context, rng: &rng, vortices: vortices, drift: V2(x: 0.32, y: 0.02),
            strokeCount: 96,
            widthRange: (height * 0.010)...(height * 0.026),
            stepRange: 24...64,
            stepSize: height * 0.018,
            colors: [Palette.gold, Palette.goldBright, Palette.amber, Palette.cream],
            opacityRange: 0.28...0.68,
            bounds: CGRect(
                x: width * 0.42, y: height * 0.05,
                width: width * 0.56, height: height * 0.90
            )
        )

        star(context, at: focus, coreRadius: height * 0.030, haloRadius: height * 0.230, intensity: 1.05)
        star(context, at: V2(x: width * 0.885, y: height * 0.795), coreRadius: height * 0.012, haloRadius: height * 0.062, intensity: 0.6)
        star(context, at: V2(x: width * 0.520, y: height * 0.845), coreRadius: height * 0.009, haloRadius: height * 0.048, intensity: 0.5)
        star(context, at: V2(x: width * 0.300, y: height * 0.760), coreRadius: height * 0.007, haloRadius: height * 0.038, intensity: 0.4)

        drawTitleSafeScrim(context)
    }

    /// Darkens the lower-left of a Top Shelf banner so overlaid titles stay
    /// readable, using a horizontal and a vertical scrim.
    private func drawTitleSafeScrim(_ context: CGContext) {
        context.saveGState()

        if let horizontal = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                Palette.alpha(Palette.hex(0x03060F), 0.86),
                Palette.alpha(Palette.hex(0x03060F), 0.30),
                Palette.alpha(Palette.hex(0x03060F), 0.0),
            ] as CFArray,
            locations: [0.0, 0.30, 0.62]
        ) {
            context.drawLinearGradient(
                horizontal,
                start: CGPoint(x: 0, y: canvas.midY),
                end: CGPoint(x: width, y: canvas.midY),
                options: [.drawsBeforeStartLocation]
            )
        }

        if let vertical = CGGradient(
            colorsSpace: CGColorSpaceCreateDeviceRGB(),
            colors: [
                Palette.alpha(Palette.hex(0x03060F), 0.72),
                Palette.alpha(Palette.hex(0x03060F), 0.0),
            ] as CFArray,
            locations: [0.0, 0.45]
        ) {
            context.drawLinearGradient(
                vertical,
                start: CGPoint(x: canvas.midX, y: 0),
                end: CGPoint(x: canvas.midX, y: height),
                options: [.drawsBeforeStartLocation]
            )
        }

        context.restoreGState()
    }
}

// MARK: - Bitmap plumbing

/// Creates an sRGB bitmap context.
///
/// - Parameters:
///   - width: Pixel width.
///   - height: Pixel height.
///   - opaque: When `true`, the alpha channel is discarded. Use this for
///     artwork that fills its canvas — it both shrinks the encoded file and
///     lets the result be written as JPEG.
/// - Returns: A configured drawing context.
func makeContext(width: Int, height: Int, opaque: Bool = false) throws -> CGContext {
    let alphaInfo: CGImageAlphaInfo = opaque ? .noneSkipLast : .premultipliedLast
    guard
        let space = CGColorSpace(name: CGColorSpace.sRGB),
        let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: space,
            bitmapInfo: alphaInfo.rawValue
        )
    else {
        throw GeneratorError.contextCreationFailed(width: width, height: height)
    }
    context.setShouldAntialias(true)
    context.setAllowsAntialiasing(true)
    context.interpolationQuality = .high
    return context
}

/// Errors raised while generating the catalog.
enum GeneratorError: Error, CustomStringConvertible {
    /// A bitmap context of the requested size could not be allocated.
    case contextCreationFailed(width: Int, height: Int)
    /// A drawn context could not be snapshotted into an image.
    case imageSnapshotFailed
    /// Image encoding failed for the given destination.
    case encodingFailed(URL)
    /// The catalog path does not name an `.xcassets` bundle.
    ///
    /// Generation wipes its output directory, so refusing anything that is
    /// not obviously an asset catalog keeps a mistyped path from recursively
    /// deleting a source tree.
    case unsafeCatalogPath(URL)
    /// A flag that takes a value was given without one.
    case missingValue(forOption: String)
    /// An unrecognised option was supplied.
    case unknownOption(String)
    /// More than one catalog path was supplied.
    case duplicateCatalogPath(String)

    var description: String {
        switch self {
        case let .contextCreationFailed(width, height):
            return "Could not create a \(width)x\(height) bitmap context."
        case .imageSnapshotFailed:
            return "Could not snapshot a drawing context into an image."
        case let .encodingFailed(url):
            return "Could not encode image data for \(url.path)."
        case let .unsafeCatalogPath(url):
            return """
                Refusing to generate into \(url.path): the output directory is \
                deleted before it is rewritten, so the path must end in \
                '.xcassets'.
                """
        case let .missingValue(option):
            return "Option \(option) requires a value."
        case let .unknownOption(option):
            return "Unknown option \(option)."
        case let .duplicateCatalogPath(path):
            return "Unexpected extra argument '\(path)'; the catalog path was already given."
        }
    }
}

/// The container used for an emitted image slice.
enum ImageFormat {
    /// Lossless, alpha preserving. Required for the parallax layers, which
    /// must composite over one another.
    case png
    /// Lossy and opaque, with the given quality in `0...1`. Used for the Top
    /// Shelf banners: they are full-bleed, alpha-free and enormous, and PNG
    /// costs roughly an order of magnitude more bytes for no visible gain.
    case jpeg(quality: Double)

    /// The file extension to use, without a leading dot.
    var fileExtension: String {
        switch self {
        case .png: return "png"
        case .jpeg: return "jpg"
        }
    }

    /// Whether artwork in this format should be rendered without alpha.
    var isOpaque: Bool {
        switch self {
        case .png: return false
        case .jpeg: return true
        }
    }
}

/// Encodes a `CGImage` to disk in the requested format.
func writeImage(_ image: CGImage, to url: URL, format: ImageFormat) throws {
    let representation = NSBitmapImageRep(cgImage: image)
    representation.size = NSSize(width: image.width, height: image.height)

    let data: Data?
    switch format {
    case .png:
        data = representation.representation(using: .png, properties: [:])
    case let .jpeg(quality):
        data = representation.representation(
            using: .jpeg,
            properties: [.compressionFactor: NSNumber(value: quality)]
        )
    }

    guard let encoded = data else {
        throw GeneratorError.encodingFailed(url)
    }
    try encoded.write(to: url, options: .atomic)
}

/// Renders a drawing block into a fresh bitmap and returns the image.
func render(
    width: Int,
    height: Int,
    opaque: Bool = false,
    _ body: (CGContext) -> Void
) throws -> CGImage {
    let context = try makeContext(width: width, height: height, opaque: opaque)
    body(context)
    guard let image = context.makeImage() else {
        throw GeneratorError.imageSnapshotFailed
    }
    return image
}

// MARK: - Asset catalog emission

/// Writes the tvOS brand asset catalog tree.
///
/// The layout follows Xcode's `.brandassets` convention:
///
/// ```
/// Assets.xcassets/
///   App Icon.brandassets/
///     App Icon.imagestack/            400x240, @1x and @2x
///       <Layer>.imagestacklayer/
///         Content.imageset/
///     App Icon - App Store.imagestack/  1280x768, @1x
///     Top Shelf Image.imageset/         1920x720, @1x and @2x
///     Top Shelf Image Wide.imageset/    2320x720, @1x and @2x
/// ```
struct CatalogWriter {
    /// The root `.xcassets` directory being written.
    let catalogURL: URL

    /// The standard `info` dictionary Xcode stamps on every `Contents.json`.
    private static let infoBlock = #"{"author":"xcode","version":1}"#

    private let fileManager = FileManager.default

    /// Creates a writer targeting the given catalog directory.
    init(catalogURL: URL) {
        self.catalogURL = catalogURL
    }

    /// Creates a directory, including any missing intermediates.
    private func makeDirectory(_ url: URL) throws {
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Writes a `Contents.json` file containing `body` merged with the
    /// standard `info` block.
    ///
    /// - Parameters:
    ///   - directory: The asset directory to write into.
    ///   - body: Pre-serialised JSON key/value pairs, without braces. Pass an
    ///     empty string for a bare `info`-only file.
    private func writeContents(in directory: URL, body: String = "") throws {
        let payload = body.isEmpty
            ? "{\n  \"info\" : \(Self.infoBlock)\n}\n"
            : "{\n\(body),\n  \"info\" : \(Self.infoBlock)\n}\n"
        try payload.write(
            to: directory.appendingPathComponent("Contents.json"),
            atomically: true,
            encoding: .utf8
        )
    }

    /// Removes any previously generated catalog so stale slices cannot
    /// linger and silently ship.
    ///
    /// - Important: This deletes ``catalogURL`` recursively. The path is
    ///   therefore required to name an `.xcassets` bundle, so that a mistyped
    ///   argument cannot take a source directory with it.
    func reset() throws {
        guard catalogURL.pathExtension == "xcassets" else {
            throw GeneratorError.unsafeCatalogPath(catalogURL)
        }
        if fileManager.fileExists(atPath: catalogURL.path) {
            try fileManager.removeItem(at: catalogURL)
        }
        try makeDirectory(catalogURL)
        try writeContents(in: catalogURL)
    }

    /// Writes a layered image stack for one icon size.
    ///
    /// - Parameters:
    ///   - name: The stack directory name, without its extension.
    ///   - baseWidth: The @1x width in points.
    ///   - baseHeight: The @1x height in points.
    ///   - scales: Which scale factors to emit.
    ///   - brandURL: The enclosing `.brandassets` directory.
    func writeImageStack(
        named name: String,
        baseWidth: Int,
        baseHeight: Int,
        scales: [Int],
        in brandURL: URL
    ) throws {
        let stackURL = brandURL.appendingPathComponent("\(name).imagestack")
        try makeDirectory(stackURL)

        let layerList = IconLayer.frontToBack
            .map { "    {\n      \"filename\" : \"\($0.rawValue).imagestacklayer\"\n    }" }
            .joined(separator: ",\n")
        try writeContents(in: stackURL, body: "  \"layers\" : [\n\(layerList)\n  ]")

        for layer in IconLayer.frontToBack {
            let layerURL = stackURL.appendingPathComponent("\(layer.rawValue).imagestacklayer")
            try makeDirectory(layerURL)
            try writeContents(in: layerURL)

            let contentURL = layerURL.appendingPathComponent("Content.imageset")
            try makeDirectory(contentURL)

            var entries: [String] = []
            for scale in scales {
                let pixelWidth = baseWidth * scale
                let pixelHeight = baseHeight * scale
                let renderer = NightWindowRenderer(
                    width: Double(pixelWidth),
                    height: Double(pixelHeight)
                )
                // The backdrop fills its canvas, so it can drop the alpha
                // channel; every other layer needs transparency to composite.
                let isBackdrop = layer == .back
                let image = try render(
                    width: pixelWidth,
                    height: pixelHeight,
                    opaque: isBackdrop
                ) { context in
                    renderer.draw(context, layer: layer)
                }
                let fileName = "\(layer.rawValue.lowercased())@\(scale)x.png"
                try writeImage(
                    image,
                    to: contentURL.appendingPathComponent(fileName),
                    format: .png
                )
                entries.append(
                    """
                        {
                          "filename" : "\(fileName)",
                          "idiom" : "tv",
                          "scale" : "\(scale)x"
                        }
                    """.trimmingCharacters(in: .newlines)
                )
                print("  \(name)/\(layer.rawValue) @\(scale)x  \(pixelWidth)x\(pixelHeight)")
            }
            try writeContents(
                in: contentURL,
                body: "  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ]"
            )
        }
    }

    /// Writes a Top Shelf image set.
    ///
    /// - Parameters:
    ///   - name: The image set directory name, without its extension.
    ///   - slug: The file name stem used for the emitted PNGs.
    ///   - baseWidth: The @1x width in points.
    ///   - baseHeight: The @1x height in points.
    ///   - scales: Which scale factors to emit.
    ///   - format: The container to encode the banners in.
    ///   - brandURL: The enclosing `.brandassets` directory.
    func writeTopShelf(
        named name: String,
        slug: String,
        baseWidth: Int,
        baseHeight: Int,
        scales: [Int],
        format: ImageFormat,
        in brandURL: URL
    ) throws {
        let setURL = brandURL.appendingPathComponent("\(name).imageset")
        try makeDirectory(setURL)

        var entries: [String] = []
        for scale in scales {
            let pixelWidth = baseWidth * scale
            let pixelHeight = baseHeight * scale
            let renderer = NightWindowRenderer(
                width: Double(pixelWidth),
                height: Double(pixelHeight)
            )
            let image = try render(
                width: pixelWidth,
                height: pixelHeight,
                opaque: format.isOpaque
            ) { context in
                renderer.drawTopShelf(context)
            }
            let fileName = "\(slug)@\(scale)x.\(format.fileExtension)"
            try writeImage(
                image,
                to: setURL.appendingPathComponent(fileName),
                format: format
            )
            entries.append(
                """
                    {
                      "filename" : "\(fileName)",
                      "idiom" : "tv",
                      "scale" : "\(scale)x"
                    }
                """.trimmingCharacters(in: .newlines)
            )
            print("  \(name) @\(scale)x  \(pixelWidth)x\(pixelHeight)")
        }
        try writeContents(
            in: setURL,
            body: "  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ]"
        )
    }

    /// Writes the `.brandassets` manifest listing every child asset.
    func writeBrandManifest(at brandURL: URL) throws {
        let assets = """
              {
                "filename" : "App Icon - App Store.imagestack",
                "idiom" : "tv",
                "role" : "primary-app-icon",
                "size" : "1280x768"
              },
              {
                "filename" : "App Icon.imagestack",
                "idiom" : "tv",
                "role" : "primary-app-icon",
                "size" : "400x240"
              },
              {
                "filename" : "Top Shelf Image Wide.imageset",
                "idiom" : "tv",
                "role" : "top-shelf-image-wide",
                "size" : "2320x720"
              },
              {
                "filename" : "Top Shelf Image.imageset",
                "idiom" : "tv",
                "role" : "top-shelf-image",
                "size" : "1920x720"
              }
        """
        try writeContents(in: brandURL, body: "  \"assets\" : [\n\(assets)\n  ]")
    }
}

// MARK: - Entry point

/// Renders the catalog and, optionally, a flattened preview.
///
/// - Parameter catalogURL: The `.xcassets` directory to (re)generate.
func generate(catalogURL: URL) throws {
    let writer = CatalogWriter(catalogURL: catalogURL)
    try writer.reset()

    // The brand assets directory name must match
    // `ASSETCATALOG_COMPILER_APPICON_NAME` in project.yml.
    let brandURL = catalogURL.appendingPathComponent("App Icon.brandassets")
    try FileManager.default.createDirectory(at: brandURL, withIntermediateDirectories: true)
    try writer.writeBrandManifest(at: brandURL)

    print("Rendering home screen icon…")
    try writer.writeImageStack(
        named: "App Icon",
        baseWidth: 400, baseHeight: 240,
        scales: [1, 2],
        in: brandURL
    )

    print("Rendering App Store icon…")
    try writer.writeImageStack(
        named: "App Icon - App Store",
        baseWidth: 1280, baseHeight: 768,
        scales: [1],
        in: brandURL
    )

    print("Rendering Top Shelf images…")
    try writer.writeTopShelf(
        named: "Top Shelf Image",
        slug: "top-shelf",
        baseWidth: 1920, baseHeight: 720,
        scales: [1, 2],
        format: .jpeg(quality: 0.92),
        in: brandURL
    )
    try writer.writeTopShelf(
        named: "Top Shelf Image Wide",
        slug: "top-shelf-wide",
        baseWidth: 2320, baseHeight: 720,
        scales: [1, 2],
        format: .jpeg(quality: 0.92),
        in: brandURL
    )

    print("Wrote \(catalogURL.path)")
}

/// Writes a flattened composite of all four layers, for visual review.
///
/// - Parameter url: Destination PNG path.
func writeFlattenedPreview(to url: URL) throws {
    let renderer = NightWindowRenderer(width: 800, height: 480)
    let image = try render(width: 800, height: 480, opaque: true) { context in
        renderer.drawFlattened(context)
    }
    try writeImage(image, to: url, format: .png)
    print("Wrote \(url.path)")
}

/// Parsed command-line options.
struct Options {
    /// The `.xcassets` directory to regenerate.
    var catalogURL: URL
    /// An optional path for a flattened composite preview.
    var previewURL: URL?

    /// Parses command-line arguments.
    ///
    /// The first non-flag operand is the catalog path. Options are matched
    /// explicitly, so a flag can never be silently consumed as the output
    /// path — which matters because the catalog directory is deleted before
    /// it is rewritten.
    ///
    /// - Parameters:
    ///   - arguments: The full argument vector, including the tool path.
    ///   - defaultCatalog: Used when no catalog path is supplied.
    /// - Returns: The parsed options.
    static func parse(_ arguments: [String], defaultCatalog: URL) throws -> Options {
        var catalog: URL?
        var preview: URL?
        var index = 1

        while index < arguments.count {
            let argument = arguments[index]
            switch argument {
            case "--preview":
                guard index + 1 < arguments.count else {
                    throw GeneratorError.missingValue(forOption: argument)
                }
                preview = URL(fileURLWithPath: arguments[index + 1])
                index += 2
            default:
                guard !argument.hasPrefix("-") else {
                    throw GeneratorError.unknownOption(argument)
                }
                guard catalog == nil else {
                    throw GeneratorError.duplicateCatalogPath(argument)
                }
                catalog = URL(fileURLWithPath: argument)
                index += 1
            }
        }

        return Options(catalogURL: catalog ?? defaultCatalog, previewURL: preview)
    }
}

let defaultCatalog = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    .appendingPathComponent("FrameArt/Assets.xcassets")

do {
    let options = try Options.parse(CommandLine.arguments, defaultCatalog: defaultCatalog)
    try generate(catalogURL: options.catalogURL)
    if let previewURL = options.previewURL {
        try writeFlattenedPreview(to: previewURL)
    }
} catch {
    FileHandle.standardError.write(Data("error: \(error)\n".utf8))
    exit(1)
}
