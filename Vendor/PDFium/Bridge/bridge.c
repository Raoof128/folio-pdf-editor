#include "CFolioPDF.h"
#include <dlfcn.h>
#include <stdlib.h>
#include <string.h>

const FolioPDFiumAPI *folio_pdf_api(const char *path) {
    static FolioPDFiumAPI api;
    static void *library;
    if (library) return &api;
    void *handle = dlopen(path, RTLD_NOW | RTLD_LOCAL);
    if (!handle) return NULL;
#define FOLIO_LOAD(name) \
    api.name = (__typeof__(&name))dlsym(handle, #name); \
    if (!api.name) { dlclose(handle); return NULL; }
    FOLIO_PDF_API(FOLIO_LOAD)
#undef FOLIO_LOAD
    api.FPDF_InitLibrary();
    library = handle;
    return &api;
}

struct writer {
    FPDF_FILEWRITE callbacks;
    size_t size, capacity, limit;
    unsigned char *bytes;
    int failed;
};

static int append_block(FPDF_FILEWRITE *callbacks, const void *data, unsigned long length) {
    struct writer *w = (struct writer *)callbacks;
    if (w->failed || length > w->limit - w->size) { w->failed = 1; return 0; }
    if (!length) return 1;
    size_t needed = w->size + length;
    if (needed > w->capacity) {
        size_t growth = w->capacity ? w->capacity * 2 : 8192;
        size_t capacity = growth < needed ? needed : growth;
        if (capacity > w->limit) capacity = w->limit;
        void *bytes = realloc(w->bytes, capacity);
        if (!bytes) { w->failed = 1; return 0; }
        w->bytes = bytes;
        w->capacity = capacity;
    }
    memcpy(w->bytes + w->size, data, length);
    w->size = needed;
    return 1;
}

int folio_pdf_save(const FolioPDFiumAPI *api, FPDF_DOCUMENT doc, size_t limit,
                   unsigned char **output, size_t *length) {
    struct writer w = {.callbacks = {1, append_block}, .limit = limit};
    if (!api->FPDF_SaveAsCopy(doc, &w.callbacks, FPDF_NO_INCREMENTAL) || w.failed || !w.size) {
        free(w.bytes);
        return 0;
    }
    *output = w.bytes;
    *length = w.size;
    return 1;
}

struct form_edit {
    FPDF_FORMFILLINFO callbacks;
    FPDF_DOCUMENT document;
    FPDF_PAGE page;
    int page_index;
};

static FPDF_PAGE edit_page(FPDF_FORMFILLINFO *callbacks, FPDF_DOCUMENT document, int index) {
    const struct form_edit *edit = (const struct form_edit *)callbacks;
    return document == edit->document && index == edit->page_index ? edit->page : NULL;
}

// A synchronous field edit has no viewer, cursor or timer loop. The version-one
// host interface requires these callbacks even for an offscreen commit.
static void invalidate(FPDF_FORMFILLINFO *info, FPDF_PAGE page, double left, double top,
                       double right, double bottom) {}
static void set_cursor(FPDF_FORMFILLINFO *info, int cursor) {}
static int set_timer(FPDF_FORMFILLINFO *info, int milliseconds, TimerCallback callback) { return 0; }
static void kill_timer(FPDF_FORMFILLINFO *info, int timer) {}
static int view_rotation(FPDF_FORMFILLINFO *info, FPDF_PAGE page) { return 0; }
static FPDF_SYSTEMTIME local_time(FPDF_FORMFILLINFO *info) { return (FPDF_SYSTEMTIME){0}; }
static void ignore_named_action(FPDF_FORMFILLINFO *info, FPDF_BYTESTRING action) {}

int folio_pdf_set_text_field(const FolioPDFiumAPI *api, FPDF_DOCUMENT document, FPDF_PAGE page,
                             int page_index, int annotation_index, FPDF_WIDESTRING value) {
    struct form_edit edit = {
        .callbacks = {.version = 1, .FFI_Invalidate = invalidate, .FFI_SetCursor = set_cursor,
                      .FFI_SetTimer = set_timer, .FFI_KillTimer = kill_timer, .FFI_GetLocalTime = local_time,
                      .FFI_GetPage = edit_page, .FFI_GetRotation = view_rotation,
                      .FFI_ExecuteNamedAction = ignore_named_action},
        .document = document, .page = page, .page_index = page_index
    };
    FPDF_FORMHANDLE form = api->FPDFDOC_InitFormFillEnvironment(document, &edit.callbacks);
    if (!form) return 0;
    api->FORM_OnAfterLoadPage(page, form);
    FPDF_ANNOTATION field = api->FPDFPage_GetAnnot(page, annotation_index);
    int committed = 0;
    if (field) {
        if (api->FPDFAnnot_GetFormFieldType(form, field) == FPDF_FORMFIELD_TEXTFIELD &&
            api->FORM_SetFocusedAnnot(form, field) && api->FORM_SelectAllText(form, page)) {
            api->FORM_ReplaceSelection(form, page, value);
            // Blurring commits the field value and regenerates its normal appearance.
            committed = api->FORM_ForceToKillFocus(form);
        }
        api->FPDFPage_CloseAnnot(field);
    }
    api->FORM_OnBeforeClosePage(page, form);
    api->FPDFDOC_ExitFormFillEnvironment(form);
    return committed;
}
