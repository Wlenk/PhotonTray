#import "Sampler.h"
#import <IOKit/IOKitLib.h>
#import <mach/mach.h>
#import <mach/host_info.h>
#import <mach/mach_time.h>
#include <sys/sysctl.h>

static id property(io_service_t service, NSString *name) {
    return CFBridgingRelease(IORegistryEntryCreateCFProperty(
        service, (__bridge CFStringRef)name, kCFAllocatorDefault, 0));
}

static NSNumber *number(id value) {
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

uint64_t uptimeMilliseconds(void) {
    mach_timebase_info_data_t scale;
    if (mach_timebase_info(&scale) != KERN_SUCCESS || !scale.numer || !scale.denom) return 0;
    return (uint64_t)((__uint128_t)mach_absolute_time() * scale.numer / scale.denom / 1000000);
}

NSDictionary *cpuSnapshot(void) {
    natural_t count = 0;
    mach_msg_type_number_t words = 0;
    processor_info_array_t info = NULL;
    NSMutableArray *logicalProcessors = [NSMutableArray array];
    if (host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &words) == KERN_SUCCESS &&
        info && words == count * CPU_STATE_MAX) {
        const natural_t *ticks = (const natural_t *)info;
        for (natural_t cpu = 0; cpu < count; ++cpu) {
            const natural_t *state = ticks + cpu * CPU_STATE_MAX;
            const uint64_t busy = (uint64_t)state[CPU_STATE_USER] + state[CPU_STATE_SYSTEM] +
                state[CPU_STATE_NICE];
            [logicalProcessors addObject:@{@"busy": @(busy), @"idle": @(state[CPU_STATE_IDLE])}];
        }
    }
    if (info) vm_deallocate(mach_task_self(), (vm_address_t)info, words * sizeof(integer_t));

    NSMutableArray *levels = [NSMutableArray array];
    uint32_t levelCount = 0;
    size_t size = sizeof(levelCount);
    if (!sysctlbyname("hw.nperflevels", &levelCount, &size, NULL, 0) && levelCount <= 16) {
        for (uint32_t index = 0; index < levelCount; ++index) {
            char key[64];
            uint32_t logical = 0;
            size_t logicalSize = sizeof(logical);
            snprintf(key, sizeof(key), "hw.perflevel%u.logicalcpu", index);
            if (sysctlbyname(key, &logical, &logicalSize, NULL, 0)) continue;
            snprintf(key, sizeof(key), "hw.perflevel%u.name", index);
            char name[128] = {0};
            size_t nameSize = sizeof(name);
            NSString *label = !sysctlbyname(key, name, &nameSize, NULL, 0) ?
                [NSString stringWithUTF8String:name] : @"Unknown";
            [levels addObject:@{@"name": label ?: @"Unknown", @"logical_cpus": @(logical)}];
        }
    }
    uint32_t physicalCount = 0;
    size_t physicalSize = sizeof(physicalCount);
    if (sysctlbyname("hw.physicalcpu", &physicalCount, &physicalSize, NULL, 0) ||
        physicalCount == 0 || physicalCount > logicalProcessors.count ||
        logicalProcessors.count % physicalCount != 0) {
        physicalCount = (uint32_t)logicalProcessors.count;
    }
    NSMutableArray *processors = [NSMutableArray arrayWithCapacity:physicalCount];
    const NSUInteger groupSize = physicalCount ? logicalProcessors.count / physicalCount : 1;
    for (NSUInteger physical = 0; physical < physicalCount; ++physical) {
        uint64_t busy = 0, idle = 0;
        for (NSUInteger logical = 0; logical < groupSize; ++logical) {
            NSDictionary *sample = logicalProcessors[physical * groupSize + logical];
            busy += [sample[@"busy"] unsignedLongLongValue];
            idle += [sample[@"idle"] unsignedLongLongValue];
        }
        [processors addObject:@{@"busy": @(busy), @"idle": @(idle)}];
    }
    return @{@"processors": processors, @"logical_processors": logicalProcessors.count ?
        @(logicalProcessors.count) : @0, @"performance_levels": levels};
}

NSDictionary *batterySnapshot(void) {
    io_service_t service = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("AppleSmartBattery"));
    if (!service) return @{@"available": @NO};

    NSNumber *capacity = number(property(service, @"CurrentCapacity"));
    NSNumber *maximum = number(property(service, @"MaxCapacity"));
    NSNumber *voltage = number(property(service, @"Voltage"));
    NSNumber *amperage = number(property(service, @"Amperage"));
    NSNumber *cycles = number(property(service, @"CycleCount"));
    NSNumber *temperature = number(property(service, @"Temperature"));
    id onlineValue = property(service, @"ExternalConnected");
    id chargingValue = property(service, @"IsCharging");
    IOObjectRelease(service);

    NSMutableDictionary *battery = [@{@"available": @YES} mutableCopy];
    if (capacity && maximum && maximum.intValue > 0 && capacity.intValue >= 0)
        battery[@"percent"] = @((int)lround(100.0 * capacity.doubleValue / maximum.doubleValue));
    if (voltage && voltage.intValue > 0) battery[@"voltage_mv"] = voltage;
    if (amperage) battery[@"current_ua"] = @((int64_t)amperage.longLongValue * 1000);
    if (cycles) battery[@"cycles"] = cycles;
    if (temperature && temperature.intValue > 0) battery[@"temperature_c100"] = temperature;
    if ([onlineValue respondsToSelector:@selector(boolValue)]) battery[@"external_power"] = @([onlineValue boolValue]);
    if ([chargingValue respondsToSelector:@selector(boolValue)]) battery[@"charging"] = @([chargingValue boolValue]);
    return battery;
}

// What the power controller measures: the whole machine in milliwatts, also on Macs without a battery.
double systemWatts(void) {
    io_service_t service = IOServiceGetMatchingService(MACH_PORT_NULL, IOServiceMatching("AppleSmartBattery"));
    if (!service) return -1;
    NSDictionary *telemetry = property(service, @"PowerTelemetryData");
    IOObjectRelease(service);
    NSNumber *load = [telemetry isKindOfClass:NSDictionary.class] ? number(telemetry[@"SystemLoad"]) : nil;
    const double watts = load.doubleValue / 1000;
    return load && watts > 0 && watts < 1000 ? watts : -1;
}

// The letter that the device tree gives the kind of the first core, or zero.
static char firstCoreKind(void) {
    io_registry_entry_t core = IORegistryEntryFromPath(MACH_PORT_NULL, "IODeviceTree:/cpus/cpu0");
    if (!core) return 0;
    NSData *kind = property(core, @"cluster-type");
    IOObjectRelease(core);
    return [kind isKindOfClass:NSData.class] && kind.length ? *(const char *)kind.bytes : 0;
}

static uint32_t unsignedNamed(const char *name) {
    uint32_t value = 0;
    size_t size = sizeof(value);
    return sysctlbyname(name, &value, &size, NULL, 0) ? 0 : value;
}

// The groups of cores in the order in which the kernel numbers them. This is the only place that knows them:
// the interface draws whatever is returned here.
NSArray<NSDictionary *> *coreClusters(NSUInteger cores) {
    static NSDictionary<NSString *, NSString *> *names;
    if (!names) names = @{@"Performance": @"性能核心", @"Efficiency": @"能效核心", @"Super": @"超级核心"};
    NSMutableArray<NSDictionary *> *levels = [NSMutableArray array];
    const uint32_t count = unsignedNamed("hw.nperflevels");
    NSUInteger found = 0;
    for (uint32_t level = 0; level < count && count > 1 && count <= 4; ++level) {
        char key[64], name[64] = "";
        size_t size = sizeof(name) - 1;
        snprintf(key, sizeof(key), "hw.perflevel%u.physicalcpu_max", level);
        const uint32_t part = unsignedNamed(key);
        snprintf(key, sizeof(key), "hw.perflevel%u.name", level);
        if (sysctlbyname(key, name, &size, NULL, 0)) name[0] = 0;
        NSString *own = [NSString stringWithUTF8String:name] ?: @"";
        found += part;
        if (part) [levels addObject:@{@"title": names[own] ?: own, @"cores": @(part)}];
    }
    // Levels go from fast to slow. Apple silicon numbers its efficiency cores first.
    if (found != cores || !cores) return @[@{@"title": @"核心", @"cores": @(cores)}];
    const char kind = firstCoreKind();
    return !kind || kind == 'E' ? levels.reverseObjectEnumerator.allObjects : levels;
}

NSDictionary *snapshot(void) {
    return @{
        @"schema": @1,
        @"sampled_uptime_ms": @(uptimeMilliseconds()),
        @"low_power_mode": @(NSProcessInfo.processInfo.lowPowerModeEnabled),
        @"background_efficiency_cores_available": @NO,
        @"cpu": cpuSnapshot(),
        @"battery": batterySnapshot(),
    };
}
