#pragma once
#import <Foundation/Foundation.h>

// The main display's color profile: its own, or sRGB, which leaves sRGB content unconverted and stronger than meant.
typedef enum { ScreenColorOwn, ScreenColorSRGB, ScreenColorOther, ScreenColorNone } ScreenColor;
ScreenColor screenColor(void);
BOOL setScreenColor(ScreenColor wanted); // Own or sRGB.
