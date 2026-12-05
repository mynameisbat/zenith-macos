#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// Typed access to CoreGraphics' private `CGVirtualDisplay` (the same interface Chromium's tests and DeskPad use).
@interface ZenithVirtualDisplayBridge : NSObject

/// The CGDirectDisplayID allocated by the window server, or 0 if inactive.
@property(readonly, nonatomic) CGDirectDisplayID displayID;

/// Whether the system window server supports CGVirtualDisplay.
+ (BOOL)isSupported;

/// Which step failed in the last initializer that returned nil, in English, for Settings and the log.
@property(class, readonly, copy, nullable) NSString *lastFailureReason;

/// Initializes and attaches a virtual display with the given properties.
- (nullable instancetype)initWithName:(NSString *)name
                                width:(NSUInteger)width
                               height:(NSUInteger)height
                          refreshRate:(CGFloat)refreshRate
                                hiDPI:(BOOL)hiDPI
                             vendorID:(unsigned int)vendorID
                            productID:(unsigned int)productID
                         serialNumber:(unsigned int)serialNumber;

/// Destroys the virtual display.
- (void)destroy;

@end

NS_ASSUME_NONNULL_END
