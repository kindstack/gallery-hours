import CoreFoundation
import Foundation

// MARK: - Artwork Image Configuration

/// Versioned, authoritative artwork catalog keyed by stable artwork identifier.
public struct ArtworkImageConfiguration: Codable, Sendable, Equatable {

    /// Production configuration endpoint used by the app and Top Shelf extension.
    public static let productionURL = URL(
        string: "https://frameart.codekind.net/images.json"
    )!

    /// Schema version understood by this build of FrameArt.
    ///
    /// Compatible, additive server-side changes remain at version `2` so
    /// installed clients can ignore fields they do not yet decode. Breaking
    /// payload changes must publish a higher version that this client rejects.
    public let schemaVersion: Int

    /// ISO 8601 timestamp describing when the published configuration changed.
    public let updatedAt: String

    /// Published artwork records keyed by ``Artwork/id``.
    ///
    /// This dictionary defines gallery membership: adding a record adds artwork
    /// to rotation, while removing a record removes it after the next refresh.
    public let artworks: [String: PublishedArtwork]

    /// Parsed RFC 3339 publication date.
    public var updatedAtDate: Date? {
        RFC3339DateParser.date(from: updatedAt)
    }

    /// Decodes configuration data after validating it against the supplied JSON Schema.
    ///
    /// - Parameters:
    ///   - data: JSON configuration data.
    ///   - schemaData: JSON Schema data describing the configuration contract.
    /// - Returns: A decoded image configuration.
    /// - Throws: ``JSONSchemaValidationError`` or a decoding error when the data is invalid.
    public static func validated(data: Data, schemaData: Data) throws -> ArtworkImageConfiguration {
        try JSONSchemaValidator.validate(instanceData: data, schemaData: schemaData)
        return try JSONDecoder().decode(Self.self, from: data)
    }

    /// Builds the authoritative artwork list from the published configuration.
    ///
    /// - Returns: Every published record converted to ``Artwork``.
    public func resolving() -> [Artwork] {
        artworks.map { id, publication in
            publication.artwork(id: id)
        }
        .sorted { $0.id < $1.id }
    }
}

/// Complete published metadata and image locations for one artwork.
public struct PublishedArtwork: Codable, Sendable, Equatable {

    public let title: String
    public let artist: String
    public let year: Int
    public let medium: String
    public let style: String
    public let source: String
    public let sourceUrl: String
    public let license: String
    public let orientation: Artwork.Orientation
    public let width: Int
    public let height: Int
    public let dominantColors: [String]
    public let mood: String
    public let timeOfDay: String
    public let full: String
    public let thumbnail: String

    /// Converts the published record into the app's artwork model.
    ///
    /// - Parameter id: Stable identifier supplied by the parent configuration dictionary.
    /// - Returns: A fully resolved artwork ready for display.
    public func artwork(id: String) -> Artwork {
        Artwork(
            id: id,
            title: title,
            artist: artist,
            year: year,
            medium: medium,
            style: style,
            source: source,
            sourceUrl: sourceUrl,
            license: license,
            orientation: orientation,
            width: width,
            height: height,
            dominantColors: dominantColors,
            mood: mood,
            timeOfDay: timeOfDay,
            imageUrl: full,
            thumbnailUrl: thumbnail
        )
    }
}

/// Full-size and thumbnail locations for one artwork.
public struct ArtworkImageSource: Codable, Sendable, Equatable {

    /// Full-resolution image used by the fullscreen gallery.
    public let full: String

    /// Smaller derivative used by grids and Top Shelf.
    public let thumbnail: String

    /// Creates an artwork image source.
    ///
    /// - Parameters:
    ///   - full: Full-resolution HTTPS URL.
    ///   - thumbnail: Thumbnail HTTPS URL.
    public init(full: String, thumbnail: String) {
        self.full = full
        self.thumbnail = thumbnail
    }
}

/// Errors specific to resolving artwork image configuration.
public enum ArtworkImageConfigurationError: Error, LocalizedError, Sendable {
    case resourceNotFound(String)
    case outdatedConfiguration

    public var errorDescription: String? {
        switch self {
        case .resourceNotFound(let name):
            "Artwork image configuration resource '\(name)' was not found."
        case .outdatedConfiguration:
            "Image configuration is older than the active cached configuration."
        }
    }
}

// MARK: - Resource Loader

/// Loads the published image-configuration schema and test fixtures.
public enum ArtworkImageConfigurationResourceLoader {

    /// Loads raw `images.json` fixture data when a test bundle supplies it.
    ///
    /// Production targets do not ship `images.json`; callers in app code should
    /// download ``ArtworkImageConfiguration/productionURL`` and validate that
    /// response with ``schemaData(in:)`` instead.
    ///
    /// - Parameter bundle: Bundle containing the fixture. Pass `nil` to check
    ///   FrameArtCore resources first, then loaded test bundles.
    /// - Returns: Raw configuration data.
    /// - Throws: ``ArtworkImageConfigurationError/resourceNotFound(_:)`` or a file-read error.
    public static func configurationData(in bundle: Bundle? = nil) throws -> Data {
        try resourceData(named: "images", preferredBundle: bundle ?? .frameArtCoreResources)
    }

    /// Loads raw bundled `images.schema.json` data.
    ///
    /// - Parameter bundle: Optional preferred bundle. Pass `nil` to use the
    ///   FrameArtCore resource bundle.
    /// - Returns: Raw JSON Schema data.
    /// - Throws: ``ArtworkImageConfigurationError/resourceNotFound(_:)`` or a file-read error.
    public static func schemaData(in bundle: Bundle? = nil) throws -> Data {
        try resourceData(
            named: "images.schema",
            preferredBundle: bundle ?? .frameArtCoreResources,
            fallbackBundle: .frameArtCoreResources
        )
    }

    /// Loads and validates an image-configuration fixture.
    ///
    /// - Parameter bundle: Bundle containing `images.json`. Pass `nil` to check
    ///   FrameArtCore resources first, then loaded test bundles.
    /// - Returns: A schema-validated image configuration.
    /// - Throws: When either resource cannot be read or the configuration is invalid.
    public static func loadConfiguration(in bundle: Bundle? = nil) throws -> ArtworkImageConfiguration {
        let data = try configurationData(in: bundle)
        let schema = try schemaData(in: bundle)
        return try ArtworkImageConfiguration.validated(data: data, schemaData: schema)
    }

    private static func resourceData(
        named name: String,
        preferredBundle: Bundle,
        fallbackBundle: Bundle? = nil
    ) throws -> Data {
        if let data = try resourceDataIfPresent(named: name, in: preferredBundle) {
            return data
        }
        if let fallbackBundle,
           fallbackBundle.bundleURL != preferredBundle.bundleURL,
           let data = try resourceDataIfPresent(named: name, in: fallbackBundle) {
            return data
        }
        throw ArtworkImageConfigurationError.resourceNotFound("\(name).json")
    }

    private static func resourceDataIfPresent(named name: String, in bundle: Bundle) throws -> Data? {
        guard let url = bundle.url(forResource: name, withExtension: "json") else {
            return nil
        }
        return try Data(contentsOf: url)
    }
}

// MARK: - JSON Schema Validation

/// A validation failure with a JSON path and human-readable reason.
public struct JSONSchemaValidationError: Error, LocalizedError, Sendable, Equatable {

    /// JSON path at which validation failed.
    public let path: String

    /// Description of the failed schema rule.
    public let reason: String

    public var errorDescription: String? {
        "\(path): \(reason)"
    }
}

/// Validates JSON instances against the JSON Schema features used by FrameArt.
///
/// The checked-in schema intentionally uses a compact Draft 2020-12 subset:
/// local `$ref`, object and scalar types, `required`, `properties`,
/// `additionalProperties`, `propertyNames`, `const`, minimum collection sizes,
/// numeric minimum and maximum bounds, string patterns, and the `uri` and
/// `date-time` formats.
/// Unsupported keywords remain annotations, matching JSON Schema's
/// forward-compatible behavior.
public enum JSONSchemaValidator {

    /// Validates JSON data against JSON Schema data.
    ///
    /// - Parameters:
    ///   - instanceData: JSON document to validate.
    ///   - schemaData: JSON Schema document.
    /// - Throws: ``JSONSchemaValidationError`` when the instance or schema is invalid.
    public static func validate(instanceData: Data, schemaData: Data) throws {
        let instance = try JSONSerialization.jsonObject(with: instanceData)
        let schemaObject = try JSONSerialization.jsonObject(with: schemaData)
        guard let rootSchema = schemaObject as? [String: Any] else {
            throw JSONSchemaValidationError(path: "$", reason: "Schema root must be an object.")
        }
        try validate(instance, against: rootSchema, rootSchema: rootSchema, path: "$")
    }

    private static func validate(
        _ instance: Any,
        against schema: [String: Any],
        rootSchema: [String: Any],
        path: String
    ) throws {
        if let reference = schema["$ref"] as? String {
            let resolved = try resolve(reference: reference, in: rootSchema)
            try validate(instance, against: resolved, rootSchema: rootSchema, path: path)
            return
        }

        if let type = schema["type"] as? String {
            try validateType(instance, expected: type, path: path)
        }

        if let constant = schema["const"], !jsonValuesEqual(instance, constant) {
            throw JSONSchemaValidationError(path: path, reason: "Value must equal \(constant).")
        }

        if let object = instance as? [String: Any] {
            try validateObject(object, against: schema, rootSchema: rootSchema, path: path)
        }

        if let string = instance as? String {
            try validateString(string, against: schema, path: path)
        }

        if let array = instance as? [Any] {
            try validateArray(array, against: schema, rootSchema: rootSchema, path: path)
        }

        if let number = instance as? NSNumber, !isBoolean(number) {
            try validateNumber(number, against: schema, path: path)
        }
    }

    private static func validateObject(
        _ object: [String: Any],
        against schema: [String: Any],
        rootSchema: [String: Any],
        path: String
    ) throws {
        if let minimum = (schema["minProperties"] as? NSNumber)?.intValue,
           object.count < minimum {
            throw JSONSchemaValidationError(
                path: path,
                reason: "Object must contain at least \(minimum) properties."
            )
        }

        let required = schema["required"] as? [String] ?? []
        for name in required where object[name] == nil {
            throw JSONSchemaValidationError(path: path, reason: "Required property '\(name)' is missing.")
        }

        let properties = schema["properties"] as? [String: Any] ?? [:]
        let propertyNameSchema = schema["propertyNames"] as? [String: Any]

        for (name, value) in object {
            let childPath = "\(path).\(name)"

            if let propertyNameSchema {
                try validate(name, against: propertyNameSchema, rootSchema: rootSchema, path: childPath)
            }

            if let childSchema = properties[name] as? [String: Any] {
                try validate(value, against: childSchema, rootSchema: rootSchema, path: childPath)
                continue
            }

            if let allowsAdditional = schema["additionalProperties"] as? Bool {
                if !allowsAdditional {
                    throw JSONSchemaValidationError(
                        path: childPath,
                        reason: "Additional properties are not allowed."
                    )
                }
            } else if let additionalSchema = schema["additionalProperties"] as? [String: Any] {
                try validate(value, against: additionalSchema, rootSchema: rootSchema, path: childPath)
            }
        }
    }

    private static func validateString(
        _ string: String,
        against schema: [String: Any],
        path: String
    ) throws {
        if let minimum = (schema["minLength"] as? NSNumber)?.intValue,
           string.count < minimum {
            throw JSONSchemaValidationError(
                path: path,
                reason: "String must contain at least \(minimum) characters."
            )
        }

        if let pattern = schema["pattern"] as? String {
            let range = NSRange(string.startIndex..<string.endIndex, in: string)
            let expression = try NSRegularExpression(pattern: pattern)
            guard expression.firstMatch(in: string, range: range) != nil else {
                throw JSONSchemaValidationError(path: path, reason: "String does not match '\(pattern)'.")
            }
        }

        guard let format = schema["format"] as? String else { return }

        switch format {
        case "uri":
            guard let components = URLComponents(string: string),
                  components.scheme != nil,
                  components.host != nil else {
                throw JSONSchemaValidationError(path: path, reason: "String is not an absolute URI.")
            }
        case "date-time":
            guard RFC3339DateParser.date(from: string) != nil else {
                throw JSONSchemaValidationError(path: path, reason: "String is not an ISO 8601 date-time.")
            }
        default:
            break
        }
    }

    private static func validateArray(
        _ array: [Any],
        against schema: [String: Any],
        rootSchema: [String: Any],
        path: String
    ) throws {
        if let minimum = (schema["minItems"] as? NSNumber)?.intValue,
           array.count < minimum {
            throw JSONSchemaValidationError(
                path: path,
                reason: "Array must contain at least \(minimum) items."
            )
        }

        guard let itemSchema = schema["items"] as? [String: Any] else { return }
        for (index, item) in array.enumerated() {
            try validate(
                item,
                against: itemSchema,
                rootSchema: rootSchema,
                path: "\(path)[\(index)]"
            )
        }
    }

    private static func validateNumber(
        _ number: NSNumber,
        against schema: [String: Any],
        path: String
    ) throws {
        if let minimum = schema["minimum"] as? NSNumber,
           number.doubleValue < minimum.doubleValue {
            throw JSONSchemaValidationError(
                path: path,
                reason: "Number must be at least \(minimum)."
            )
        }
        if let maximum = schema["maximum"] as? NSNumber,
           number.doubleValue > maximum.doubleValue {
            throw JSONSchemaValidationError(
                path: path,
                reason: "Number must be at most \(maximum)."
            )
        }
    }

    private static func validateType(_ instance: Any, expected: String, path: String) throws {
        let matches: Bool

        switch expected {
        case "object":
            matches = instance is [String: Any]
        case "string":
            matches = instance is String
        case "integer":
            if let number = instance as? NSNumber, !isBoolean(number) {
                matches = number.doubleValue.rounded(.towardZero) == number.doubleValue
            } else {
                matches = false
            }
        case "number":
            matches = (instance as? NSNumber).map { !isBoolean($0) } ?? false
        case "boolean":
            matches = (instance as? NSNumber).map(isBoolean) ?? false
        case "array":
            matches = instance is [Any]
        case "null":
            matches = instance is NSNull
        default:
            throw JSONSchemaValidationError(path: path, reason: "Unsupported schema type '\(expected)'.")
        }

        guard matches else {
            throw JSONSchemaValidationError(path: path, reason: "Expected type '\(expected)'.")
        }
    }

    private static func resolve(
        reference: String,
        in rootSchema: [String: Any]
    ) throws -> [String: Any] {
        guard reference.hasPrefix("#/") else {
            throw JSONSchemaValidationError(path: "$", reason: "Only local schema references are supported.")
        }

        var current: Any = rootSchema
        for rawComponent in reference.dropFirst(2).split(separator: "/") {
            let component = rawComponent
                .replacingOccurrences(of: "~1", with: "/")
                .replacingOccurrences(of: "~0", with: "~")
            guard let object = current as? [String: Any],
                  let next = object[component] else {
                throw JSONSchemaValidationError(path: "$", reason: "Schema reference '\(reference)' was not found.")
            }
            current = next
        }

        guard let resolved = current as? [String: Any] else {
            throw JSONSchemaValidationError(path: "$", reason: "Schema reference '\(reference)' is not an object.")
        }
        return resolved
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    private static func jsonValuesEqual(_ lhs: Any, _ rhs: Any) -> Bool {
        (lhs as? NSObject)?.isEqual(rhs) ?? false
    }
}

private enum RFC3339DateParser {

    private static let expression = try! NSRegularExpression(
        pattern: #"^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.\d+)?(Z|[+-](\d{2}):(\d{2}))$"#
    )

    static func date(from string: String) -> Date? {
        let fullRange = NSRange(string.startIndex..<string.endIndex, in: string)
        guard let match = expression.firstMatch(in: string, range: fullRange),
              match.range == fullRange,
              let year = component(1, from: match, in: string),
              let month = component(2, from: match, in: string),
              let day = component(3, from: match, in: string),
              let hour = component(4, from: match, in: string),
              let minute = component(5, from: match, in: string),
              let second = component(6, from: match, in: string),
              (0...23).contains(hour),
              (0...59).contains(minute),
              (0...59).contains(second)
        else {
            return nil
        }

        if let offsetHour = component(8, from: match, in: string),
           let offsetMinute = component(9, from: match, in: string),
           (!(0...23).contains(offsetHour) || !(0...59).contains(offsetMinute)) {
            return nil
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let components = DateComponents(
            calendar: calendar,
            timeZone: calendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: second
        )
        guard let localDate = calendar.date(from: components) else { return nil }

        let roundTrip = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: localDate
        )
        guard roundTrip.year == year,
              roundTrip.month == month,
              roundTrip.day == day,
              roundTrip.hour == hour,
              roundTrip.minute == minute,
              roundTrip.second == second else {
            return nil
        }

        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractionalFormatter.date(from: string) {
            return date
        }

        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: string)
    }

    private static func component(
        _ index: Int,
        from match: NSTextCheckingResult,
        in string: String
    ) -> Int? {
        let range = match.range(at: index)
        guard range.location != NSNotFound,
              let swiftRange = Range(range, in: string) else {
            return nil
        }
        return Int(string[swiftRange])
    }
}
