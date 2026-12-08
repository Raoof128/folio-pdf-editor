#ifndef CFOLIOPDF_H
#define CFOLIOPDF_H
#include "PDFium/fpdfview.h"
#include "PDFium/fpdf_edit.h"
#include "PDFium/fpdf_text.h"
#include "PDFium/fpdf_save.h"
#include "PDFium/fpdf_formfill.h"
#include "PDFium/fpdf_annot.h"
#include "PDFium/fpdf_signature.h"
#include "PDFium/fpdf_javascript.h"
#include "PDFium/fpdf_attachment.h"
#include "PDFium/fpdf_transformpage.h"
#include "PDFium/fpdf_catalog.h"

// The upstream declarations supply ABI-correct function pointer types.
#define FOLIO_PDF_API(F) \
 F(FPDF_InitLibrary) F(FPDF_LoadMemDocument64) F(FPDF_CloseDocument) F(FPDF_GetPageCount) \
 F(FPDF_GetSecurityHandlerRevision) F(FPDF_GetDocUserPermissions) F(FPDF_GetSignatureCount) F(FPDF_GetFormType) \
 F(FPDFDoc_GetJavaScriptActionCount) F(FPDFDoc_GetAttachmentCount) F(FPDFCatalog_IsTagged) \
 F(FPDF_LoadPage) F(FPDF_ClosePage) F(FPDF_GetPageBoundingBox) F(FPDFPage_CountObjects) F(FPDFPage_GetObject) \
 F(FPDFPageObj_GetType) F(FPDFPageObj_GetBounds) F(FPDFPageObj_GetMatrix) F(FPDFPageObj_SetMatrix) \
 F(FPDFPageObj_TransformF) F(FPDFPageObj_CountMarks) F(FPDFPageObj_GetClipPath) F(FPDFClipPath_CountPaths) \
 F(FPDFPageObj_HasTransparency) F(FPDFPageObj_GetIsActive) F(FPDFText_LoadPage) F(FPDFText_ClosePage) \
 F(FPDFText_CountChars) F(FPDFText_GetUnicode) F(FPDFText_GetTextObject) F(FPDFText_IsGenerated) \
 F(FPDFTextObj_GetText) F(FPDFTextObj_GetFont) F(FPDFTextObj_GetTextRenderMode) F(FPDFFont_GetBaseFontName) \
 F(FPDFText_SetText) F(FPDFPage_GenerateContent) F(FPDF_SaveAsCopy) F(FPDFPageObj_GetFillColor) \
 F(FPDFPageObj_SetFillColor) F(FPDFPath_GetDrawMode) F(FPDFPageObj_NewImageObj) F(FPDFPageObj_Destroy) \
 F(FPDFPage_RemoveObject) F(FPDFPage_InsertObjectAtIndex) F(FPDFBitmap_CreateEx) F(FPDFBitmap_Destroy) \
 F(FPDFImageObj_SetBitmap) F(FPDFImageObj_GetImageMetadata) F(FPDFImageObj_GetImagePixelSize) \
 F(FPDFBitmap_GetBuffer) F(FPDFBitmap_GetStride) F(FPDFBitmap_GetFormat) F(FPDFImageObj_GetBitmap) \
 F(FPDFDOC_InitFormFillEnvironment) F(FPDFDOC_ExitFormFillEnvironment) F(FORM_OnAfterLoadPage) \
 F(FORM_OnBeforeClosePage) F(FPDFPage_GetAnnot) F(FPDFPage_CloseAnnot) F(FPDFAnnot_GetFormFieldType) \
 F(FORM_SetFocusedAnnot) F(FORM_SelectAllText) F(FORM_ReplaceSelection) F(FORM_ForceToKillFocus)
typedef struct {
#define FOLIO_FIELD(name) __typeof__(&name) _Nonnull name;
    FOLIO_PDF_API(FOLIO_FIELD)
#undef FOLIO_FIELD
} FolioPDFiumAPI;

// The caller serializes the load and all later PDFium operations.
const FolioPDFiumAPI * _Nullable folio_pdf_api(const char * _Nonnull path);
int folio_pdf_save(const FolioPDFiumAPI * _Nonnull api, FPDF_DOCUMENT _Nonnull document,
                   size_t limit, unsigned char * _Nullable * _Nonnull output, size_t * _Nonnull length);
int folio_pdf_set_text_field(const FolioPDFiumAPI * _Nonnull api, FPDF_DOCUMENT _Nonnull document,
                             FPDF_PAGE _Nonnull page, int page_index, int annotation_index,
                             FPDF_WIDESTRING _Nonnull value);
#endif
