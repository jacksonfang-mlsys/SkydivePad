#import "Bridge.h"
#import "sherpa_c_api.h"

// On-device speech: Silero VAD cuts the microphone stream into utterances, SenseVoice-Small (int8) transcribes each one.
// Same model pair MiniSkydive bundles; run here through sherpa-onnx's C API.
static const SherpaOnnxOfflineRecognizer *gRec = NULL;
static const SherpaOnnxVoiceActivityDetector *gVad = NULL;

@implementation SDSpeech

+ (BOOL)loadFromDirectory:(NSString *)dir language:(NSString *)lang {
    if (gRec && gVad) return YES;
    NSString *model = [dir stringByAppendingPathComponent:@"sense_voice.int8.onnx"];
    NSString *tokens = [dir stringByAppendingPathComponent:@"tokens.txt"];
    NSString *vad = [dir stringByAppendingPathComponent:@"silero_vad.onnx"];
    NSFileManager *fm = NSFileManager.defaultManager;
    if (![fm fileExistsAtPath:model] || ![fm fileExistsAtPath:tokens] || ![fm fileExistsAtPath:vad]) return NO;

    SherpaOnnxOfflineRecognizerConfig c; memset(&c, 0, sizeof(c));
    c.feat_config.sample_rate = 16000; c.feat_config.feature_dim = 80;
    c.model_config.sense_voice.model = model.UTF8String;
    c.model_config.sense_voice.language = lang.length ? lang.UTF8String : "auto";
    c.model_config.sense_voice.use_itn = 1;
    c.model_config.tokens = tokens.UTF8String;
    c.model_config.num_threads = 2; c.model_config.provider = "cpu"; c.model_config.debug = 0;
    c.decoding_method = "greedy_search";
    gRec = SherpaOnnxCreateOfflineRecognizer(&c);

    SherpaOnnxVadModelConfig v; memset(&v, 0, sizeof(v));
    v.silero_vad.model = vad.UTF8String; v.silero_vad.threshold = 0.5f;
    v.silero_vad.min_silence_duration = 0.6f; v.silero_vad.min_speech_duration = 0.25f;
    v.silero_vad.window_size = 512; v.silero_vad.max_speech_duration = 15.0f;
    v.sample_rate = 16000; v.num_threads = 1; v.provider = "cpu"; v.debug = 0;
    gVad = SherpaOnnxCreateVoiceActivityDetector(&v, 30.0f);
    return gRec && gVad;
}

+ (NSString *)transcribe:(const float *)samples count:(int)n {
    if (!gRec || n <= 0) return @"";
    const SherpaOnnxOfflineStream *s = SherpaOnnxCreateOfflineStream(gRec);
    SherpaOnnxAcceptWaveformOffline(s, 16000, samples, n);
    SherpaOnnxDecodeOfflineStream(gRec, s);
    const SherpaOnnxOfflineRecognizerResult *r = SherpaOnnxGetOfflineStreamResult(s);
    NSString *t = r && r->text ? [NSString stringWithUTF8String:r->text] : @"";
    if (r) SherpaOnnxDestroyOfflineRecognizerResult(r);
    SherpaOnnxDestroyOfflineStream(s);
    return t ?: @"";
}

+ (NSArray<NSString *> *)feed:(const float *)samples count:(int)n speaking:(BOOL *)speaking {
    NSMutableArray *out = [NSMutableArray array];
    if (!gVad) return out;
    SherpaOnnxVoiceActivityDetectorAcceptWaveform(gVad, samples, n);
    if (speaking) *speaking = SherpaOnnxVoiceActivityDetectorDetected(gVad) != 0;
    while (!SherpaOnnxVoiceActivityDetectorEmpty(gVad)) {
        const SherpaOnnxSpeechSegment *seg = SherpaOnnxVoiceActivityDetectorFront(gVad);
        SherpaOnnxVoiceActivityDetectorPop(gVad);
        if (seg) { NSString *t = [self transcribe:seg->samples count:seg->n]; if (t.length) [out addObject:t]; SherpaOnnxDestroySpeechSegment(seg); }
    }
    return out;
}

+ (void)reset { if (gVad) SherpaOnnxVoiceActivityDetectorReset(gVad); }
@end
