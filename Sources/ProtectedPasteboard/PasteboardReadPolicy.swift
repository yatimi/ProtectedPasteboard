//
//  PasteboardReadPolicy.swift
//  ProtectedPasteboard
//
//  Created by Artem Zabihailo on 31.12.2026.
//

import Foundation

/// Controls item selection, requested types and the byte limit for each read.
public struct PasteboardReadPolicy: Sendable, Equatable {
    /// The same type matching rules used for writes.
    public typealias AllowedTypes = PasteboardPolicy.Configuration.AllowedTypes

    /// Reasons a single-item read can fail.
    public enum ItemSelectionError: Error, Sendable, Equatable, LocalizedError {
        /// The source contains multiple items, regardless of their types.
        case multipleItems

        /// The selected store does not implement ``SingleItemPasteboardReading``.
        case unsupportedByStore

        /// The store observed a change during the read.
        case sourceChanged

        /// A description that omits pasteboard content.
        public var errorDescription: String? {
            switch self {
            case .multipleItems:
                "The pasteboard contains more than one item."
            case .unsupportedByStore:
                "This pasteboard store does not support single-item reads."
            case .sourceChanged:
                "The pasteboard changed during the read."
            }
        }
    }

    /// Which exact types the caller may request.
    public let allowedTypes: AllowedTypes

    /// Inclusive limit for a single representation, measured before decoding.
    public let maximumByteCount: Int

    /// Whether a read must reject a source containing multiple items.
    public private(set) var requiresSingleItem = false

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

    /// Returns a copy that requires a single source item before selecting a type.
    ///
    /// One item may have multiple representations. An empty source still returns
    /// `nil`. For an array of item providers, each entry counts as one item.
    /// Stores without ``SingleItemPasteboardReading`` support throw
    /// ``ItemSelectionError/unsupportedByStore`` instead of reading the first match.
    public func requiringSingleItem() -> Self {
        var policy = self
        policy.requiresSingleItem = true
        return policy
    }

    func validateByteCount(_ count: Int) throws {
        guard count <= maximumByteCount else {
            throw ProtectedPasteboard.Error.payloadTooLarge(actual: count, maximum: maximumByteCount)
        }
    }
}
