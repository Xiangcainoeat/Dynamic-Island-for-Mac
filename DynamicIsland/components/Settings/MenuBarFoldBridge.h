// Modified for Dynamic Island for Mac 1.3.6, 2026-12-28. See NOTICE.
// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once
#import <Foundation/Foundation.h>
#import <dlfcn.h>
NS_ASSUME_NONNULL_BEGIN

// macOS 27 removes oversized NSStatusItems. The direct-download build of
// Hidden Bar uses a short-lived MenuBarClientCore assertion instead.
// Resolve this optional interface only at user request. Never require it at
// launch, change OS preferences, or request an entitlement if macOS refuses.
@protocol AtollBarConfiguration
- (instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)items
                 allowedBundleIdentifiers:(NSArray<NSString *> *)identifiers;
@end
@protocol AtollBarSession
- (void)activateWithConfiguration:(id)configuration completionHandler:(void (^)(NSError * _Nullable))completion;
- (void)invalidate;
@end

static inline void AtollReleaseBar(id _Nullable session) {
    @try { [(id<AtollBarSession>)session invalidate]; } @catch (NSException *ignored) {}
}
static inline void AtollRequestBar(NSArray<NSString *> * _Nonnull keep, BOOL keepInput,
                                    void (^ _Nonnull result)(id _Nullable)) {
    static void *library;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        library = dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore",
                         RTLD_LAZY | RTLD_LOCAL);
    });
    Class config = NSClassFromString(@"MBAssessmentModeConfiguration");
    Class session = NSClassFromString(@"MBAssessmentModeAssertion");
    if (!library || ![config instancesRespondToSelector:@selector(initWithAllowedSystemItems:allowedBundleIdentifiers:)]
        || ![session instancesRespondToSelector:@selector(activateWithConfiguration:completionHandler:)]
        || ![session instancesRespondToSelector:@selector(invalidate)]) {
        result(nil);
        return;
    }
    @try {
        NSMutableArray *system = [NSMutableArray array];
        // macOS 27 lists the input menu as both a system item (keyboard,
        // raw value 4) and a bundle. Both must follow the same boundary.
        // Do not assume the system item mapping on a future major release.
        BOOL knownMapping = NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27;
        for (NSInteger n = 0; n < 64; ++n) {
            if (n == 4 && knownMapping && !keepInput) continue;
            [system addObject:@(n)];
        }
        id options = [(id<AtollBarConfiguration>)[config alloc] initWithAllowedSystemItems:system
                                                              allowedBundleIdentifiers:keep];
        id<AtollBarSession> token = [session new];
        if (!options || !token) { result(nil); return; }
        [token activateWithConfiguration:options completionHandler:^(NSError *error) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (error) AtollReleaseBar(token);
                result(error ? nil : token);
            });
        }];
    } @catch (NSException *ignored) { result(nil); }
}
NS_ASSUME_NONNULL_END
