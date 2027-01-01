//
//  ProtectedPasteboard+Reader.swift
//  ProtectedPasteboard
//
//  Created by Artem Zabihailo on 31.12.2026.
//

import Foundation
import UniformTypeIdentifiers

public extension ProtectedPasteboard {
    /// Reads current content from one location under a fixed policy.
    ///
    /// Call read methods only in response to an explicit paste action. A reader
    /// cannot verify user intent or prevent a system paste permission prompt.
    /// UIKit may materialize the requested data before the byte limit is checked.
    ///
    /// By default, reads select the first exact match. A policy created with
    /// ``PasteboardReadPolicy/requiringSingleItem()`` rejects multiple source
    /// items before matching and can throw ``PasteboardReadPolicy/ItemSelectionError``.
    @MainActor
    struct Reader {
        fileprivate let pasteboard: ProtectedPasteboard
        fileprivate let policy: PasteboardReadPolicy
        fileprivate let location: PasteboardLocation

        /// Reads the selected UTF-8 plain-text representation, or returns
        /// `nil` if unavailable. The policy must allow `UTType.utf8PlainText`.
        public func readStringAfterUserAction() throws -> String? {
            guard let data = try readDataAfterUserAction(ofExactType: .utf8PlainText) else {
                return nil
            }
            guard let value = String(data: data, encoding: .utf8) else {
                throw ProtectedPasteboard.Error.invalidUTF8
            }
            return value
        }

        /// Reads the selected representation of the exact requested type, or
        /// returns `nil` if unavailable. Conformance never broadens the lookup.
        ///
        /// Throws `ProtectedPasteboard.Error.disallowedType` before accessing
        /// the store if the policy rejects the requested type.
        public func readDataAfterUserAction(ofExactType type: UTType) throws -> Data? {
            try policy.allowedTypes.validate(type)
            guard let representation = try pasteboard.readRepresentation(
                ofExactType: type,
                from: location,
                requiresSingleItem: policy.requiresSingleItem
            ) else {
                return nil
            }
            guard representation.type == type else {
                throw ProtectedPasteboard.ValidationError.unexpectedRepresentationType
            }

            let data = representation.data
            guard data.count <= policy.maximumByteCount else {
                throw ProtectedPasteboard.Error.payloadTooLarge(
                    actual: data.count,
                    maximum: policy.maximumByteCount
                )
            }
            return data
        }
    }

    /// Creates a reusable reader without inspecting the pasteboard.
    ///
    /// The policy applies only to reads made through the returned reader.
    func reader(
        policy: PasteboardReadPolicy,
        from location: PasteboardLocation = .system
    ) -> Reader {
        Reader(pasteboard: self, policy: policy, location: location)
    }
}
