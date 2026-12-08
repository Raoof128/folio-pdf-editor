# Folio 0.1 release audit

**Decision — hold the public Mac app download.** The public source builds and its documented editing workflows pass on the tested configurations. Two editor paths can silently discard input, and the supplied app bundle fails Gatekeeper's distribution assessment.

Reviewed on 8 December 2026 against [commit 4389c79](https://github.com/Raoof128/folio-pdf-editor/commit/4389c79f2fac398264b417fa852bf50224349b6e). Local checks used Apple silicon, macOS 27.2.1 and Xcode 27.2. Hosted checks used the macOS 26 runner. Runtime checks used synthetic documents.

## Background processes

The initial process scan found zero lingering Folio app or test processes. The audit launched one temporary copy of the signed app for UI checks and closed it afterward. A final scan of executables, command lines and working directories found zero Folio app, build, test or QA workers. The scan distinguished Codex-connected tool servers and unrelated macOS applications from Folio workers.

## Release findings

| Priority | Finding and evidence | Acceptance check |
| --- | --- | --- |
| High | **Closing during Apply can silently cancel the requested change.** On a clean imported quote, Apply started a job while AppKit still considered the document clean. The normal close check returned permission to close. Closing canceled the job and left the old amount. [Edit lifecycle](../Sources/Folio/ImportedWorkspace.swift) · [Document close](../Sources/Folio/FolioDocument.swift) | On both a clean import and an already edited document, start a change and immediately close the window or quit. The application must complete the change and offer to save it, or obtain an explicit discard decision. |
| High for binary distribution | **Gatekeeper rejected the supplied app.** Its signature and bundled engine passed strict verification. The signing identity is Apple Development, and the packaging script disables secure timestamps. No downloadable GitHub release was present at review time. [Packaging script](../script/build_and_run.sh) · [Apple distribution requirements](https://developer.apple.com/documentation/security/notarizing-macos-software-before-distribution) | Package with Developer ID and a secure timestamp, notarize the distribution artifact, validate its ticket, and launch a downloaded, quarantined copy on a separate Mac. |
| Medium | **Changing pages discards unapplied inspector text.** In the signed app, entering `Total AUD 275.00` enabled Apply. After moving to the next page and back, the field reverted to `225.00` without a prompt. Installing a revision also clears every cached draft. [Draft and revision handling](../Sources/Folio/ImportedWorkspace.swift) | Retain drafts associated with the correct page, object and revision, or offer an explicit disposition before discarding them. Test navigation and applying a different object's edit. |
| Medium | **The object-audit runner can report success for incomplete coverage.** An empty fixture directory returned exit status 0. A valid PDF supplied under the wrong fixture family also returned 0 after an unexpected decline. CI runs unit and canvas checks. The 64-case comparison below was performed independently. [Audit runner](../Trial/check-object-edits.swift) · [CI workflow](../.github/workflows/macos.yml) | Keep the JSON output for diagnosis. Fail an acceptance run when the expected fixtures, operations or outcomes differ, and exercise that gate in CI. |
| Medium | **OCR work can outlive a closed document.** Source inspection found that close cancels the outer task while Vision recognition runs synchronously inside a separate detached task. The closed document ignores the result. CPU and image memory can remain in use until recognition finishes. [Job ownership](../Sources/Folio/ImportedWorkspace.swift) · [Vision request](../Sources/FolioCore/PageRecognition.swift) | Cancel the underlying recognition request when closing its document. Verify prompt resource release during an active scan and that no completion UI appears after close. |
| Low for binary distribution | **The packaged executable embeds the local build path.** The current development binary contains 40 occurrences of its absolute checkout path. The pinned PDFium binary contains zero occurrences of that path. [Development engine lookup](../Sources/FolioObjects/PDFObjects.swift) | Build the distributable artifact with neutral build paths or path remapping and inspect the executable and shipped resources before upload. |

## Verification results

| Area | Result |
| --- | --- |
| Clean build | Packaged a fresh archive of the audited Git tree. Strict code-signature verification and the embedded PDFium self-check passed. The first-party license and bundled third-party notices were present. |
| Automated tests | All 22 unit tests passed locally. Native canvas checks passed for overlapping selections at 0°, 90°, 180° and 270°, scroll retention and Fit Width. The exact commit also passed the release build, unit suite and canvas checks in [GitHub Actions](https://github.com/Raoof128/folio-pdf-editor/actions/runs/48057672098). |
| Corpus | Independently reran all 64 page-object cases. All 56 expected edits and eight expected refusals matched the baseline. Input hashes, operations, page comparisons and changed-pixel counts matched. Serialized candidate hashes differed. The 16 critical Poppler cases reproduced the entire recorded baseline. [Fixture report](../Trial/README.md) |
| Signed UI | Opened a plain field PDF, selected its accessible field, changed its value, used toolbar Undo and Redo, and exported through the native save panel. Poppler extracted the changed value from the export. The original fixture retained its SHA-256. |
| Preservation | A separate ordinary note-edit check preserved page labels, XMP, document information and viewer preferences on the local OS. An opaque four-color PNG replacement reopened with the expected orientation and placement in Poppler. These checks cover the documents exercised. |
| I/O and undo | Eight simultaneous attempts to export to the same new path produced one byte-identical winner. Sample export, undo and redo also produced the expected document change states. [File handling](../Sources/FolioIO/PDFFile.swift) |
| Document limits | Accepted a generated 250-page PDF and declined 251 pages. Accepted page widths of 1 and 4,000 points and declined 4,001 points. |
| Security and repository | The signed bundle has Hardened Runtime, App Sandbox and user-selected file access. Its entitlement list contains no network entitlement. The pinned library passed its SHA-256 check. GitHub's upstream archive digest matched the [provenance record](../Vendor/PDFium/README.md). Gitleaks reported no matches in the two-commit public history. Private security reporting was enabled. All 53 relative documentation links checked at the audited commit resolved. |

## Remaining coverage

The app explicitly disables draft autosave. Work since the last export has no application-managed crash-recovery copy. A spoken VoiceOver walkthrough, execution on the minimum supported macOS 15, and a fresh-machine distribution test remain unverified. See the [interface audit](frontend-audit.md) and [fixture coverage](../Trial/README.md) for the manual checks and document families covered. Broad preservation of arbitrary PDFs, signature validation and secure redaction are outside the demonstrated capabilities.

## Repeat the checks

From an Apple silicon checkout with the signing setup described in the [build guide](../README.md), use a fresh output directory.

```sh
results_dir=$(mktemp -d)
./script/build_and_run.sh --build
codesign --verify --deep --strict dist/Folio.app
spctl --assess --type execute --verbose=2 dist/Folio.app
swift test
./Trial/check-canvas.sh
./Trial/run-check.sh objects "$results_dir/objects.json"
uv run --python 3.13 Trial/corpus.py check --output "$results_dir/baseline.json"
```

Compare the generated case records with [the checked-in object results](../Trial/object-edit-results.json), and the independent render and text checks with [the Poppler baseline](../Trial/critical-baseline.json). The Gatekeeper command is expected to reject the audited development bundle.
