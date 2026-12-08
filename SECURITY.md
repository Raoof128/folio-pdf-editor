# Security reporting

Send security reports through [GitHub’s private reporting form](https://github.com/Raoof128/folio-pdf-editor/security/advisories/new). Include the Folio commit or version, macOS version, how the issue was observed and its impact. A small synthetic document helps reproduce PDF parsing or export issues while keeping personal documents private.

Folio processes PDFs on the Mac using PDFKit and a bundled PDFium library. The packaged app uses App Sandbox, user-selected files and Hardened Runtime. Exports create a new file. This trial does not validate digital signatures or perform secure redaction. See the [supported document limits](README.md) and [engine provenance](Vendor/PDFium/README.md).
