// The default core: an ordinary Mac. With --serve it talks to the interface as described in PROTOCOL.md.
#import <Foundation/Foundation.h>
#import <IOKit/ps/IOPSKeys.h>
#import <IOKit/ps/IOPowerSources.h>
#import "Sampler.h"
#import "ScreenColor.h"
#include <errno.h>
#include <fcntl.h>
#include <signal.h>
#include <unistd.h>

enum { LineMax = 1 << 18 };

static BOOL say(NSDictionary *message) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:message options:0 error:NULL];
    if (!data) return NO;
    return fwrite(data.bytes, 1, data.length, stdout) == data.length && fputc('\n', stdout) != EOF && !fflush(stdout);
}

@interface MacCore : NSObject
- (void)run;
@end

@implementation MacCore {
    dispatch_source_t _input, _timer;
    NSMutableData *_line;
    NSArray<NSDictionary *> *_clusters, *_before; // The processors' counters of the last reading.
    uint64_t _beforeAt, _colorAt;
    NSMutableArray<NSNumber *> *_load;
    ScreenColor _color;
    BOOL _expanded, _dark, _greeted;
}

// ---- What there is

- (NSDictionary *)describe {
    NSArray *processors = cpuSnapshot()[@"processors"];
    _clusters = coreClusters(processors.count);
    const BOOL laptop = [batterySnapshot()[@"percent"] isKindOfClass:NSNumber.class];
    return @{
        @"type": @"describe", @"protocol": @1,
        @"core": @{@"name": @"PhotonCore"},
        @"text": @{@"flow.device.symbol": laptop ? @"laptopcomputer" : @"desktopcomputer"},
        @"cpu": @{@"clusters": processors.count && processors.count <= 32 ? _clusters : @[]},
        @"modules": @[
            @{@"id": @"mode", @"title": @"性能模式", @"symbol": @"gauge.with.dots.needle.50percent", @"controls": @[
                @{@"kind": @"note", @"lines": @2, @"text": @"由 macOS 自动调度。低电量模式在系统设置里切换。"},
                @{@"kind": @"button", @"title": @"系统电池设置…",
                  @"open": @"x-apple.systempreferences:com.apple.Battery-Settings.extension"}]},
            @{@"id": @"color", @"title": @"屏幕颜色", @"symbol": @"paintpalette.fill", @"action": @"color"}],
    };
}

// ---- What the interface says

- (void)take:(NSDictionary *)message {
    NSString *type = message[@"type"];
    if (![type isKindOfClass:NSString.class]) return;
    if ([type isEqualToString:@"hello"]) {
        _greeted = YES;
        [self say:[self describe]];
        [self read];
        [self schedule];
    } else if ([type isEqualToString:@"watch"]) {
        const BOOL expanded = [message[@"expanded"] isEqual:@YES];
        if (expanded == _expanded) return;
        _expanded = expanded;
        [self read];
        [self schedule];
    } else if ([type isEqualToString:@"screen"]) {
        _dark = [message[@"on"] isEqual:@NO];
        _before = nil;
        if (!_dark) [self read];
        [self schedule];
    } else if ([type isEqualToString:@"set"]) [self set:message];
    else if ([type isEqualToString:@"bye"]) exit(0);
}

- (void)set:(NSDictionary *)message {
    BOOL done = NO;
    if ([message[@"control"] isEqual:@"color"]) {
        done = setScreenColor(screenColor() == ScreenColorSRGB ? ScreenColorOwn : ScreenColorSRGB);
        _colorAt = 0;
    }
    NSMutableDictionary *result = [NSMutableDictionary dictionaryWithDictionary:@{@"type": @"result", @"id": message[@"id"] ?: @0, @"ok": @(done)}];
    if (!done) result[@"text"] = @"没有切换成功";
    [self say:result];
    [self read];
}

// ---- What is read

- (NSDictionary *)cpu {
    NSArray<NSDictionary *> *now = cpuSnapshot()[@"processors"];
    const uint64_t at = uptimeMilliseconds();
    if (_before.count != now.count) {
        _before = now;
        _beforeAt = at;
        _load = nil;
        return @{};
    }
    // The counters move in steps of a hundredth of a second. Half a second is the least for a percentage.
    if (at - _beforeAt >= 500) {
        _load = [NSMutableArray array];
        for (NSUInteger i = 0; i < now.count; ++i) {
            const uint32_t busy = [now[i][@"busy"] unsignedIntValue] - [_before[i][@"busy"] unsignedIntValue],
                idle = [now[i][@"idle"] unsignedIntValue] - [_before[i][@"idle"] unsignedIntValue];
            [_load addObject:busy + (double)idle > 0 ? @(100.0 * busy / (busy + (double)idle)) : @0];
        }
        _before = now;
        _beforeAt = at;
    }
    if (!_load) return @{};
    NSMutableArray *rows = [NSMutableArray array];
    double all = 0;
    NSUInteger core = 0;
    for (NSDictionary *cluster in _clusters) {
        const NSUInteger count = [cluster[@"cores"] unsignedIntegerValue];
        double sum = 0;
        for (NSUInteger i = 0; i < count && core < _load.count; ++i) sum += _load[core++].doubleValue;
        all += sum;
        if (count) [rows addObject:@{@"title": cluster[@"title"], @"value": [NSString stringWithFormat:@"%lu 核", (unsigned long)count],
                                     @"state": [NSString stringWithFormat:@"平均 %.0f%%", sum / count]}];
    }
    const NSProcessInfoThermalState heat = NSProcessInfo.processInfo.thermalState;
    static NSString *const heats[] = {@"正常", @"偏热", @"很热，正在降频", @"过热，严重降频"};
    [rows addObject:@{@"title": @"散热", @"state": heats[MIN(MAX(heat, 0), 3)], @"hot": @(heat >= NSProcessInfoThermalStateSerious)}];
    return @{@"load": _load, @"rows": rows, @"summary": [NSString stringWithFormat:@"%.0f%% · %lu 核", all / MAX(1, _load.count),
                                                         (unsigned long)_load.count]};
}

- (NSDictionary *)power {
    NSDictionary *battery = batterySnapshot();
    NSNumber *percent = battery[@"percent"];
    const BOOL laptop = [percent isKindOfClass:NSNumber.class], external = !laptop || [battery[@"external_power"] boolValue];
    double system = systemWatts(), charge = 0;
    const double cell = [battery[@"voltage_mv"] doubleValue] * [battery[@"current_ua"] doubleValue] / 1e9; // Negative while discharging.
    const BOOL measured = laptop && battery[@"voltage_mv"] && battery[@"current_ua"] && fabs(cell) < 400;
    if (measured && external) charge = MAX(0, cell);
    if (system < 0 && measured && !external && cell < 0) system = -cell; // All of it comes from the battery.

    NSMutableDictionary *power = [NSMutableDictionary dictionary];
    power[@"system_w"] = @(system);
    power[@"external"] = @(external);
    power[@"battery"] = @(laptop);
    if (!laptop) power[@"summary"] = @"外接电源供电";
    else {
        power[@"percent"] = percent;
        if (measured) power[@"battery_w"] = @(cell);
        NSMutableArray *parts = [NSMutableArray array];
        if (battery[@"cycles"]) [parts addObject:[NSString stringWithFormat:@"循环 %@ 次", battery[@"cycles"]]];
        if (battery[@"temperature_c100"]) [parts addObject:[NSString stringWithFormat:@"电池 %.0f °C", [battery[@"temperature_c100"] doubleValue] / 100]];
        power[@"detail"] = [parts componentsJoinedByString:@" · "];
        [self times:power charging:charge > 0.05];
    }
    if (system >= 0) power[@"flow"] = @{@"input_w": @(external ? system + charge : 0), @"charge_w": @(charge),
                                        @"discharge_w": @(external ? 0 : system), @"system_w": @(system)};
    else power[@"note"] = @"这台 Mac 没有提供整机功率";
    return power;
}

// How long it lasts and charges, as macOS itself estimates it.
- (void)times:(NSMutableDictionary *)power charging:(BOOL)charging {
    const CFTimeInterval left = IOPSGetTimeRemainingEstimate();
    if (left > 0) {
        power[@"hours_left"] = @(left / 3600);
        power[@"lasting"] = @[@{@"title": @"当前负载", @"hours": @(left / 3600), @"state": @"系统估计"}];
    }
    if (!charging) return;
    id info = CFBridgingRelease(IOPSCopyPowerSourcesInfo());
    NSArray *sources = info ? CFBridgingRelease(IOPSCopyPowerSourcesList((__bridge CFTypeRef)info)) : nil;
    for (id source in sources) {
        NSDictionary *one = (__bridge NSDictionary *)IOPSGetPowerSourceDescription((__bridge CFTypeRef)info, (__bridge CFTypeRef)source);
        NSNumber *minutes = one[@kIOPSTimeToFullChargeKey];
        if (![one[@kIOPSTypeKey] isEqual:@kIOPSInternalBatteryType] || minutes.doubleValue <= 0) continue;
        power[@"hours_full"] = @(minutes.doubleValue / 60);
        power[@"filling"] = @[@{@"title": @"充满还要", @"hours": power[@"hours_full"]}];
    }
}

- (NSDictionary *)modules {
    // Asking takes a while, and the answer changes only by hand.
    const uint64_t now = uptimeMilliseconds();
    if (!_colorAt || now - _colorAt > 10000) {
        _color = screenColor();
        _colorAt = now;
    }
    static NSString *const colors[] = {@"准确", @"鲜艳", @"系统里另选", @"不可用"};
    const BOOL low = NSProcessInfo.processInfo.lowPowerModeEnabled;
    return @{@"mode": @{@"text": low ? @"系统低电量" : @"系统普通", @"on": @(low)},
             @"color": @{@"text": colors[_color], @"on": @(_color == ScreenColorSRGB), @"enabled": @(_color != ScreenColorNone)}};
}

- (void)read {
    if (!_greeted || _dark) return;
    NSMutableDictionary *state = [NSMutableDictionary dictionaryWithDictionary:@{@"type": @"state", @"power": [self power]}];
    NSDictionary *cpu = [self cpu];
    if (cpu.count) state[@"cpu"] = cpu;
    if (_expanded || !_colorAt) { // Once at the start, so that the panel never opens empty.
        state[@"modules"] = [self modules];
        const NSOperatingSystemVersion system = NSProcessInfo.processInfo.operatingSystemVersion;
        state[@"status"] = [NSString stringWithFormat:@"macOS %ld.%ld", (long)system.majorVersion, (long)system.minorVersion];
    }
    [self say:state];
    // A load takes two readings. The second one does not wait for the timer.
    if (!cpu.count) dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{ [self read]; });
}

- (void)say:(NSDictionary *)message { if (!say(message)) exit(0); } // The interface has gone.

- (void)schedule {
    const uint64_t period = _dark ? DISPATCH_TIME_FOREVER : (_expanded ? 1 : 5) * NSEC_PER_SEC;
    dispatch_source_set_timer(_timer, _dark ? DISPATCH_TIME_FOREVER : dispatch_time(DISPATCH_TIME_NOW, (int64_t)period), period, NSEC_PER_SEC / 5);
}

- (void)input {
    char bytes[8192];
    const ssize_t n = read(STDIN_FILENO, bytes, sizeof(bytes));
    if (n < 0 && (errno == EINTR || errno == EAGAIN)) return;
    if (n <= 0) exit(0);
    const char *at = bytes, *end = bytes + n;
    while (at < end) {
        const char *stop = memchr(at, '\n', (size_t)(end - at));
        [_line appendBytes:at length:(size_t)((stop ?: end) - at)];
        if (_line.length > LineMax) exit(1);
        if (!stop) return;
        id message = [NSJSONSerialization JSONObjectWithData:_line options:0 error:NULL];
        _line.length = 0;
        if ([message isKindOfClass:NSDictionary.class]) [self take:message];
        at = stop + 1;
    }
}

- (void)run {
    signal(SIGPIPE, SIG_IGN);
    _line = [NSMutableData data];
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_timer, ^{ [self read]; });
    dispatch_source_set_timer(_timer, DISPATCH_TIME_FOREVER, DISPATCH_TIME_FOREVER, 0);
    dispatch_resume(_timer);
    _input = dispatch_source_create(DISPATCH_SOURCE_TYPE_READ, STDIN_FILENO, 0, dispatch_get_main_queue());
    dispatch_source_set_event_handler(_input, ^{ [self input]; });
    dispatch_resume(_input);
    CFRunLoopRun();
}
@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc > 1 && !strcmp(argv[1], "--serve")) {
            [[MacCore new] run];
            return 0;
        }
        const BOOL once = argc > 1 && !strcmp(argv[1], "--once");
        do {
            @autoreleasepool { if (!say(snapshot())) return 1; }
            if (once) break;
            sleep(1);
        } while (YES);
    }
    return 0;
}
