// On-device UI automation through Apple's XCTest automation stack, loaded at run time from
// the mounted developer disk image. Private-API selectors follow the class dumps published
// in WebDriverAgent (BSD-3-Clause, PrivateHeaders/XCTest). No code from other projects.
#import "Bridge.h"
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <objc/runtime.h>
#import <objc/message.h>

// ---- minimal declarations of the private classes we call ----
@protocol SDEventSynth <NSObject>
- (void)synthesizeEvent:(id)event completion:(void (^)(BOOL ok, NSError *error))completion;
@end
@protocol SDDaemonProxy <NSObject>
- (void)_XCT_enableAutomationModeWithReply:(void (^)(NSError *error))reply;
- (void)_XCT_synthesizeEvent:(id)event completion:(void (^)(NSError *error))completion;
- (void)_XCT_synthesizeEvent:(id)event implicitConfirmationInterval:(double)interval completion:(void (^)(NSError *error))completion;
- (void)_XCT_requestScreenshotOfScreenWithID:(unsigned int)sid withRect:(CGRect)rect uti:(NSString *)uti compressionQuality:(double)q withReply:(void (^)(NSData *data, NSError *error))reply;
- (void)_XCT_launchApplicationWithBundleID:(NSString *)bid arguments:(NSArray *)args environment:(NSDictionary *)env completion:(void (^)(BOOL ok, NSError *error))completion;
- (void)_XCT_sendString:(NSString *)s maximumFrequency:(unsigned long long)f completion:(void (^)(NSError *error))completion;
@end
@interface SDPrivSession : NSObject
+ (void)initiateSharedSessionWithCompletion:(void (^)(id session, NSError *error))completion;
+ (id)sharedSessionIfInitiated;
- (id<SDDaemonProxy>)daemonProxy;
@end
@interface SDPrivDevice : NSObject
+ (instancetype)sharedDevice;
- (BOOL)enableAutomationMode:(NSError **)error;
- (id<SDEventSynth>)eventSynthesizer;
- (void)pressButton:(long long)button;
- (id)mainScreen;
@end
@interface SDPrivScreen : NSObject
+ (instancetype)mainScreen;
- (id)screenshot;
- (CGRect)bounds;
- (double)scale;
@end
@interface SDPrivShot : NSObject
- (NSData *)PNGRepresentation;
@end
@interface SDPrivPath : NSObject
- (instancetype)initForTouchAtPoint:(CGPoint)p offset:(double)o;
- (instancetype)initForTextInput;
- (void)moveToPoint:(CGPoint)p atOffset:(double)o;
- (void)liftUpAtOffset:(double)o;
- (void)typeText:(NSString *)t atOffset:(double)o typingSpeed:(unsigned long long)s shouldRedact:(BOOL)r;
@end
@interface SDPrivRecord : NSObject
- (instancetype)initWithName:(NSString *)name interfaceOrientation:(long long)o;
- (instancetype)initWithName:(NSString *)name;
- (void)addPointerEventPath:(id)path;
@end

static id gSession = nil;
static BOOL gLoaded = NO, gReady = NO, gDaemonSynth = YES;
static double gImplicit = 0.15;
#define SET(p, v) do { if (p) *(p) = (v); } while (0)
#define WAIT(sem, secs) (dispatch_semaphore_wait((sem), dispatch_time(DISPATCH_TIME_NOW, (int64_t)((secs) * NSEC_PER_SEC))) == 0)

static Class C(NSString *n) { return NSClassFromString(n); }

@implementation SDEngine

+ (NSString *)probe {
    NSMutableString *o = [NSMutableString string];
    for (NSString *p in @[@"/System/Developer", @"/System/Developer/Library/PrivateFrameworks", @"/System/Developer/Library/Frameworks",
                          @"/System/Developer/usr/lib", @"/Developer/Library/PrivateFrameworks", @"/Developer/Library/Frameworks", @"/Developer/usr/lib"]) {
        NSError *e = nil;
        NSArray *a = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:p error:&e];
        [o appendFormat:@"ls %@ -> %@\n", p, a ? [a componentsJoinedByString:@", "] : e.localizedDescription];
    }
    return o;
}

+ (BOOL)loadFrameworks:(NSString **)log {
    if (gLoaded) return YES;
    NSMutableString *o = [NSMutableString string];
    NSArray *roots = @[@"/System/Developer", @"/Developer"];
    NSArray *rel = @[@"usr/lib/libXCTestSwiftSupport.dylib",
                     @"Library/PrivateFrameworks/XCTestSupport.framework/XCTestSupport",
                     @"Library/PrivateFrameworks/XCTAutomationSupport.framework/XCTAutomationSupport",
                     @"Library/PrivateFrameworks/XCTestCore.framework/XCTestCore",
                     @"Library/PrivateFrameworks/XCUIAutomation.framework/XCUIAutomation",
                     @"Library/Frameworks/XCUIAutomation.framework/XCUIAutomation",
                     @"Library/Frameworks/XCTest.framework/XCTest"];
    for (NSString *r in rel) {
        BOOL ok = NO; const char *err = "";
        for (NSString *root in roots) {
            NSString *p = [root stringByAppendingPathComponent:r];
            if (dlopen(p.UTF8String, RTLD_NOW | RTLD_GLOBAL)) { ok = YES; break; }
            err = dlerror() ?: "";
        }
        [o appendFormat:@"dlopen %@ -> %@\n", r.lastPathComponent, ok ? @"OK" : [NSString stringWithFormat:@"FAIL %.160s", err]];
    }
    for (NSString *c in @[@"XCTRunnerDaemonSession", @"XCUIDevice", @"XCUIScreen", @"XCPointerEventPath", @"XCSynthesizedEventRecord", @"XCAXClient_iOS", @"XCUIApplication"])
        [o appendFormat:@"class %@ -> %@\n", c, C(c) ? @"present" : @"missing"];
    gLoaded = C(@"XCTRunnerDaemonSession") && C(@"XCPointerEventPath") && C(@"XCSynthesizedEventRecord");
    SET(log, o);
    return gLoaded;
}

+ (BOOL)startSession:(NSString **)log {
    NSMutableString *o = [NSMutableString string];
    NSString *l = nil;
    if (![self loadFrameworks:&l]) { SET(log, [@"frameworks not loaded (developer disk image mounted?)\n" stringByAppendingString:l ?: @""]); return NO; }
    @try {
        Class S = C(@"XCTRunnerDaemonSession");
        gSession = [S sharedSessionIfInitiated];
        if (!gSession) {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0);
            __block id sess = nil; __block NSError *serr = nil;
            [S initiateSharedSessionWithCompletion:^(id session, NSError *error) { sess = session; serr = error; dispatch_semaphore_signal(sem); }];
            if (!WAIT(sem, 20)) { [o appendString:@"session: timed out after 20s\n"]; SET(log, o); return NO; }
            if (!sess) { [o appendFormat:@"session: FAILED %@\n", serr]; SET(log, o); return NO; }
            gSession = sess;
        }
        [o appendFormat:@"session: OK %@\n", gSession];
        NSError *aerr = nil; BOOL aok = NO;
        id dev = [C(@"XCUIDevice") sharedDevice];
        if ([dev respondsToSelector:@selector(enableAutomationMode:)]) {
            aok = [(SDPrivDevice *)dev enableAutomationMode:&aerr];
            [o appendFormat:@"enableAutomationMode: %@ %@\n", aok ? @"OK" : @"FAILED", aerr ?: @""];
        } else {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0); __block NSError *e2 = nil;
            [[(SDPrivSession *)gSession daemonProxy] _XCT_enableAutomationModeWithReply:^(NSError *error) { e2 = error; dispatch_semaphore_signal(sem); }];
            BOOL done = WAIT(sem, 120); aok = done && !e2;
            [o appendFormat:@"_XCT_enableAutomationMode: %@ %@\n", aok ? @"OK" : @"FAILED", e2 ?: (done ? @"" : @"timeout")];
        }
        gReady = aok;
    } @catch (NSException *ex) {
        [o appendFormat:@"exception: %@ %@\n", ex.name, ex.reason];
        gReady = NO;
    }
    SET(log, o);
    return gReady;
}

+ (BOOL)isReady { return gReady; }
+ (void)setDaemonSynth:(BOOL)v { gDaemonSynth = v; }
+ (void)setImplicitInterval:(double)v { gImplicit = v; }
+ (BOOL)reauthorize:(NSString **)log {
    NSError *e = nil; BOOL ok = NO;
    @try { ok = [(SDPrivDevice *)[C(@"XCUIDevice") sharedDevice] enableAutomationMode:&e]; } @catch (NSException *ex) { SET(log, ex.reason); return NO; }
    SET(log, ([NSString stringWithFormat:@"enableAutomationMode again: %@ %@", ok ? @"OK" : @"FAILED", e ?: @""]));
    return ok;
}

+ (CGSize)screenPointSize { return UIScreen.mainScreen.bounds.size; }

+ (NSData *)screenshotPNG:(NSString **)log {
    NSMutableString *o = [NSMutableString string];
    NSData *data = nil;
    @try {
        id screen = [C(@"XCUIScreen") mainScreen];
        id shot = [(SDPrivScreen *)screen screenshot];
        data = [(SDPrivShot *)shot PNGRepresentation];
        [o appendFormat:@"XCUIScreen.screenshot -> %lu bytes\n", (unsigned long)data.length];
    } @catch (NSException *ex) {
        [o appendFormat:@"XCUIScreen.screenshot exception: %@ %@\n", ex.name, ex.reason];
    }
    if (!data.length && gSession) {
        @try {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0); __block NSData *d = nil; __block NSError *e = nil;
            [[(SDPrivSession *)gSession daemonProxy] _XCT_requestScreenshotOfScreenWithID:1 withRect:CGRectNull uti:@"public.png" compressionQuality:1.0
                                                                            withReply:^(NSData *dd, NSError *ee) { d = dd; e = ee; dispatch_semaphore_signal(sem); }];
            WAIT(sem, 15); data = d;
            [o appendFormat:@"_XCT_requestScreenshotOfScreenWithID -> %lu bytes %@\n", (unsigned long)d.length, e ?: @""];
        } @catch (NSException *ex) {
            [o appendFormat:@"daemon screenshot exception: %@ %@\n", ex.name, ex.reason];
        }
    }
    SET(log, o);
    return data;
}

+ (BOOL)synthesize:(id)record error:(NSString **)err {
    @try {
        dispatch_semaphore_t sem = dispatch_semaphore_create(0); __block BOOL ok = NO; __block NSError *e = nil;
        id synth = [(SDPrivDevice *)[C(@"XCUIDevice") sharedDevice] eventSynthesizer];
        id<SDDaemonProxy> proxy = [(SDPrivSession *)gSession daemonProxy];
        if (gDaemonSynth && gImplicit >= 0) {
            // Without an explicit interval the daemon waits ~5 s before confirming a touch.
            [proxy _XCT_synthesizeEvent:record implicitConfirmationInterval:gImplicit completion:^(NSError *error) { ok = !error; e = error; dispatch_semaphore_signal(sem); }];
        } else if (synth && !gDaemonSynth) {
            [synth synthesizeEvent:record completion:^(BOOL r, NSError *error) { ok = r && !error; e = error; dispatch_semaphore_signal(sem); }];
        } else {
            [proxy _XCT_synthesizeEvent:record completion:^(NSError *error) { ok = !error; e = error; dispatch_semaphore_signal(sem); }];
        }
        if (!WAIT(sem, 30)) { SET(err, @"synthesize timed out"); return NO; }
        if (!ok) SET(err, e.description ?: @"synthesize failed");
        return ok;
    } @catch (NSException *ex) {
        SET(err, ([NSString stringWithFormat:@"exception %@ %@", ex.name, ex.reason]));
        return NO;
    }
}

+ (id)recordNamed:(NSString *)name {
    __block long long orient = 1;
    void (^get)(void) = ^{
        UIWindowScene *sc = (UIWindowScene *)UIApplication.sharedApplication.connectedScenes.anyObject;
        if ([sc isKindOfClass:UIWindowScene.class]) orient = sc.interfaceOrientation ?: 1;
    };
    if (NSThread.isMainThread) get(); else dispatch_sync(dispatch_get_main_queue(), get);
    return [[C(@"XCSynthesizedEventRecord") alloc] initWithName:name interfaceOrientation:orient];
}

+ (BOOL)tapX:(double)x y:(double)y error:(NSString **)err {
    SDPrivPath *p = [[C(@"XCPointerEventPath") alloc] initForTouchAtPoint:CGPointMake(x, y) offset:0];
    [p liftUpAtOffset:0.08];
    SDPrivRecord *r = [self recordNamed:@"tap"];
    [r addPointerEventPath:p];
    return [self synthesize:r error:err];
}

+ (BOOL)doubleTapX:(double)x y:(double)y error:(NSString **)err {
    SDPrivRecord *r = [self recordNamed:@"double tap"];
    SDPrivPath *a = [[C(@"XCPointerEventPath") alloc] initForTouchAtPoint:CGPointMake(x, y) offset:0];
    [a liftUpAtOffset:0.06];
    SDPrivPath *b = [[C(@"XCPointerEventPath") alloc] initForTouchAtPoint:CGPointMake(x, y) offset:0.16];
    [b liftUpAtOffset:0.22];
    [r addPointerEventPath:a]; [r addPointerEventPath:b];
    return [self synthesize:r error:err];
}

+ (BOOL)holdX:(double)x y:(double)y seconds:(double)s error:(NSString **)err {
    SDPrivPath *p = [[C(@"XCPointerEventPath") alloc] initForTouchAtPoint:CGPointMake(x, y) offset:0];
    [p liftUpAtOffset:s];
    SDPrivRecord *r = [self recordNamed:@"hold"];
    [r addPointerEventPath:p];
    return [self synthesize:r error:err];
}

+ (BOOL)swipeFromX:(double)x1 y:(double)y1 toX:(double)x2 y:(double)y2 duration:(double)d error:(NSString **)err {
    SDPrivPath *p = [[C(@"XCPointerEventPath") alloc] initForTouchAtPoint:CGPointMake(x1, y1) offset:0];
    int n = 12;
    for (int i = 1; i <= n; i++) {
        double t = (double)i / n;
        [p moveToPoint:CGPointMake(x1 + (x2 - x1) * t, y1 + (y2 - y1) * t) atOffset:0.05 + d * t];
    }
    [p liftUpAtOffset:0.05 + d + 0.05];
    SDPrivRecord *r = [self recordNamed:@"swipe"];
    [r addPointerEventPath:p];
    return [self synthesize:r error:err];
}

+ (BOOL)typeText:(NSString *)text error:(NSString **)err {
    SDPrivPath *p = [[C(@"XCPointerEventPath") alloc] initForTextInput];
    [p typeText:text atOffset:0 typingSpeed:60 shouldRedact:NO];
    SDPrivRecord *r = [self recordNamed:@"type"];
    [r addPointerEventPath:p];
    return [self synthesize:r error:err];
}

+ (BOOL)pressHome:(NSString **)err {
    // -pressButton: blocks ~5 s waiting for the system to settle; the press itself lands at once.
    dispatch_semaphore_t sem = dispatch_semaphore_create(0); __block NSString *ex1 = nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        @try { [(SDPrivDevice *)[C(@"XCUIDevice") sharedDevice] pressButton:1]; }
        @catch (NSException *ex) { ex1 = [NSString stringWithFormat:@"exception %@ %@", ex.name, ex.reason]; }
        dispatch_semaphore_signal(sem);
    });
    WAIT(sem, 1.2);
    if (ex1) { SET(err, ex1); return NO; }
    return YES;
}

+ (BOOL)launchApp:(NSString *)bundleID error:(NSString **)err {
    @try {
        dispatch_semaphore_t sem = dispatch_semaphore_create(0); __block BOOL ok = NO; __block NSError *e = nil;
        [[(SDPrivSession *)gSession daemonProxy] _XCT_launchApplicationWithBundleID:bundleID arguments:@[] environment:@{}
                                                                     completion:^(BOOL r, NSError *error) { ok = r && !error; e = error; dispatch_semaphore_signal(sem); }];
        if (!WAIT(sem, 20)) { SET(err, @"launch timed out"); return NO; }
        if (!ok) SET(err, e.description ?: @"launch failed");
        return ok;
    } @catch (NSException *ex) { SET(err, ([NSString stringWithFormat:@"exception %@ %@", ex.name, ex.reason])); return NO; }
}

/// Installed apps as "bundle id\tname" lines, if the system lets this process list them.
+ (NSString *)installedApps {
    NSMutableArray *out = [NSMutableArray array];
    @try {
        id ws = [NSClassFromString(@"LSApplicationWorkspace") performSelector:NSSelectorFromString(@"defaultWorkspace")];
        SEL s = NSSelectorFromString(@"allInstalledApplications");
        if (![ws respondsToSelector:s]) s = NSSelectorFromString(@"allApplications");
        if (![ws respondsToSelector:s]) return @"";
        NSArray *apps = [ws performSelector:s];
        for (id p in apps) {
            NSString *bid = [p valueForKey:@"applicationIdentifier"]; NSString *name = nil;
            @try { name = [p valueForKey:@"localizedName"]; } @catch (id e) {}
            if (bid.length && name.length) [out addObject:[NSString stringWithFormat:@"%@\t%@", bid, name]];
        }
    } @catch (id e) {}
    return [out componentsJoinedByString:@"\n"];
}

+ (BOOL)launchApp:(NSString *)bundleID method:(NSString *)method error:(NSString **)err {
    @try {
        if ([method isEqualToString:@"xcuiapp"]) {
            id app = [[C(@"XCUIApplication") alloc] performSelector:NSSelectorFromString(@"initWithBundleIdentifier:") withObject:bundleID];
            [app performSelector:NSSelectorFromString(@"activate")];
            return YES;
        }
        if ([method isEqualToString:@"ls"]) {
            id ws = [C(@"LSApplicationWorkspace") performSelector:NSSelectorFromString(@"defaultWorkspace")];
            BOOL (*send)(id, SEL, id) = (BOOL (*)(id, SEL, id))objc_msgSend;
            BOOL ok = send(ws, NSSelectorFromString(@"openApplicationWithBundleID:"), bundleID);
            if (!ok) SET(err, @"LSApplicationWorkspace returned NO");
            return ok;
        }
        if ([method isEqualToString:@"session"]) {
            dispatch_semaphore_t sem = dispatch_semaphore_create(0); __block BOOL ok = NO; __block NSError *e = nil;
            void (*send)(id, SEL, id, id, id, id, id) = (void (*)(id, SEL, id, id, id, id, id))objc_msgSend;
            send(gSession, NSSelectorFromString(@"launchApplicationWithPath:bundleID:arguments:environment:completion:"), nil, bundleID, @[], @{},
                 ^(BOOL r, NSError *error) { ok = r && !error; e = error; dispatch_semaphore_signal(sem); });
            if (!WAIT(sem, 10)) { SET(err, @"session launch timed out"); return NO; }
            if (!ok) SET(err, e.description ?: @"failed");
            return ok;
        }
        return [self launchApp:bundleID error:err];
    } @catch (NSException *ex) { SET(err, ([NSString stringWithFormat:@"exception %@ %@", ex.name, ex.reason])); return NO; }
}

/// Accessibility elements of the app in front, as JSON: [{"t":type,"l":label,"v":value,"x":,"y":,"w":,"h":,"e":enabled,"s":selected}]
/// Uses XCUIApplication snapshots (public XCUIElementSnapshot.dictionaryRepresentation) on the frontmost process.
+ (NSString *)elementsJSON:(NSString **)log {
    NSMutableString *o = [NSMutableString string];
    NSMutableArray *out = [NSMutableArray array];
    @try {
        id dev = [C(@"XCUIDevice") performSelector:@selector(sharedDevice)];
        id ax = nil;
        if ([dev respondsToSelector:NSSelectorFromString(@"accessibilityInterface")]) ax = [dev performSelector:NSSelectorFromString(@"accessibilityInterface")];
        if (![ax respondsToSelector:NSSelectorFromString(@"activeApplications")]) ax = [C(@"XCAXClient_iOS") performSelector:NSSelectorFromString(@"sharedClient")];
        NSArray *apps = [ax performSelector:NSSelectorFromString(@"activeApplications")];
        [o appendFormat:@"active apps: %lu\n", (unsigned long)apps.count];
        int mine = NSProcessInfo.processInfo.processIdentifier;
        for (id el in apps) {
            int pid = [[el valueForKey:@"processIdentifier"] intValue];
            if (pid == mine || pid <= 0) continue;
            NSError *__autoreleasing e = nil;
            id params = [ax respondsToSelector:NSSelectorFromString(@"defaultParameters")] ? [ax performSelector:NSSelectorFromString(@"defaultParameters")] : @{};
            NSArray *attrs = nil;
            Class S = C(@"XCElementSnapshot");
            SEL ks = NSSelectorFromString(@"sanitizedElementSnapshotHierarchyAttributesForAttributes:isMacOS:");
            if ([S respondsToSelector:ks]) attrs = ((id (*)(id, SEL, id, BOOL))objc_msgSend)(S, ks, nil, NO);
            id res = ((id (*)(id, SEL, id, id, id, NSError *__autoreleasing *))objc_msgSend)(ax, NSSelectorFromString(@"requestSnapshotForElement:attributes:parameters:error:"), el, attrs, params, &e);
            id snap = nil;
            @try { snap = [res valueForKey:@"_rootElementSnapshot"]; } @catch (NSException *x) { snap = res; }
            if (!snap) snap = res;
            [o appendFormat:@"pid %d attrs %lu snapshot %@ %@\n", pid, (unsigned long)attrs.count, NSStringFromClass([snap class]), e.localizedDescription ?: @""];
            if (!snap) continue;
            CGRect rootFrame = CGRectZero; @try { rootFrame = [[snap valueForKey:@"frame"] CGRectValue]; } @catch (NSException *x) {}
            NSMutableArray *stack = [NSMutableArray arrayWithObject:snap];
            while (stack.count) {
                id d = stack.lastObject; [stack removeLastObject];
                for (id c in ([d valueForKey:@"children"] ?: @[])) [stack addObject:c];
                CGRect f = [[d valueForKey:@"frame"] CGRectValue];
                if (f.size.width <= 0 || f.size.height <= 0) continue;
                NSString *label = [d valueForKey:@"label"] ?: @""; if (!label.length) label = [d valueForKey:@"title"] ?: @""; if (!label.length) label = [d valueForKey:@"placeholderValue"] ?: @"";
                [out addObject:@{@"t": [d valueForKey:@"elementType"] ?: @0, @"l": label, @"id": [d valueForKey:@"identifier"] ?: @"", @"v": [NSString stringWithFormat:@"%@", [d valueForKey:@"value"] ?: @""],
                                 @"x": @(lround(f.origin.x)), @"y": @(lround(f.origin.y)), @"w": @(lround(f.size.width)), @"h": @(lround(f.size.height)),
                                 @"p": @(pid), @"f": ({ id fv = nil; @try { fv = [d valueForKey:@"hasKeyboardFocus"]; } @catch (NSException *x) {} fv ?: @NO; }), @"e": [d valueForKey:@"enabled"] ?: @YES, @"s": [d valueForKey:@"selected"] ?: @NO}];
            }
        }
    } @catch (NSException *ex) {
        [o appendFormat:@"exception %@ %@\n", ex.name, ex.reason];
    }
    SET(log, o);
    NSData *j = [NSJSONSerialization dataWithJSONObject:out options:0 error:nil];
    return [[NSString alloc] initWithData:j encoding:NSUTF8StringEncoding];
}

+ (NSString *)dumpClass:(NSString *)name {
    Class c = C(name); if (!c) return [name stringByAppendingString:@": missing\n"];
    NSMutableString *o = [NSMutableString stringWithFormat:@"== %@\n", name];
    for (int pass = 0; pass < 2; pass++) {
        unsigned int n = 0; Method *m = class_copyMethodList(pass ? c : object_getClass(c), &n);
        for (unsigned int i = 0; i < n; i++) [o appendFormat:@"%c %s\n", pass ? '-' : '+', sel_getName(method_getName(m[i]))];
        free(m);
    }
    return o;
}
@end
