// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

#ifndef SHADOW_DISPLAY_BRIDGE_H
#define SHADOW_DISPLAY_BRIDGE_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef const void *ShadowDisplayRef;

/// Returns true when macOS provides the CGVirtualDisplay class at runtime.
bool ShadowDisplayAvailable(void);

/// Creates a virtual display with the requested logical size and places it at (originX, originY).
/// Returns an opaque handle to keep alive for the display's lifetime, or NULL on failure.
ShadowDisplayRef _Nullable ShadowDisplayCreate(
    uint32_t width,
    uint32_t height,
    int32_t originX,
    int32_t originY,
    uint32_t * _Nonnull outDisplayID
);

/// Moves a virtual display to global origin (originX, originY) for this login session.
void ShadowDisplaySetOrigin(uint32_t displayID, int32_t originX, int32_t originY);

/// Reads the current global display bounds for a display ID.
void ShadowDisplayGetBounds(
    uint32_t displayID,
    double * _Nonnull x,
    double * _Nonnull y,
    double * _Nonnull width,
    double * _Nonnull height
);

/// Destroys a virtual display created by ShadowDisplayCreate.
void ShadowDisplayDestroy(ShadowDisplayRef _Nonnull ref);

#ifdef __cplusplus
}
#endif

#endif
