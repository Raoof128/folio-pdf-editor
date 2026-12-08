# Working on Folio

## Set up the checkout

Use an Apple silicon Mac and the full Xcode toolchain. Check the active developer directory and compiler before building.

```sh
xcode-select -p
xcodebuild -version
swift --version
```

Folio uses Swift 6 and targets macOS 15. Its guarded toolbar features reference the macOS 26 SDK. The recorded development environment used Xcode 27.2 and Swift 6.4.2. The unit suite loads PDFium directly from the checkout. Packaging the sandboxed app also requires an Apple Development signing identity in the local keychain. List the available identities with `security find-identity -v -p codesigning`. Set `FOLIO_SIGNING_IDENTITY` if the default matches several identities.

## Where a change belongs

| Directory | Responsibility |
| --- | --- |
| [Sources/Folio](Sources/Folio/) | Document windows, navigation, canvas hit testing, the inspector, edit sheets and undo. |
| [Sources/FolioCore](Sources/FolioCore/) | Sample quotation and rendering, annotation and field-value edits, on-device recognition and PDF text-copy generation. |
| [Sources/FolioObjects](Sources/FolioObjects/) | Inspect and change supported PDFium page objects and verify the edited candidate. |
| [Sources/FolioIO](Sources/FolioIO/) | Bound file reads, validate document snapshots and export a new file exclusively. |
| [Vendor/PDFium](Vendor/PDFium/) | Pinned engine, public C headers, bridge, checksums and third-party notices. |
| [Tests](Tests/) and [Trial](Trial/) | XCTest suites, synthetic inputs, native canvas checks and recorded corpus results. |

For an imported edit, the inspector passes a selection tied to a document revision into the editing layer. A successful edit produces a new snapshot that the workspace can display and undo. Export writes the selected revision to a new path. Check both the exported content and the original input when changing this flow.

## Verify a change

Run from the repository root.

```sh
swift test
./Trial/check-canvas.sh
./script/build_and_run.sh --verify
```

The canvas runner compiles the actual app views into an offscreen harness and exercises selection, rotation, scroll position and Fit Width. The packaging script checks the vendored library digest, signs the copied library and app bundle, loads the embedded engine and verifies launch. Use `--build` for packaging and engine verification without a GUI launch. The unit and canvas checks can run without a signing identity.

To rerun the 64-file page-object audit and keep a separate JSON result, use a fresh output directory.

```sh
results_dir=$(mktemp -d)
./Trial/run-check.sh objects "$results_dir/object-edits.json"
```

For a change to PDF behavior, identify a representative synthetic fixture, make the edit, export to a fresh path, then reopen the result. For example, in `Trial/Fixtures/quote-02.pdf` replace `Total AUD 225.00` with `Total AUD 250.00`. Test undo, redo and export. Reopen the original to confirm it still reads `225.00`. The [fixture guide](Trial/README.md) lists the corpus generation and comparison commands for a wider check.

For a bug report or pull request, include the fixture name or a minimal synthetic PDF, the steps, expected and observed results, and the macOS and Xcode versions. For layout issues, include the window size and a screenshot using synthetic content.

For a security-sensitive report, use the [private reporting instructions](SECURITY.md).
