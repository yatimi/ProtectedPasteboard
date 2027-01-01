//
//  ProtectedPasteboard+ItemProviders.swift
//  ProtectedPasteboard
//
//  Created by Tommy on 01.01.2027.
//

import Foundation
import UniformTypeIdentifiers

public extension ProtectedPasteboard {
    /// Reads UTF-8 text from the first provider advertising that exact type.
    ///
    /// Pass the entire array delivered by the user's paste action. This method
    /// never reads a pasteboard store or retries another provider after a match.
    /// A single-item policy counts the supplied entries before type matching.
    /// The byte limit applies after loading and before decoding. Cancelling the
    /// task ends the wait, although the provider may continue working.
    ///
    /// - Parameters:
    ///   - itemProviders: The providers in the order received.
    ///   - policy: Rules for the requested type, item count and loaded byte count.
    /// - Returns: The decoded text, or `nil` if no provider advertises UTF-8 text.
    /// - Throws: A policy or decoding error, a provider loading error, or
    ///   `CancellationError` if the task is cancelled.
    static func readString(
        from itemProviders: [NSItemProvider],
        policy: PasteboardReadPolicy
    ) async throws -> String? {
        try Task.checkCancellation()
        let type = UTType.utf8PlainText
        try policy.allowedTypes.validate(type)
        if policy.requiresSingleItem && itemProviders.count > 1 {
            throw PasteboardReadPolicy.ItemSelectionError.multipleItems
        }

        for provider in itemProviders {
            try Task.checkCancellation()
            guard provider.registeredTypeIdentifiers.contains(type.identifier) else { continue }
            let data = try await ItemProviderLoad.data(from: provider, typeIdentifier: type.identifier)
            try policy.validateByteCount(data.count)
            let text = try decodeUTF8(data)
            try Task.checkCancellation()
            return text
        }
        try Task.checkCancellation()
        return nil
    }
}
