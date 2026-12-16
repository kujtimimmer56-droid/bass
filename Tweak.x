#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <UIKit/UIKit.h>
#import <substrate.h>

static AudioUnit trackedEQUnit = NULL;
static BOOL showedToast = NO;

static OSStatus (*orig_AudioUnitSetParameter)(
    AudioUnit inUnit, AudioUnitParameterID inID, AudioUnitScope inScope,
    AudioUnitElement inElement, AudioUnitParameterValue inValue, UInt32 inBufferOffsetInFrames
);

static OSStatus (*orig_AudioUnitRender)(
    AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber,
    UInt32 inNumberFrames, AudioBufferList *ioData
);

static void enforceClean808(AudioUnit unit) {
    if (!unit || !orig_AudioUnitSetParameter) return;

    // Force Band 0 -> 38Hz LowShelf (deep 808 sub-bass)
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_FilterType, kAudioUnitScope_Global, 0, kAUNBandEQFilterType_LowShelf, 0);
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_Frequency, kAudioUnitScope_Global, 0, 38.0f, 0);

    // Force Band 1 -> 65Hz tight punch (0.55 octave width)
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_FilterType, kAudioUnitScope_Global, 1, kAUNBandEQFilterType_Parametric, 0);
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_Frequency, kAudioUnitScope_Global, 1, 65.0f, 0);
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_Bandwidth, kAudioUnitScope_Global, 1, 0.55f, 0);

    // Read actual slider gains directly from the AudioUnit so Vitrine/Spotify can't hide them
    float maxBoost = 0.0f;
    for (int i = 0; i < 16; i++) {
        AudioUnitParameterValue gi = 0.0f;
        if (AudioUnitGetParameter(unit, kAUNBandEQParam_Gain + i, kAudioUnitScope_Global, 0, &gi) == noErr) {
            if (gi > maxBoost) maxBoost = gi;
        }
    }

    // Apply automatic negative pre-amp headroom (+2.0dB margin) so 808s never clip or duck vocals
    float preAmp = (maxBoost > 0.0f) ? -(maxBoost + 2.0f) : 0.0f;
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_GlobalGain, kAudioUnitScope_Global, 0, preAmp, 0);
}

static OSStatus hooked_AudioUnitSetParameter(
    AudioUnit inUnit, AudioUnitParameterID inID, AudioUnitScope inScope,
    AudioUnitElement inElement, AudioUnitParameterValue inValue, UInt32 inBufferOffsetInFrames
) {
    AudioComponentDescription desc = {0};
    AudioComponent comp = AudioComponentInstanceGetComponent(inUnit);
    if (comp) AudioComponentGetDescription(comp, &desc);

    if (desc.componentSubType == kAudioUnitSubType_NBandEQ) {
        trackedEQUnit = inUnit;
        OSStatus status = orig_AudioUnitSetParameter(inUnit, inID, inScope, inElement, inValue, inBufferOffsetInFrames);
        enforceClean808(inUnit);
        return status;
    }
    return orig_AudioUnitSetParameter(inUnit, inID, inScope, inElement, inValue, inBufferOffsetInFrames);
}

static OSStatus hooked_AudioUnitRender(
    AudioUnit inUnit, AudioUnitRenderActionFlags *ioActionFlags,
    const AudioTimeStamp *inTimeStamp, UInt32 inOutputBusNumber,
    UInt32 inNumberFrames, AudioBufferList *ioData
) {
    if (trackedEQUnit && inUnit == trackedEQUnit) {
        enforceClean808(inUnit);
    } else if (!trackedEQUnit) {
        AudioComponentDescription desc = {0};
        AudioComponent comp = AudioComponentInstanceGetComponent(inUnit);
        if (comp) {
            AudioComponentGetDescription(comp, &desc);
            if (desc.componentSubType == kAudioUnitSubType_NBandEQ) {
                trackedEQUnit = inUnit;
                enforceClean808(inUnit);
            }
        }
    }
    return orig_AudioUnitRender(inUnit, ioActionFlags, inTimeStamp, inOutputBusNumber, inNumberFrames, ioData);
}

%hook AVAudioSession
- (BOOL)setMode:(AVAudioSessionMode)mode error:(NSError **)outError {
    return %orig(AVAudioSessionModeMeasurement, outError);
}
- (BOOL)setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode options:(AVAudioSessionCategoryOptions)options error:(NSError **)outError {
    return %orig(AVAudioSessionCategoryPlayback, AVAudioSessionModeMeasurement, 0, outError);
}
%end

%hook UIApplication
- (void)_sendWillEnterForegroundCallbacks {
    %orig;
    if (!showedToast) {
        showedToast = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            UIWindow *win = [UIApplication sharedApplication].windows.firstObject;
            if (win.rootViewController) {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Clean808 Loaded" message:@"38Hz LowShelf + Raw Measurement Mode Active" preferredStyle:UIAlertControllerStyleAlert];
                [win.rootViewController presentViewController:alert animated:YES completion:^{
                    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                        [alert dismissViewControllerAnimated:YES completion:nil];
                    });
                }];
            }
        });
    }
}
%end

%ctor {
    MSHookFunction((void *)AudioUnitSetParameter, (void *)hooked_AudioUnitSetParameter, (void **)&orig_AudioUnitSetParameter);
    MSHookFunction((void *)AudioUnitRender, (void *)hooked_AudioUnitRender, (void **)&orig_AudioUnitRender);
}
