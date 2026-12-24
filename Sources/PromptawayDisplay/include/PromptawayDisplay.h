#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// A display that exists only in software, for a Mac whose own one is off because its lid is closed. It lives as long as this object,
/// and macOS also removes it when our process ends. Apple has no documented way to make one, so every step may fail, and then this is nil.
@interface SoftwareDisplay : NSObject
@property (readonly) CGDirectDisplayID displayID;
/// The size is in points. The picture has twice as many pixels each way, as on a Retina display.
+ (nullable instancetype)displayWithWidth:(uint32_t)width height:(uint32_t)height;
@end

NS_ASSUME_NONNULL_END
