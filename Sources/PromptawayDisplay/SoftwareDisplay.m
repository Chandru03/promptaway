#import "PromptawayDisplay.h"

// What we use of CoreGraphics' own classes. They're looked up by name, so the app also starts where they're missing.
@interface PromptawayDisplayShapes : NSObject
- (instancetype)initWithDescriptor:(id)descriptor;
- (instancetype)initWithWidth:(uint32_t)width height:(uint32_t)height refreshRate:(double)rate;
- (BOOL)applySettings:(id)settings;
@end

@implementation SoftwareDisplay {
    id _display;
}

+ (nullable instancetype)displayWithWidth:(uint32_t)width height:(uint32_t)height {
    Class describe = NSClassFromString(@"CGVirtualDisplayDescriptor"), mode = NSClassFromString(@"CGVirtualDisplayMode");
    Class settings = NSClassFromString(@"CGVirtualDisplaySettings"), display = NSClassFromString(@"CGVirtualDisplay");
    if (!describe || !mode || !settings || !display || !width || !height) return nil;
    @try {
        id about = [describe new];
        [about setValue:@"Promptaway" forKey:@"name"];
        [about setValue:dispatch_get_main_queue() forKey:@"queue"];
        [about setValue:@(width * 2) forKey:@"maxPixelsWide"];
        [about setValue:@(height * 2) forKey:@"maxPixelsHigh"];
        [about setValue:[NSValue valueWithSize:NSMakeSize(290, 290.0 * height / width)] forKey:@"sizeInMillimeters"];
        // The same numbers each time, so macOS recognises it and remembers how it was arranged.
        [about setValue:@0x5061 forKey:@"vendorID"];
        [about setValue:@1 forKey:@"productID"];
        [about setValue:@1 forKey:@"serialNum"];
        // Display P3, like a Mac's own display.
        [about setValue:[NSValue valueWithPoint:NSMakePoint(0.680, 0.320)] forKey:@"redPrimary"];
        [about setValue:[NSValue valueWithPoint:NSMakePoint(0.265, 0.690)] forKey:@"greenPrimary"];
        [about setValue:[NSValue valueWithPoint:NSMakePoint(0.150, 0.060)] forKey:@"bluePrimary"];
        [about setValue:[NSValue valueWithPoint:NSMakePoint(0.3127, 0.3290)] forKey:@"whitePoint"];
        id made = [(PromptawayDisplayShapes *)[display alloc] initWithDescriptor:about];
        id size = [(PromptawayDisplayShapes *)[mode alloc] initWithWidth:width height:height refreshRate:60];
        if (!made || !size) return nil;
        id how = [settings new];
        [how setValue:@1 forKey:@"hiDPI"];
        [how setValue:@[size] forKey:@"modes"];
        if (![(PromptawayDisplayShapes *)made applySettings:how]) return nil;
        SoftwareDisplay *result = [SoftwareDisplay new];
        result->_display = made;
        result->_displayID = [[made valueForKey:@"displayID"] unsignedIntValue];
        return result->_displayID ? result : nil;
    } @catch (NSException *exception) {
        NSLog(@"Promptaway: no software display: %@", exception.reason);
        return nil;
    }
}

@end
