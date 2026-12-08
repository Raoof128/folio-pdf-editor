# Third-party notices

Folio's original code is distributed under the [MIT License](LICENSE). The bundled components below retain their own copyright and license notices.

## PDFium

Folio ships the arm64 macOS build of PDFium from the chromium/8193 release of bblanchon/pdfium-binaries. The checksum, build flags and upstream archive are recorded in the [engine provenance](Vendor/PDFium/README.md). The [distribution license and component notices](Vendor/PDFium/licenses/) accompany the library. A packaged Folio app includes those files in `Contents/Resources/PDFium-Licenses/`.

This software is based in part on the work of the Independent JPEG Group. It is also based in part on the work of the FreeType Team. [libjpeg-turbo notices](Vendor/PDFium/licenses/libjpeg_turbo.md) · [FreeType license](Vendor/PDFium/licenses/freetype.txt) · [The FreeType Project](https://freetype.org/)

## Synthetic PDF fixtures

Some test fixtures contain subsets of Bitstream Vera or lettering rendered with that font. The fixture generator uses the copy supplied with ReportLab. The font's copyright, permission conditions and attribution are in the [Bitstream Vera notice](Trial/VERA-LICENSE.txt).
