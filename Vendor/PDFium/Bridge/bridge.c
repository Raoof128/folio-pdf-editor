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
