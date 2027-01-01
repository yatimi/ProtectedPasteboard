//
//  ItemProviderLoad.swift
//  ProtectedPasteboard
//
//  Created by Tommy on 01.01.2027.
//

import Foundation

/// Coordinates a single provider request with task cancellation.
@MainActor
final class ItemProviderLoad {
    private var continuation: CheckedContinuation<Result<Data, any Error>, Never>?
    private var progress: Progress?

    private init() {}

    static func data(from provider: NSItemProvider, typeIdentifier: String) async throws -> Data {
        let load = ItemProviderLoad()
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result = await withCheckedContinuation { continuation in
                load.continuation = continuation
                // Both completion and cancellation reenter the main actor after
                // this synchronous setup, even if the provider replies inline.
                load.progress = provider.loadDataRepresentation(
                    forTypeIdentifier: typeIdentifier
                ) { @Sendable data, error in
                    Task { @MainActor in load.finish(data: data, error: error) }
                }
            }
            try Task.checkCancellation()
            return try result.get()
        } onCancel: {
            Task { @MainActor in load.cancel() }
        }
    }

    private func cancel() {
        let active = progress
        // A provider can ignore cancellation and never call its completion.
        finish(data: nil, error: CancellationError())
        active?.cancel()
    }

    private func finish(data: Data?, error: (any Error)?) {
        guard let continuation else { return }
        self.continuation = nil
        progress = nil

        if let error {
            continuation.resume(returning: .failure(error))
        } else if let data {
            continuation.resume(returning: .success(data))
        } else {
            let unavailable = NSError(
                domain: NSItemProvider.errorDomain,
                code: NSItemProvider.ErrorCode.itemUnavailableError.rawValue
            )
            continuation.resume(returning: .failure(unavailable))
        }
    }
}
