#ifndef GLUON_STEAMSERVICE_LOCATE_H
#define GLUON_STEAMSERVICE_LOCATE_H

#include "locator/anchor_db.h"
#include "locator/macho_scan.h"

#include <stdint.h>

typedef struct {
    const char *failure;   /* why it was not located; NULL when it was */
    uint64_t add_vm;       /* CClientModuleManagerBase::AddModule */
    uint64_t call_vm;      /* CClientModuleManagerBase::CallFunction */
    uint64_t allocator_vm; /* the function CallFunction calls for Steam's allocator */
    uint64_t work_vm;      /* CWorkItemFunctionCall::ThreadProcess */
} CegServicecallLoc;

/* Finds what ceg_servicecall needs in steamservice.dylib (no dyld calls, so tests run it on synthetic images). Fills
 * out and returns NULL, or returns why it failed. */
const char *steamservice_locate_ceg_servicecall(const MachoImage *svc, const CegServicecallAnchor *anchor,
                                                CegServicecallLoc *out);

#endif
