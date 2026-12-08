# PDFium for the Folio native feasibility trial

The bundled arm64 macOS library and public C headers come from the [chromium/8193 PDFium binary distribution](https://github.com/bblanchon/pdfium-binaries/releases/tag/chromium%2F8193). This distribution builds Google's open-source PDFium. The archive was retrieved from the [macOS arm64 release asset](https://github.com/bblanchon/pdfium-binaries/releases/download/chromium/8193/pdfium-mac-arm64.tgz). Its SHA-256 matched the digest published in GitHub's release metadata.

| Item | SHA-256 |
| --- | --- |
| pdfium-mac-arm64.tgz | c300f2e27aa33b08d68ca0170491a0d99197eea932f63b817d57745d0ab22ca0 |
| lib/libpdfium.dylib before local app signing | a0d98721cc6107ac5e429183e55c4590bd8515ffb21f5a871c790f298303657c |

The release's VERSION and args.gn record its build and disabled V8/XFA configuration. The licenses directory contains the distribution's LICENSE and all supplied third-party notices. Folio's C bridge resolves the included public declarations against the bundled binary and serializes calls from Swift. Production SDK selection and release qualification remain open.
