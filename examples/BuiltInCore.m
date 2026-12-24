// A core inside the application, for a device whose service accepts only one program.
// PHOTON_BUILT_IN=examples/BuiltInCore.m sh ui/build-mac.sh
#import "TrayCore.h"

@interface PhotonBuiltInCore : NSObject <PhoCore> // The interface looks for exactly this name.
@end

@implementation PhotonBuiltInCore {
    void (^_receive)(NSDictionary *);
    NSTimer *_timer;
    BOOL _light;
}
- (instancetype)initWithReceiver:(void (^)(NSDictionary *))receive {
    if ((self = [super init])) _receive = [receive copy]; // Not to be called before "hello".
    return self;
}
- (void)state {
    _receive(@{@"type": @"state", @"status": @"内置 Core",
               @"modules": @{@"light": @{@"text": _light ? @"开启" : @"关闭", @"on": @(_light)}}});
}
- (void)send:(NSDictionary *)message { // Everything runs on the main thread. Long work belongs elsewhere.
    NSString *type = message[@"type"];
    if ([type isEqualToString:@"hello"]) {
        _receive(@{@"type": @"describe", @"protocol": @(PhoProtocol), @"power": @NO, @"modules": @[
            @{@"id": @"light", @"title": @"灯", @"symbol": @"lightbulb.fill", @"action": @"light"}]});
        [self state];
        __weak PhotonBuiltInCore *weak = self;
        _timer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) { (void)timer; [weak state]; }];
    } else if ([type isEqualToString:@"set"]) {
        const BOOL known = [message[@"control"] isEqual:@"light"];
        if (known) _light = [message[@"value"] boolValue];
        _receive(@{@"type": @"result", @"id": message[@"id"], @"ok": @(known)});
        [self state];
    } else if ([type isEqualToString:@"bye"]) [_timer invalidate];
}
@end
