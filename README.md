# Folio

Folio is a native PDF editor for Apple silicon Macs. Select a text run, image, vector path, annotation or form field to see which edits its PDF structure supports. Folio keeps changes in a working copy and exports to a new filename. Scanned pages have a separate, on-device OCR workflow.

![Folio showing the Harbour House quotation beside page thumbnails and the line-item inspector](docs/frontend-audit/workspace-dark.png)

## Build and open

Use an Apple silicon Mac with Xcode 26 or later and its macOS 26 or later SDK. The app targets macOS 15 or later. The verified build used macOS 27.2.1, Xcode 27.2 and Swift 6.4.2. The repository includes its arm64 PDFium library and headers.

From the repository root, use a local Apple Development signing identity to package and launch the app.

```sh
./script/build_and_run.sh --verify
```

The script checks the PDFium digest, builds the release executable, signs the library and app with the same identity, tests engine loading, and verifies that a new Folio process starts. The resulting bundle is `dist/Folio.app`. Use `--build` to package without opening a window. If several identities are installed, set `FOLIO_SIGNING_IDENTITY` to the intended identity. The [contributor guide](CONTRIBUTING.md) covers development checks and signing diagnostics.

## Try an edit

1. Press **⌘O** and open the included [quotation fixture](Trial/Fixtures/quote-02.pdf).
2. Click **Total AUD 225.00** on the page or select it in **Page elements**. Enter **Total AUD 250.00** and choose **Apply text**. This edits the printed text run. Other amounts in an imported quotation keep their existing values.
3. Press **⌘Z** to undo or **⇧⌘Z** to redo. Choose **Export PDF…** or press **⌘S**, enter a new filename, and reopen the exported copy to check the result.

For a scanned document, open the [image-only fixture](Trial/Fixtures/raster-01.pdf) and choose **Recognize page text…**. Review the words and reading order. **Return** inserts a line. **⌘Return** creates a PDF with selectable text in a fresh layout. The scan stays open with its original artwork.

### Editing capabilities

| Selection | Available edits |
| --- | --- |
| Text run | Replace a single line with up to 512 printable ASCII characters when the original font can encode them. Move or resize eligible text objects. |
| Image | Move, resize or replace an eligible image with a local PNG or JPEG. Replacement retains placement and stacking position. |
| Vector path | Move, resize or change a supported solid fill. |
| Placed group | Move or resize the group as a unit. Clipping and nested content can restrict the operation. |
| Annotation or form | Edit eligible notes, free-text annotations and plain text fields. |
| Scan or outlined lettering | Select the stored image or paths, or use OCR on an eligible page to create a reviewed text copy. |
| Built-in quotation | Choose **File → New Sample Quotation** and press **⌘E** to edit a line item. Changing the service amount from $1,850 to $2,100 recalculates the sample’s GST-inclusive total to **$3,685 AUD**. |

Use **Pages** in the title bar to switch the sidebar on or off. Its list button switches between thumbnails and a compact list. **⌘L** jumps to a page, **⌘2** fits its width, and **⌘0** fits the whole page. Click the canvas and use **↑** and **↓** to step through elements. **Option-click** cycles through overlapping objects. The inspector offers a filter on pages with eight or more elements.

### Document limits

The app accepts unencrypted PDFs up to 24 MiB and 250 pages, with visible page edges between 1 and 4,000 points. The original-content editor accepts up to 2,000 objects per page. Signed or certified documents are read-only. Unsupported forms, fonts, clipping and other structures can restrict an individual operation. PDF links and scripts are passive on the canvas. Signature validation and redaction are outside the feature set.

## Tests and evidence

From the checkout on macOS, run the unit suite and native canvas checks.

```sh
swift test
./Trial/check-canvas.sh
```

The [fixture report](Trial/README.md) covers 64 synthetic PDFs in 16 families and explains how to reproduce the Poppler baseline. The [page-object audit](Trial/object-edit-results.json) verified 56 content edits. Four encrypted documents and four form documents were declined by that path. Forms have their own field-value workflow.

The [native interface audit](docs/frontend-audit.md) records keyboard, accessibility and export checks, including a fresh PDF that reopened with a revised quotation amount. The [Adobe, Canva and PDF documentation review](docs/2026-pdf-editability.md) explains the differences between editing stored content and reconstructing it. Production distribution, a spoken VoiceOver walkthrough and broader preservation qualification remain open.

## License and third-party notices

Folio's first-party code is available under the [MIT License](LICENSE). The [third-party notices](THIRD_PARTY_NOTICES.md) cover redistributable components, including the bundled PDFium library and the Bitstream Vera font data used in some fixtures. The [PDFium provenance record](Vendor/PDFium/README.md) identifies the upstream release and its checksums.
