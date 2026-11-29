// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

#import "DeskDisplay.h"

// The shapes of CoreGraphics' virtual display classes, as display utilities that ship them
// (DeskPad, BetterDisplay and others) declare them. Declared as protocols, so nothing links against
// the classes: they are found with NSClassFromString and checked with respondsToSelector.
@protocol FDDescriptorShape <NSObject>
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int serialNum;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int vendorID;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@end

@protocol FDModeShape <NSObject>
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@protocol FDSettingsShape <NSObject>
@property(nonatomic) unsigned int hiDPI;
@property(retain, nonatomic) NSArray *modes;
@end

@protocol FDDisplayShape <NSObject>
@property(readonly, nonatomic) unsigned int displayID;
- (instancetype)initWithDescriptor:(id)descriptor;
- (BOOL)applySettings:(id)settings;
@end

static NSString *const FDDescriptorClass = @"CGVirtualDisplayDescriptor";
static NSString *const FDModeClass = @"CGVirtualDisplayMode";
static NSString *const FDSettingsClass = @"CGVirtualDisplaySettings";
static NSString *const FDDisplayClass = @"CGVirtualDisplay";

/// Points per millimetre at about 92 dots per inch, a desktop monitor's density at 1×.
static const double FDMillimetresPerPoint = 0.2745;

@implementation FDVirtualDisplay {
    id<FDDisplayShape> _display;
}

+ (BOOL)isAvailable {
    Class descriptor = NSClassFromString(FDDescriptorClass);
    Class mode = NSClassFromString(FDModeClass);
    Class settings = NSClassFromString(FDSettingsClass);
    Class display = NSClassFromString(FDDisplayClass);
    if (!descriptor || !mode || !settings || !display) return NO;
    for (NSString *name in @[
             @"setName:", @"setMaxPixelsHigh:", @"setMaxPixelsWide:", @"setSizeInMillimeters:", @"setSerialNum:",
             @"setProductID:", @"setVendorID:", @"setDispatchQueue:"
         ]) {
        if (![descriptor instancesRespondToSelector:NSSelectorFromString(name)]) return NO;
    }
    if (![mode instancesRespondToSelector:@selector(initWithWidth:height:refreshRate:)]) return NO;
    if (![settings instancesRespondToSelector:@selector(setHiDPI:)] ||
        ![settings instancesRespondToSelector:@selector(setModes:)])
        return NO;
    return [display instancesRespondToSelector:@selector(initWithDescriptor:)] &&
           [display instancesRespondToSelector:@selector(applySettings:)] &&
           [display instancesRespondToSelector:@selector(displayID)];
}

- (nullable instancetype)initWithName:(NSString *)name
                               vendor:(uint32_t)vendor
                              product:(uint32_t)product
                               serial:(uint32_t)serial
                                width:(uint32_t)width
                               height:(uint32_t)height
                                hiDPI:(BOOL)hiDPI
                                queue:(dispatch_queue_t)queue {
    if (![FDVirtualDisplay isAvailable] || width == 0 || height == 0) return nil;
    self = [super init];
    if (!self) return nil;
    uint32_t scale = hiDPI ? 2 : 1;
    id<FDDescriptorShape> descriptor = [[NSClassFromString(FDDescriptorClass) alloc] init];
    [descriptor setDispatchQueue:queue];
    descriptor.name = name;
    descriptor.maxPixelsWide = width * scale;
    descriptor.maxPixelsHigh = height * scale;
    descriptor.sizeInMillimeters = CGSizeMake(width * FDMillimetresPerPoint, height * FDMillimetresPerPoint);
    descriptor.vendorID = vendor;
    descriptor.productID = product;
    descriptor.serialNum = serial;
    id<FDDisplayShape> display = [[NSClassFromString(FDDisplayClass) alloc] initWithDescriptor:descriptor];
    if (!display) return nil;
    id<FDSettingsShape> settings = [[NSClassFromString(FDSettingsClass) alloc] init];
    settings.hiDPI = hiDPI ? 1 : 0;
    NSMutableArray *modes = [NSMutableArray array];
    [modes addObject:[[NSClassFromString(FDModeClass) alloc] initWithWidth:width height:height refreshRate:60]];
    if (hiDPI) {
        [modes addObject:[[NSClassFromString(FDModeClass) alloc] initWithWidth:width * 2
                                                                        height:height * 2
                                                                   refreshRate:60]];
    }
    settings.modes = modes;
    if (![display applySettings:settings]) return nil;
    _display = display;
    return self;
}

- (CGDirectDisplayID)displayID {
    return _display.displayID;
}

@end
