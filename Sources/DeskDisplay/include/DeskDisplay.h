// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// One virtual display, held by this process for as long as the object lives (and, once its origin
/// was moved, until the process exits: macOS keeps such a display until its creator is gone).
///
/// It is built on CoreGraphics' CGVirtualDisplay classes, which are not public API. They are looked
/// up by name at run time and every selector is checked before it is sent, so a macOS without them
/// gives nil here instead of crashing at launch or on the first message.
@interface FDVirtualDisplay : NSObject

/// Whether this macOS has every class and selector the display needs.
+ (BOOL)isAvailable;

/// A display of `width` × `height` points. With `hiDPI` it also offers twice the pixels, and macOS
/// picks the sharper mode where it allows it. The vendor, product and serial numbers are its
/// identity: macOS keeps a colour profile and an arrangement per identity, so reuse the same ones.
- (nullable instancetype)initWithName:(NSString *)name
                               vendor:(uint32_t)vendor
                              product:(uint32_t)product
                               serial:(uint32_t)serial
                                width:(uint32_t)width
                               height:(uint32_t)height
                                hiDPI:(BOOL)hiDPI
                                queue:(dispatch_queue_t)queue;

- (instancetype)init NS_UNAVAILABLE;

/// The display's ID, as CoreGraphics' display functions take it.
@property(nonatomic, readonly) CGDirectDisplayID displayID;

@end

NS_ASSUME_NONNULL_END
