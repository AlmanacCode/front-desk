// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

#import "ShadowDisplayBridge.h"
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@interface FDVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@interface FDVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int serialNum;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int vendorID;
@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(nonatomic) CGPoint whitePoint;
@end

@interface FDVirtualDisplaySettings : NSObject
@property(nonatomic) unsigned int hiDPI;
@property(retain, nonatomic) NSArray *modes;
@end

@interface FDVirtualDisplay : NSObject
@property(readonly, nonatomic) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@end

bool ShadowDisplayAvailable(void) {
    return NSClassFromString(@"CGVirtualDisplay") != nil
        && NSClassFromString(@"CGVirtualDisplayDescriptor") != nil
        && NSClassFromString(@"CGVirtualDisplaySettings") != nil
        && NSClassFromString(@"CGVirtualDisplayMode") != nil;
}

ShadowDisplayRef _Nullable ShadowDisplayCreate(
    uint32_t width,
    uint32_t height,
    int32_t originX,
    int32_t originY,
    uint32_t * _Nonnull outDisplayID
) {
    *outDisplayID = 0;
    Class displayClass = NSClassFromString(@"CGVirtualDisplay");
    Class descClass = NSClassFromString(@"CGVirtualDisplayDescriptor");
    Class settingsClass = NSClassFromString(@"CGVirtualDisplaySettings");
    Class modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!displayClass || !descClass || !settingsClass || !modeClass) {
        return NULL;
    }

    FDVirtualDisplayDescriptor *desc = [[descClass alloc] init];
    desc.name = @"Front Desk Shadow";
    desc.maxPixelsWide = width;
    desc.maxPixelsHigh = height;
    desc.sizeInMillimeters = CGSizeMake(310.0, 194.0);
    desc.productID = 0xFD01;
    desc.vendorID = 0xFD01;
    desc.serialNum = 0x0001;
    desc.redPrimary = CGPointMake(0.64, 0.33);
    desc.greenPrimary = CGPointMake(0.30, 0.60);
    desc.bluePrimary = CGPointMake(0.15, 0.06);
    desc.whitePoint = CGPointMake(0.3127, 0.3290);
    desc.queue = dispatch_get_main_queue();

    FDVirtualDisplay *display = [[displayClass alloc] initWithDescriptor:desc];
    if (!display) {
        return NULL;
    }

    FDVirtualDisplaySettings *settings = [[settingsClass alloc] init];
    settings.hiDPI = 0;
    id mode = [[modeClass alloc] initWithWidth:width height:height refreshRate:60.0];
    settings.modes = mode ? @[mode] : @[];
    if (![display applySettings:settings]) {
        return NULL;
    }

    CGDirectDisplayID displayID = display.displayID;
    *outDisplayID = (uint32_t)displayID;

    (void)originX;
    (void)originY;

    return (__bridge_retained ShadowDisplayRef)display;
}

void ShadowDisplaySetOrigin(uint32_t displayID, int32_t originX, int32_t originY) {
    CGDisplayConfigRef cfg = NULL;
    if (CGBeginDisplayConfiguration(&cfg) == kCGErrorSuccess && cfg != NULL) {
        CGConfigureDisplayOrigin(cfg, (CGDirectDisplayID)displayID, originX, originY);
        CGCompleteDisplayConfiguration(cfg, kCGConfigureForSession);
    }
}

void ShadowDisplayGetBounds(
    uint32_t displayID,
    double * _Nonnull x,
    double * _Nonnull y,
    double * _Nonnull width,
    double * _Nonnull height
) {
    CGRect bounds = CGDisplayBounds((CGDirectDisplayID)displayID);
    *x = bounds.origin.x;
    *y = bounds.origin.y;
    *width = bounds.size.width;
    *height = bounds.size.height;
}

void ShadowDisplayDestroy(ShadowDisplayRef _Nonnull ref) {
    id display = (__bridge_transfer id)ref;
    (void)display;
}
