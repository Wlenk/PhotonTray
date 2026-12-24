#pragma once
#import <Foundation/Foundation.h>

// Reads the machine. Changes nothing.
uint64_t uptimeMilliseconds(void);
NSDictionary *cpuSnapshot(void);
NSDictionary *batterySnapshot(void);
double systemWatts(void);                                    // Negative when unknown.
NSArray<NSDictionary *> *coreClusters(NSUInteger cores);     // {title, cores}, in the kernel's order.
NSDictionary *snapshot(void);                                // Everything raw, for --once.
