# Contributing

Contributions are welcome when they preserve the library's small, auditable security boundary.

## Development

```sh
swift test
```

Before submitting a change:

1. Add or update Swift Testing coverage.
2. Keep UIKit behind `PasteboardStore`.
3. Document every public declaration.
4. Do not introduce implicit pasteboard reads.
5. Do not log pasteboard payloads.
6. Run `swift test` and `swift package diagnose-api-breaking-changes` when applicable.

## API principles

- Security-relevant defaults must be explicit and testable.
- Core values should conform to `Sendable` where truthful.
- UIKit access remains `MainActor` isolated.
- New dependencies require a clear security and maintenance justification.
- Public API additions need a realistic banking, crypto, or privacy use case.

## Continuous integration

Pull requests targeting `main` and pushes to `main` run the Swift tests, compile
UIKit against the iOS Simulator SDK and compare the macOS API with the nearest
reachable version tag. If the tested commit has a version tag, CI starts the
search at its first parent to avoid comparing the release with itself. CI
prints both revisions and fails explicitly if there is no earlier release.
These checks use Xcode 26.0 without booting a simulator. The API comparison
excludes UIKit-only declarations.
Changes limited to root Markdown files, `Documentation/` or DocC catalogs skip
the automatic run.

For UIKit changes, documentation changes and release candidates, use
**Actions → CI → Run workflow** on the branch you want to test. This also runs
the integration tests on an iPhone simulator and builds DocC with warnings
treated as errors using the runner's default Xcode.
When changing Swift examples, also type-check them in a client importing the
package. DocC renders code blocks without compiling their contents.
