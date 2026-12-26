#import "ZenithVirtualDisplayBridge.h"
#import <os/log.h>

// Private CoreGraphics interfaces
@class CGVirtualDisplayDescriptor;

@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@interface CGVirtualDisplaySettings : NSObject
@property(retain, nonatomic) NSArray<CGVirtualDisplayMode *> *modes;
@property(nonatomic) unsigned int hiDPI;
@end

@interface CGVirtualDisplay : NSObject
@property(readonly, nonatomic) CGDirectDisplayID displayID;
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@end

@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(nonatomic) CGPoint whitePoint;
@property(nonatomic) CGPoint redPrimary;
@property(nonatomic) CGPoint greenPrimary;
@property(nonatomic) CGPoint bluePrimary;
@property(copy, nonatomic) void (^terminationHandler)(id, CGVirtualDisplay *);
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsHigh;
@property(nonatomic) unsigned int maxPixelsWide;
@property(nonatomic) CGSize sizeInMillimeters;
@property(nonatomic) unsigned int serialNum;
@property(nonatomic) unsigned int productID;
@property(nonatomic) unsigned int vendorID;
@end

@interface ZenithVirtualDisplayBridge ()
@property(strong, nonatomic, nullable) CGVirtualDisplay *display;
@end

static NSString *zenithLastFailureReason = nil;

/// The logger `ZenithLog.logger(.displays)` uses. Its names are repeated here: this target cannot import Swift.
static os_log_t ZenithVirtualDisplayLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ log = os_log_create("com.zenith.workspace", "displays"); });
    return log;
}

static void ZenithVirtualDisplayFail(NSString *reason) {
    zenithLastFailureReason = [reason copy];
    os_log_error(ZenithVirtualDisplayLog(), "virtual display: %{public}@", reason);
}

@implementation ZenithVirtualDisplayBridge

+ (BOOL)isSupported {
    return NSClassFromString(@"CGVirtualDisplay") != nil
        && NSClassFromString(@"CGVirtualDisplayDescriptor") != nil
        && NSClassFromString(@"CGVirtualDisplayMode") != nil
        && NSClassFromString(@"CGVirtualDisplaySettings") != nil;
}

+ (nullable NSString *)lastFailureReason {
    return zenithLastFailureReason;
}

- (nullable instancetype)initWithName:(NSString *)name
                                width:(NSUInteger)width
                               height:(NSUInteger)height
                          refreshRate:(CGFloat)refreshRate
                                hiDPI:(BOOL)hiDPI
                             vendorID:(unsigned int)vendorID
                            productID:(unsigned int)productID
                         serialNumber:(unsigned int)serialNumber {
    self = [super init];
    if (!self) return nil;
    zenithLastFailureReason = nil;

    if (![ZenithVirtualDisplayBridge isSupported]) {
        ZenithVirtualDisplayFail(@"CGVirtualDisplay is not available on this system");
        return nil;
    }

    CGVirtualDisplayDescriptor *descriptor = [[CGVirtualDisplayDescriptor alloc] init];
    descriptor.name = name;
    descriptor.maxPixelsWide = (unsigned int)width;
    descriptor.maxPixelsHigh = (unsigned int)height;
    // A 27-inch 16:9 panel; macOS uses it for the display's DPI.
    descriptor.sizeInMillimeters = CGSizeMake(597, 336);
    descriptor.queue = dispatch_get_main_queue();
    descriptor.vendorID = vendorID;
    descriptor.productID = productID;
    descriptor.serialNum = serialNumber;
    // sRGB / D65 primaries, as Chromium sets them; set only where the class has them.
    if ([descriptor respondsToSelector:@selector(setWhitePoint:)]) {
        descriptor.whitePoint = CGPointMake(0.3125, 0.3291);
        descriptor.redPrimary = CGPointMake(0.6797, 0.3203);
        descriptor.greenPrimary = CGPointMake(0.2559, 0.6983);
        descriptor.bluePrimary = CGPointMake(0.1494, 0.0557);
    }
    if ([descriptor respondsToSelector:@selector(setTerminationHandler:)]) {
        descriptor.terminationHandler = ^(id sender, CGVirtualDisplay *display) {
            os_log(ZenithVirtualDisplayLog(), "the window server ended virtual display %{public}u", display.displayID);
        };
    }

    CGVirtualDisplay *display = [[CGVirtualDisplay alloc] initWithDescriptor:descriptor];
    if (!display) {
        ZenithVirtualDisplayFail(@"the window server refused the display (initWithDescriptor returned nil)");
        return nil;
    }
    if (display.displayID == 0) {
        ZenithVirtualDisplayFail(@"the window server gave the display no ID");
        return nil;
    }

    NSMutableArray<CGVirtualDisplayMode *> *modes = [NSMutableArray array];
    if (hiDPI && width >= 2 && height >= 2) {
        CGVirtualDisplayMode *hidpiMode = [[CGVirtualDisplayMode alloc] initWithWidth:(unsigned int)(width / 2) height:(unsigned int)(height / 2) refreshRate:(double)refreshRate];
        if (hidpiMode) [modes addObject:hidpiMode];
    }
    CGVirtualDisplayMode *nativeMode = [[CGVirtualDisplayMode alloc] initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate];
    if (nativeMode) [modes addObject:nativeMode];
    if (modes.count == 0) {
        ZenithVirtualDisplayFail(@"no display mode could be made");
        return nil;
    }

    CGVirtualDisplaySettings *settings = [[CGVirtualDisplaySettings alloc] init];
    settings.hiDPI = hiDPI ? 1 : 0;
    settings.modes = modes;

    if (![display applySettings:settings]) {
        ZenithVirtualDisplayFail([NSString stringWithFormat:@"the window server refused the modes (applySettings failed for %lux%lu, HiDPI %d)",
                                  (unsigned long)width, (unsigned long)height, hiDPI]);
        return nil;
    }
    os_log(ZenithVirtualDisplayLog(), "made virtual display %{public}u, %{public}lux%{public}lu, HiDPI %{public}d", display.displayID,
           (unsigned long)width, (unsigned long)height, hiDPI);

    _display = display;
    return self;
}

- (CGDirectDisplayID)displayID {
    return _display ? _display.displayID : 0;
}

- (void)destroy {
    _display = nil;
}

- (void)dealloc {
    [self destroy];
}

@end
