#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN
/// On-device automation engine. It loads Apple's UI-automation frameworks from the mounted
/// developer disk image and talks to testmanagerd from inside this app. All calls block;
/// call them off the main thread.
@interface SDEngine : NSObject
+ (NSString *)probe;                                   // filesystem / framework / class availability
+ (BOOL)loadFrameworks:(NSString *_Nullable *_Nullable)log;
+ (BOOL)startSession:(NSString *_Nullable *_Nullable)log;   // connect + enable automation mode
+ (BOOL)isReady;
+ (void)setDaemonSynth:(BOOL)v;
+ (void)setImplicitInterval:(double)v;
+ (BOOL)reauthorize:(NSString *_Nullable *_Nullable)log;
+ (nullable NSString *)elementsJSON:(NSString *_Nullable *_Nullable)log;
+ (nullable NSData *)screenshotPNG:(NSString *_Nullable *_Nullable)log;
+ (CGSize)screenPointSize;
+ (BOOL)tapX:(double)x y:(double)y error:(NSString *_Nullable *_Nullable)err;
+ (BOOL)doubleTapX:(double)x y:(double)y error:(NSString **)err;
+ (BOOL)holdX:(double)x y:(double)y seconds:(double)s error:(NSString **)err;
+ (BOOL)swipeFromX:(double)x1 y:(double)y1 toX:(double)x2 y:(double)y2 duration:(double)d error:(NSString *_Nullable *_Nullable)err NS_SWIFT_NAME(swipe(fromX:y:toX:y2:duration:error:));
+ (BOOL)typeText:(NSString *)text error:(NSString *_Nullable *_Nullable)err;
+ (BOOL)pressHome:(NSString *_Nullable *_Nullable)err;
+ (NSString *)installedApps;
+ (BOOL)launchApp:(NSString *)bundleID error:(NSString *_Nullable *_Nullable)err;
+ (BOOL)launchApp:(NSString *)bundleID method:(NSString *)method error:(NSString *_Nullable *_Nullable)err;
+ (NSString *)dumpClass:(NSString *)name;
@end
/// On-device speech recognition (Silero VAD + SenseVoice-Small through sherpa-onnx). 16 kHz mono float samples.
@interface SDSpeech : NSObject
+ (BOOL)loadFromDirectory:(NSString *)dir language:(NSString *)lang;
+ (NSString *)transcribe:(const float *)samples count:(int)n;
+ (NSArray<NSString *> *)feed:(const float *)samples count:(int)n speaking:(BOOL *_Nullable)speaking;
+ (void)reset;
@end

NS_ASSUME_NONNULL_END
