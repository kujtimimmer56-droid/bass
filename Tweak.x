#import <AudioToolbox/AudioToolbox.h>
#import <AVFoundation/AVFoundation.h>
#import <substrate.h>
#import <math.h>

static float bandGains[16] = {0};

static OSStatus (*orig_AudioUnitSetParameter)(
    AudioUnit inUnit,
    AudioUnitParameterID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    AudioUnitParameterValue inValue,
    UInt32 inBufferOffsetInFrames
);

static void applyTrue808Profile(AudioUnit unit) {
    if (!unit) return;

    // 1. Remap Band 0 (stock 60Hz) -> 38Hz Low-Shelf for true 808 sub-bass without vocal mud
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_FilterType, kAudioUnitScope_Global, 0, kAUNBandEQFilterType_LowShelf, 0);
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_Frequency, kAudioUnitScope_Global, 0, 38.0f, 0);

    // 2. Remap Band 1 (stock 150Hz) -> 65Hz tight parametric punch (0.55 octave width)
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_FilterType, kAudioUnitScope_Global, 1, kAUNBandEQFilterType_Parametric, 0);
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_Frequency, kAudioUnitScope_Global, 1, 65.0f, 0);
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_Bandwidth, kAudioUnitScope_Global, 1, 0.55f, 0);

    // 3. Calculate highest positive boost and apply automatic negative pre-amp headroom
    float maxBoost = 0.0f;
    for (int i = 0; i < 16; i++) {
        if (bandGains[i] > maxBoost) {
            maxBoost = bandGains[i];
        }
    }

    // Subtract max boost + 1.5dB safety margin so bass peaks never hit 0dBFS limiter
    float preAmp = (maxBoost > 0.0f) ? -(maxBoost + 1.5f) : 0.0f;
    orig_AudioUnitSetParameter(unit, kAUNBandEQParam_GlobalGain, kAudioUnitScope_Global, 0, preAmp, 0);
}

static OSStatus hooked_AudioUnitSetParameter(
    AudioUnit inUnit,
    AudioUnitParameterID inID,
    AudioUnitScope inScope,
    AudioUnitElement inElement,
    AudioUnitParameterValue inValue,
    UInt32 inBufferOffsetInFrames
) {
    AudioComponentDescription desc = {0};
    AudioComponent comp = AudioComponentInstanceGetComponent(inUnit);
    if (comp) {
        AudioComponentGetDescription(comp, &desc);
    }

    if (desc.componentSubType == kAudioUnitSubType_NBandEQ) {
        if (inID >= kAUNBandEQParam_Gain && inID < kAUNBandEQParam_Gain + 16) {
            int bandIndex = inID - kAUNBandEQParam_Gain;
            bandGains[bandIndex] = inValue;

            OSStatus status = orig_AudioUnitSetParameter(inUnit, inID, inScope, inElement, inValue, inBufferOffsetInFrames);
            applyTrue808Profile(inUnit);
            return status;
        }

        if ((inID == kAUNBandEQParam_Frequency || inID == kAUNBandEQParam_FilterType) && (inElement == 0 || inElement == 1)) {
            applyTrue808Profile(inUnit);
            return noErr;
        }
    }

    return orig_AudioUnitSetParameter(inUnit, inID, inScope, inElement, inValue, inBufferOffsetInFrames);
}

// Force raw, un-limited audio output (bypasses iOS output limiter & speaker DSP)
%hook AVAudioSession

- (BOOL)setMode:(AVAudioSessionMode)mode error:(NSError **)outError {
    return %orig(AVAudioSessionModeMeasurement, outError);
}

- (BOOL)setCategory:(AVAudioSessionCategory)category mode:(AVAudioSessionMode)mode options:(AVAudioSessionCategoryOptions)options error:(NSError **)outError {
    return %orig(AVAudioSessionCategoryPlayback, AVAudioSessionModeMeasurement, 0, outError);
}

%end

%ctor {
    MSHookFunction((void *)AudioUnitSetParameter, (void *)hooked_AudioUnitSetParameter, (void **)&orig_AudioUnitSetParameter);
}
