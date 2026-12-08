# Folio native interface audit

8 December 2026 · Apple silicon Mac

The review covered the SwiftUI views, AppKit document window and menus, page drawing, and document state that drives the interface. UI/UX Pro Max and Frontend Design informed the review of hierarchy, contrast, keyboard access, selection, feedback and error recovery. The PDF page remains the largest surface in the default layout.

[Previous workspace](frontend-audit/before.png) · [Revised workspace at the same window size](frontend-audit/workspace-dark.png) · [Imported PDF inspector at minimum window size](frontend-audit/inspector-light.png)

## Findings and changes

| Surface | Finding | Implemented change |
| --- | --- | --- |
| [Window and toolbar](../Sources/Folio/DocumentWindowController.swift) | A second row beneath the title bar consumed document height. | Moved Pages, Open, Undo, Redo, Inspector and Export into the native title bar. Each window identifies the document and its editing mode. |
| [Application menus](../Sources/Folio/FolioApp.swift) | Navigation depended on reaching controls at opposite edges of the window. | Added page and zoom commands to View, with keyboard equivalents and menu validation for the active document. |
| [Workspace and footer](../Sources/Folio/DocumentWorkspace.swift) | Fixed panel widths squeezed the page on smaller windows. The page counter offered no direct jump. | Panels narrow below 920 points. The footer provides direct page entry, range validation, adjacent-page navigation and zoom. |
| [Page navigator](../Sources/Folio/PageNavigator.swift) | Thumbnail navigation produced many separate controls, and rendering competed with work on the main document. | Used a native single-selection list, named rows and a compact mode. Thumbnail rendering has its own PDFKit document and a cache capped at 32 images. |
| [Export and document state](../Sources/Folio/FolioDocument.swift) | A successful export left little indication of where the result went. | The footer announces completion and reveals the exported file in Finder. An edit clears the previous export link. |
| [Page canvas](../Sources/Folio/PDFCanvas.swift) | Clicking a form could select underlying artwork. An edit could also lose a reader's position on a magnified page. | Hit testing respects annotation visibility, stacking, crop and rotation. Option-click cycles overlapping targets. The canvas preserves scroll position across same-page edits, offers Fit Width and measures the area inside the native scrollbars. |
| [Imported inspector](../Sources/Folio/ImportedInspector.swift) | Long element lists were difficult to search. Field errors and the current vector fill were difficult to identify. | Added a filter for pages with eight or more elements, labeled edit controls, inline validation and the actual supported fill color. The selection and draft determine which controls are active. |
| [Imported editing state](../Sources/Folio/ImportedWorkspace.swift) | Switching elements could discard draft input. Background work could complete after the user navigated. | Retain same-page drafts by object, check page and revision when asynchronous work completes, and capture the source page for OCR review. |
| [Quotation inspector and edit sheet](../Sources/Folio/QuoteInspector.swift) | The editable service competed with secondary totals. The effect of an amount change was visible only after applying. | Put the service and its edit action first, preview the GST-inclusive total, identify invalid input at the field, and disable Apply for an unchanged amount. |
| [OCR review](../Sources/Folio/OCRReview.swift) | A multiline editor needed distinct commands for entering a newline and creating a document. An over-limit draft could fail late. | Return inserts a line and ⌘Return creates the copy. The review names its source page and uses the exporter's UTF-8 input limit. |

## Editing boundaries

The inspector presents operations for the stored object under selection. A scanned page can be selected as an image. OCR creates a separate, reflowed text document. Folio exports through a local file panel. The editing and navigation changes preserve the create-only export path. The [PDF editability review](2026-pdf-editability.md) details the differences between live text, outlines, scans, forms and reconstructed layouts.

## Verification

| Check | Observed result |
| --- | --- |
| Navigation | In the three-page sample, ⌘L opened the page field. Entering 4 disabled Go. Entering 2 and pressing Return selected page 2. ⌘] reached page 3 and disabled Next. ⌘[ returned to page 2. |
| Layout | Reviewed light and dark appearances and the 780 × 510-point minimum window. In the narrow layout, the canvas retained a vertical scrollbar in Fit Width. Both side panels could be toggled from the toolbar or keyboard. Compact pages retained the selected row. |
| Canvas | The [native regression check](../Trial/check-canvas.sh) exercises a real overlapping highlight and text at 0°, 90°, 180° and 270°, position retention after a same-page revision, page-change reset, and Fit Width with permanently visible scrollbars. A separate accessibility client enumerated the element actions, selected the next object and read its updated label. |
| Imported text | Filtered a 50-element page. Switched between two text objects with an unapplied draft and restored the correct values. Changing 225.00 to 250.00, undoing, redoing and exporting produced 250.00 in an independent extractor. The source hash was unchanged. |
| Vector fill | The inspector read RGB (5, 112, 97) on a translucent vector. A recolored export reopened with (245, 35, 20). An independent Poppler render confirmed the visible change across the 6,848 fill pixels. |
| Quotation | Changing the line amount from $1,850 to $2,100 previewed and applied a $3,685 GST-inclusive total. Escape canceled a subsequent edit. Undo restored $3,410. |
| OCR review | Blank text and a 48,002-byte draft disabled creation. Return inserted a newline. ⌘Return opened a second PDF with selectable reviewed text while the scan stayed open. |

All 20 unit tests passed. Run `swift test` for the unit suite and `Trial/check-canvas.sh` for the native canvas checks. Accessibility verification covered control names, selection, disabled states, field focus and keyboard operation. A spoken VoiceOver walkthrough and a runtime check on macOS 15 remain open. The build and native interaction checks used macOS 27.2.1. The light appearance capture used a separately signed copy of the release with Aqua selected in its bundle metadata.
