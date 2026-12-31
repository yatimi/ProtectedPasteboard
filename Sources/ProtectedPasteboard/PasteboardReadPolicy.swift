//
//  PasteboardReadPolicy.swift
//  ProtectedPasteboard
//
//  Created by Artem Zabihailo on 31.12.2026.
//

/// Limits the requested type and returned bytes of each read through a reader.
public struct PasteboardReadPolicy: Sendable, Equatable {
    /// The same type matching rules used for writes.
    public typealias AllowedTypes = PasteboardPolicy.Configuration.AllowedTypes

    /// Which exact types the caller may request.
    public let allowedTypes: AllowedTypes

    /// Inclusive limit for a single representation, measured before decoding.
    public let maximumByteCount: Int

    /// Creates a policy with an explicit type rule and a positive byte limit.
    ///
    /// Throws `ProtectedPasteboard.Error.invalidMaximumByteCount` for a nonpositive
    /// limit or `PasteboardPolicy.Configuration.ValidationError.emptyTypeSet`
    /// for an empty exact or conforming set.
    public init(allowedTypes: AllowedTypes, maximumByteCount: Int) throws {
        guard maximumByteCount > 0 else {
            throw ProtectedPasteboard.Error.invalidMaximumByteCount
        }
        try allowedTypes.validateNonEmpty()

        self.allowedTypes = allowedTypes
        self.maximumByteCount = maximumByteCount
    }
}
