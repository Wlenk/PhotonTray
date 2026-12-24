#import "ScreenColor.h"
#include <ColorSync/ColorSync.h>
#include <CoreGraphics/CoreGraphics.h>

static NSString *const SRGBProfile = @"/System/Library/ColorSync/Profiles/sRGB Profile.icc";

ScreenColor screenColor(void) {
    CFUUIDRef display = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID());
    if (!display) return ScreenColorNone;
    NSDictionary *info = CFBridgingRelease(ColorSyncDeviceCopyDeviceInfo(kColorSyncDisplayDeviceClass, display));
    CFRelease(display);
    if (!info) return ScreenColorNone;
    NSDictionary *custom = info[(__bridge NSString *)kColorSyncCustomProfiles];
    if (![custom isKindOfClass:NSDictionary.class]) return ScreenColorOwn;
    ScreenColor found = ScreenColorOwn;
    for (NSURL *profile in custom.allValues) {
        if (![profile isKindOfClass:NSURL.class]) continue;
        if (![profile.path isEqualToString:SRGBProfile]) return ScreenColorOther; // Chosen in the system settings.
        found = ScreenColorSRGB;
    }
    return found;
}

BOOL setScreenColor(ScreenColor wanted) {
    CFUUIDRef display = CGDisplayCreateUUIDFromDisplayID(CGMainDisplayID());
    if (!display) return NO;
    const id profile = wanted == ScreenColorSRGB ? [NSURL fileURLWithPath:SRGBProfile] : NSNull.null; // Null: the display's own again.
    NSDictionary *change = @{(__bridge NSString *)kColorSyncDeviceDefaultProfileID: profile};
    const BOOL done = ColorSyncDeviceSetCustomProfiles(kColorSyncDisplayDeviceClass, display, (__bridge CFDictionaryRef)change);
    CFRelease(display);
    return done;
}
