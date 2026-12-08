# Which parts of a PDF can be edited?

Reviewed 8 December 2026 for the Folio native Mac trial. A single page can contain live text, outlined letters, a scanned signature, a reusable logo, a form widget and a hidden OCR transcript. Each requires a different operation. An editor should identify the selected object and disclose what the export will preserve before promising an edit. [PDF graphics](https://pdf-issues.pdfa.org/32000-2-2020/clause08.html) · [PDF text](https://pdf-issues.pdfa.org/32000-2-2020/clause09.html) · [Interactive features](https://pdf-issues.pdfa.org/32000-2-2020/clause12.html)

## What Acrobat, Illustrator and Canva do

Acrobat edits supported existing text and images. Adobe requires a locally installed font to change wording in that specific face and limits what can change when the font is merely embedded. Acrobat can produce an editable copy of a scan through OCR. Adobe advises checking recognition and complex layouts. Editing via chat invokes product operations and previews. These public instructions describe workflows and limits. They supply no native Mac editing SDK or guarantee about arbitrary inputs. [Acrobat text](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/modify-text.html) · [Acrobat images and object order](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-images-or-objects/modify-image.html) · [Scans](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/edit-scans.html) · [Chat](https://helpx.adobe.com/acrobat/desktop/use-acrobat-ai/get-started-with-smart-actions/edit-pdfs-via-chat-overview.html)

Illustrator imports selected PDF pages and can place pages as links. Its PDF save settings can preserve Illustrator's own editing data. The application can select a group or its children, edit paths, and mask artwork. Outlining type converts its glyphs into paths and removes the type-editing relationship. The existence of a visible logo or a page-sized linked object gives no evidence that the original authoring groups, live effects or text survived. [PDF import](https://helpx.adobe.com/illustrator/desktop/add-and-import-files/import-other-file-types/import-adobe-pdf-files.html) · [Format preservation](https://helpx.adobe.com/illustrator/desktop/get-started/learn-the-basics/supported-file-formats-in-illustrator.html) · [Type to outlines](https://helpx.adobe.com/illustrator/desktop/design-with-text/edit-format-text/convert-type-to-outlines-and-set-anti-aliasing.html)

Canva's direct PDF import can separate text and images into editable design elements. Its published limits are 500 pages, 300 MB and 1,400 elements and images. It warns about font substitution, shifted layouts, incomplete imports and scans arriving as one image. **Magic Layers is a separate reconstruction workflow.** It accepts single-page PNG/JPG images up to 5,000 pixels on the longest edge. A PDF page must first become pixels. The resulting elements are inferred from the appearance. Quality and account/region availability vary. Canva also documents a PDF export option that rasterizes design elements and a separate export that retains vector content and text. Neither route demonstrates preservation of an arbitrary input PDF's forms, signatures, tags or original object identities. [PDF import](https://www.canva.com/en_au/help/import-and-edit-pdfs-canva/) · [Magic Layers](https://www.canva.com/en_au/help/editable-magic-layers/) · [Flattened PDF export](https://www.canva.com/help/download-flattened-pdf/)

## Capability and evidence matrix

The right column defines proposed acceptance checks. The existing Poppler baseline only shows that the critical inputs opened, yielded the expected observations and rendered. Each edit requires its own independent output check.

| Object or boundary | What can be inferred | Test before enabling the operation |
| --- | --- | --- |
| Live text and subset fonts | A text run may have glyphs, encoding and positioning without a reliable paragraph, font for new glyphs, or reading order. A1, S6 | Change a line in `quote-02` and the ligature in `font-03`. Compare extracted wording, glyphs, neighboring content and overflow. Disclose substitution. |
| Outlined text and vector paths | Paths support geometric edits. Authoring text and font identity can be lost. I5, S5 | Create an outlined word paired with its live-text version. Offer path selection on the former. Require a separate reviewed reconstruction to change its wording. |
| Groups, hierarchy and reused artwork | A source group, nested form XObject, optional-content group and a cluster inferred from proximity have different meanings. I3–I4, S5 | Select one occurrence in `xobject-04`. Preserve the other placement and nested transformations. Verify scope before offering a shared-resource edit. |
| Images, clipping and transparency | Objects may have masks, clipping paths, opacity or a stacking relationship. Replacing the image and cropping its appearance have different consequences. A8, I4, S5 | Replace one instance, preserving crop, aspect, transform, stacking and unrelated rendered areas. Include `alpha-03` and a separate clipped-image fixture. |
| Scans, mixed pages and OCR | An image holds pixels. A native header or invisible OCR transcript can coexist with the image. Replacing extracted text can leave the photographed wording intact. A2, C1–C2, S5–S6 | Inspect `raster-03` and `mixed-01` region by region. Add an invisible-text scan. Compare visible wording, selectable wording and locations separately. |
| Reconstruction and flattening | Raster separation creates candidate design elements. Some export settings replace text/paths with a page image. Acrobat's layer flattening combines visible content and discards hidden layers. A9, C2–C3 | Export a separate candidate. Review changed pixels, searchability, group boundaries and text, and confirm which layers and interactions disappeared. |
| Forms, widgets and XFA | A visible box may be static art or a widget with a field value and appearance. Shared names can link values. Adobe's XFA conversion discards fields and interactive behavior. A10–A11, S7 | Round-trip `form-01` and two same-name templates. Verify field values, widget appearance and independence in a second viewer. Keep unassessed XFA and action-dependent forms read-only. |
| Signatures and security | Certification can permit specific later changes. Verification covers signed byte ranges. A signature image alone supplies no certificate evidence. Document-open and permission controls differ. A12–A14, S7 | Check `locked-01` and add signed revision fixtures. Preserve original bytes. Report signature presence, permissions and validation status separately. |
| Layers, hidden data and redaction | A visible cover, disabled layer or crop can leave underlying information. Redaction and hidden-information removal are distinct operations. A3, A5, A9, S5 | Inspect rendered output, decoded text, annotations, optional content, attachments and revision history for the target. Keep checked redaction unavailable while any promised surface lacks verification. |
| Accessibility and tags | Semantic tags, language, alternative text, content references and reading order contribute to accessible output. A visually matching page can lose them. Acrobat identifies checks requiring human review. A15, S8 | Compare structure and reading order after the edit. Review field labels, keyboard order and the exported result with assistive technology. Distinguish accessible application controls from accessible PDF output. |

Fixture names refer to the [trial catalog](../Trial/catalog.csv). Signed revisions, actual XFA, a clipped bitmap, optional-content layers, invisible OCR and a tagged source with verified reading order need dedicated fixtures. The existing `xobject` family uses **Form XObjects**, which are reusable graphics streams. The separate `form` family contains interactive **AcroForm** widgets. [Corpus scope and baseline](../Trial/README.md)

## Source inventory and reproduction

The inventory contains **34 distinct public pages** individually checked for this review. The inventory covers Adobe and Canva product guides, public APIs and PDF standards references for the editing capabilities discussed above. Recheck the linked primary pages using the named locale. Dates below are the publisher's displayed update or publication date. “Undated” means no page-level update date was visible. Current guidance can predate 2026. The review covers these documents, without access to proprietary algorithms, private manuals or hands-on Acrobat, Illustrator or Canva trials.

| ID | Date or status | Source |
| --- | --- | --- |
| A1 | 31 Aug 2026 | [Change, replace, or delete text](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/modify-text.html) |
| A2 | 22 Oct 2026 | [Edit scanned documents](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/edit-scans.html) |
| A3 | 22 Oct 2026 | [About redacting and sanitizing PDFs](https://helpx.adobe.com/acrobat/desktop/protect-documents/redact-pdfs/redacting-sanitizing.html) |
| A4 | 28 Sep 2026 | [Edit PDFs via chat overview](https://helpx.adobe.com/acrobat/desktop/use-acrobat-ai/get-started-with-smart-actions/edit-pdfs-via-chat-overview.html) |
| A5 | 22 Oct 2026 | [Types of redactable data](https://helpx.adobe.com/acrobat/desktop/protect-documents/redact-pdfs/redactable-data.html) |
| A6 | Undated, JavaScript web viewer | [PDF Embed API](https://developer.adobe.com/document-services/docs/overview/pdf-embed-api/) |
| A7 | Undated, service APIs including cloud extraction | [Adobe PDF Services](https://developer.adobe.com/document-services/docs/overview/) |
| A8 | 5 Dec 2025 | [Modify images in PDFs](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-images-or-objects/modify-image.html) |
| A9 | 7 Jun 2026 | [Merge and flatten layers](https://helpx.adobe.com/acrobat/desktop/edit-documents/pdf-layers/merge-layers.html) |
| A10 | 26 Feb 2026 | [Create and manage PDF forms](https://helpx.adobe.com/acrobat/using/pdf-forms.html) |
| A11 | 30 Apr 2026 | [Edit XFA forms in Acrobat](https://helpx.adobe.com/acrobat/desktop/troubleshoot/pdf-viewing-editing-issues/cannot-edit-xfa-forms.html) |
| A12 | 4 Dec 2025 | [Permissions and limitations of signed PDFs](https://helpx.adobe.com/acrobat/desktop/e-sign-documents/learn-about-signatures/signed-pdf-limitations.html) |
| A13 | 23 Sep 2025 | [Certify PDFs](https://helpx.adobe.com/acrobat/desktop/e-sign-documents/manage-digital-signatures/certify-pdfs.html) |
| A14 | 22 Oct 2026 | [Password security overview](https://helpx.adobe.com/acrobat/desktop/protect-documents/protect-with-passwords/password-security-overview.html) |
| A15 | 26 Feb 2026 | [Create and verify PDF accessibility](https://helpx.adobe.com/acrobat/using/create-verify-pdf-accessibility.html) |
| I1 | 21 Oct 2026 | [Illustrator supported file formats](https://helpx.adobe.com/illustrator/desktop/get-started/learn-the-basics/supported-file-formats-in-illustrator.html) |
| I2 | 27 Oct 2025 | [Import Adobe PDF files](https://helpx.adobe.com/illustrator/desktop/add-and-import-files/import-other-file-types/import-adobe-pdf-files.html) |
| I3 | 27 Oct 2025 | [Group and ungroup objects](https://helpx.adobe.com/illustrator/desktop/manage-objects/select-objects/group-ungroup-objects.html) |
| I4 | 27 Oct 2025 | [Create clipping masks](https://helpx.adobe.com/illustrator/desktop/manage-objects/edit-objects/create-clipping-masks.html) |
| I5 | 30 Oct 2026 | [Convert type to outlines](https://helpx.adobe.com/illustrator/desktop/design-with-text/edit-format-text/convert-type-to-outlines-and-set-anti-aliasing.html) |
| C1 | Undated, Australian Help Centre | [Import and edit PDFs in Canva](https://www.canva.com/en_au/help/import-and-edit-pdfs-canva/) |
| C2 | Undated, Australian Help Centre | [Turn images into editable layers with Magic Layers](https://www.canva.com/en_au/help/editable-magic-layers/) |
| C3 | Undated | [Download designs as flattened PDF](https://www.canva.com/help/download-flattened-pdf/) |
| C4 | Undated, hosted REST API | [Canva REST API reference](https://www.canva.dev/docs/apps/rest-apis/reference/) |
| C5 | Undated, uploads bytes to an asynchronous import job | [Create design import job](https://www.canva.dev/docs/apps/rest-apis/reference/design-imports/create-design-import-job/) |
| C6 | Undated, exports a Canva design to PDF and other formats | [Create design export job](https://www.canva.dev/docs/apps/rest-apis/reference/exports/create-design-export-job/) |
| S1 | Published Dec 2020 | [ISO 32000-2, PDF 2.0](https://www.iso.org/standard/75839.html) |
| S2 | 28 Oct 2026 | [Current ISO work related to PDF](https://pdfa.org/iso-status/) |
| S3 | Current published bundle includes Errata Collection 3 | [ISO 32000-2 resource](https://pdfa.org/resource/iso-32000-2/) |
| S4 | Living corrections, with issue dispositions | [ISO 32000-2:2020 errata](https://pdf-issues.pdfa.org/32000-2-2020/) |
| S5 | Living corrections, graphics, resources and optional content | [Clause 8](https://pdf-issues.pdfa.org/32000-2-2020/clause08.html) |
| S6 | Living corrections, text, fonts and character mapping | [Clause 9](https://pdf-issues.pdfa.org/32000-2-2020/clause09.html) |
| S7 | Living corrections, annotations, fields and signed byte ranges | [Clause 12](https://pdf-issues.pdfa.org/32000-2-2020/clause12.html) |
| S8 | Living corrections, marked content and logical structure | [Clause 14](https://pdf-issues.pdfa.org/32000-2-2020/clause14.html) |

The linked Acrobat, Illustrator and Canva guides document their published editing behavior. The PDF Association identifies its standards bundle as ISO 32000-2:2020 plus Errata Collection 3. Folio’s own verification results appear in the [fixture report](../Trial/README.md).

## Desktop Help topic coverage

The review also followed every article linked from the three Acrobat Desktop Help sections for editing text, editing images or objects, and scanning documents to PDF. These sections contained 19 articles on 8 December 2026. Eighteen show 2026 update dates. The image modification article shows a 2025 date and remains in the current guide. Sixteen of the URLs supplement the 34-source inventory above, bringing the combined review to 50 distinct public pages.

The scan articles distinguish adding searchable text, correcting recognition and reconstructing a copy. The text articles cover independent text boxes, font fallback, and list formatting. The image and object articles distinguish replacing or transforming an image from adding a PDF button or multimedia object. Folio's tested operations are listed in its usage guide.

| Acrobat Desktop article | Last update displayed |
| --- | --- |
| [Scan to PDF](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/scan.html) | Oct 22, 2026 |
| [Recognize scanned text](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/recognize-text.html) | Oct 22, 2026 |
| [Review OCR errors](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/fix-scanned-text.html) | Oct 22, 2026 |
| [Edit scanned content](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/edit-scans.html) | Oct 22, 2026 |
| [Enhance camera images](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/enhance-images.html) | Oct 22, 2026 |
| [Enhance a scan](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/enhance-scans.html) | Oct 22, 2026 |
| [Configure scan settings](https://helpx.adobe.com/acrobat/desktop/create-documents/scan-documents-to-pdfs/scanned-pdf-settings.html) | Oct 22, 2026 |
| [Add text](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/add-text.html) | May 29, 2026 |
| [Replace or delete text](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/modify-text.html) | Aug 31, 2026 |
| [Format text](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/format-text.html) | Aug 31, 2026 |
| [Adjust text boxes](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/adjust-text-boxes.html) | Oct 22, 2026 |
| [Choose fallback fonts](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/set-default-font.html) | Oct 22, 2026 |
| [Edit lists](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/edit-lists.html) | Oct 28, 2026 |
| [Check spelling](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-text-in-pdfs/spell-check.html) | Oct 22, 2026 |
| [Add an image](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-images-or-objects/add-image.html) | Oct 22, 2026 |
| [Modify an image](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-images-or-objects/modify-image.html) | Dec 5, 2025 |
| [Use an external image editor](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-images-or-objects/edit-outside-acrobat.html) | Oct 22, 2026 |
| [Add interactive objects](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-images-or-objects/add-objects.html) | Oct 22, 2026 |
| [Delete an image](https://helpx.adobe.com/acrobat/desktop/edit-documents/edit-images-or-objects/delete-image.html) | Oct 22, 2026 |
