// The programs and text built into qscan: dumbpipe 0.40.4 and resvg 0.51.0, from scripts/fetch-tools.
// Blood builds this again when this file changes, so a new version goes in the line above too.
#include <stddef.h>
#include <string.h>

#define TEXT_(x) #x
#define TEXT(x) TEXT_(x)
#define NAME(x) TEXT(__USER_LABEL_PREFIX__) #x
#if defined(__APPLE__)
#define SECTION ".section __TEXT,__const\n"
#elif defined(_WIN32)
#define SECTION ".section .rdata,\"dr\"\n"
#else
#define SECTION ".section .rodata\n"
#endif
#define BUILT_IN(name, file) \
    __asm__(SECTION ".globl " NAME(name) "\n.globl " NAME(name##_end) "\n.balign 16\n" \
            NAME(name) ":\n.incbin \"" file "\"\n" NAME(name##_end) ":\n.byte 0\n.text\n"); \
    extern const unsigned char name[], name##_end[];

BUILT_IN(qscan_in_dumbpipe, "tools/dumbpipe")
BUILT_IN(qscan_in_licenses, "licenses.txt")
#if !defined(__APPLE__) // macOS makes PNGs itself
BUILT_IN(qscan_in_resvg, "tools/resvg")
#endif

static const unsigned char *find(unsigned which, size_t *size) {
    const unsigned char *from = 0, *to = 0;
    if (which == 0) { from = qscan_in_dumbpipe; to = qscan_in_dumbpipe_end; }
    if (which == 1) { from = qscan_in_licenses; to = qscan_in_licenses_end; }
#if !defined(__APPLE__)
    if (which == 2) { from = qscan_in_resvg; to = qscan_in_resvg_end; }
#endif
    *size = (size_t)(to - from);
    return from;
}

size_t qscan_built_in_size(unsigned which) {
    size_t size;
    find(which, &size);
    return size;
}

/// Copies as much of it as fits, from the start.
void qscan_built_in_copy(unsigned which, unsigned char *into, size_t room) {
    size_t size;
    const unsigned char *from = find(which, &size);
    if (size) memcpy(into, from, size < room ? size : room);
}
