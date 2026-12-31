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
    @MainActor
    struct Reader {
        fileprivate let pasteboard: ProtectedPasteboard
        fileprivate let policy: PasteboardReadPolicy
        fileprivate let location: PasteboardLocation

        /// Reads the first exact UTF-8 plain-text representation, or returns
        /// `nil` if unavailable. The policy must allow `UTType.utf8PlainText`.
        public func readStringAfterUserAction() throws -> String? {
            try policy.allowedTypes.validate(ProtectedPasteboard.stringRepresentationType)
            return try pasteboard.readStringAfterUserAction(
                from: location,
                maximumByteCount: policy.maximumByteCount
            )
        }

        /// Reads the first representation advertising the requested type, or
        /// returns `nil` if unavailable. Conformance never broadens the lookup.
        ///
        /// Throws `ProtectedPasteboard.Error.disallowedType` before accessing
        /// the store if the policy rejects the requested type.
        public func readDataAfterUserAction(ofExactType type: UTType) throws -> Data? {
            try policy.allowedTypes.validate(type)
            return try pasteboard.readDataAfterUserAction(
                ofExactType: type,
                maximumByteCount: policy.maximumByteCount,
                from: location
            )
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
