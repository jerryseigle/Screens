// Hands Screens the NDI functions linked into the iPhone and iPad app. NDI's library for iPadOS keeps its functions
// hidden, so they can't be found by name at run time as they are on the Mac; this file is linked with them and returns
// each one by name. Without the NDI SDK (SCREENS_NDI_LINKED unset) it returns nothing and Screens runs without NDI.
#include <stddef.h>
#include <string.h>

#if defined(SCREENS_NDI_LINKED)
#define NDI_FUNCTIONS(X) X(NDIlib_initialize) X(NDIlib_find_create_v2) X(NDIlib_find_destroy) \
    X(NDIlib_find_get_current_sources) X(NDIlib_find_wait_for_sources) X(NDIlib_recv_capture_v2) \
    X(NDIlib_recv_create_v3) X(NDIlib_recv_destroy) X(NDIlib_recv_free_video_v2) X(NDIlib_send_create) \
    X(NDIlib_send_destroy) X(NDIlib_send_get_no_connections) X(NDIlib_send_send_audio_v2) X(NDIlib_send_send_video_v2)
// Only each function's address is taken here; NDI.swift calls them with their published signatures.
#define DECLARE(name) extern void name(void);
NDI_FUNCTIONS(DECLARE)
#endif

__attribute__((used, visibility("default")))
void *screens_ndi_function(const char *name) {
#if defined(SCREENS_NDI_LINKED)
#define MATCH(function) if (strcmp(name, #function) == 0) return (void *)&function;
    NDI_FUNCTIONS(MATCH)
#endif
    (void)name;
    return NULL;
}
