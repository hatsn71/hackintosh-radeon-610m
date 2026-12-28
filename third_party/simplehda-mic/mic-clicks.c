// SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia
// Clicks in the built-in microphone (docs/porte-610m/AUDIO.md). Listens for 8 s and prints numbers only; nothing is saved.
//   clang -O2 -o /tmp/mic-clicks third_party/simplehda-mic/mic-clicks.c -framework CoreAudio -framework CoreFoundation && /tmp/mic-clicks
// Without the patch of audio-alc257.sh mic, one place in every block stands out (7 to 10x the average); with it, none (below 3x).
#include <CoreAudio/CoreAudio.h>
#include <math.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

#define BLOCK 500
#define MAXN (44100 * 10)
static float buf[MAXN], srt[MAXN];
static volatile int n;

static OSStatus input(AudioObjectID d, const AudioTimeStamp *now, const AudioBufferList *in, const AudioTimeStamp *t,
                      AudioBufferList *out, const AudioTimeStamp *ot, void *ctx) {
    int ch = in->mBuffers[0].mNumberChannels, frames = in->mBuffers[0].mDataByteSize / 4 / ch;
    const float *p = in->mBuffers[0].mData;
    for (int i = 0; i < frames && n < MAXN; i++) buf[n++] = p[i * ch];
    return 0;
}
static int cmp(const void *a, const void *b) { float x = *(float *)a, y = *(float *)b; return (x > y) - (x < y); }

int main(void) {
    AudioObjectPropertyAddress a = {kAudioHardwarePropertyDevices, kAudioObjectPropertyScopeGlobal, 0};
    AudioObjectID ids[64], mic = 0;
    UInt32 size = sizeof ids;
    AudioObjectGetPropertyData(kAudioObjectSystemObject, &a, 0, NULL, &size, ids);
    a.mSelector = kAudioObjectPropertyName;
    for (UInt32 i = 0; i < size / sizeof *ids; i++) {
        CFStringRef name = NULL;
        UInt32 s = sizeof name;
        if (AudioObjectGetPropertyData(ids[i], &a, 0, NULL, &s, &name) || !name) continue;
        if (CFEqual(name, CFSTR("Built-in Microphone"))) mic = ids[i];
        CFRelease(name);
    }
    if (!mic) { puts("no Built-in Microphone"); return 1; }
    UInt32 block = BLOCK;
    a.mSelector = kAudioDevicePropertyBufferFrameSize;
    AudioObjectSetPropertyData(mic, &a, 0, NULL, sizeof block, &block);
    AudioDeviceIOProcID proc;
    if (AudioDeviceCreateIOProcID(mic, input, NULL, &proc) || AudioDeviceStart(mic, proc)) { puts("cannot open the microphone"); return 1; }
    sleep(8);
    AudioDeviceStop(mic, proc);

    // Second difference, relative to its median, added up by place in the block: a click at each read piles up in one place.
    int first = 22000, m = 0, peak = 0;
    double sum[BLOCK] = {0}, avg = 0;
    if (n < 4 * 44100) { puts("too little sound received"); return 1; }
    for (int i = first; i < n; i++) srt[m++] = fabsf(buf[i] - 2 * buf[i - 1] + buf[i - 2]);
    qsort(srt, m, sizeof *srt, cmp);
    float med = srt[m / 2];
    if (med == 0) { puts("only silence: allow the microphone for this terminal in Privacy & Security"); return 1; }
    for (int i = first; i < n; i++) sum[i % BLOCK] += fmin(fabsf(buf[i] - 2 * buf[i - 1] + buf[i - 2]) / med, 30);
    for (int k = 0; k < BLOCK; k++) { avg += sum[k] / BLOCK; if (sum[k] > sum[peak]) peak = k; }
    double x = sum[peak] / avg;
    printf("strongest place in the block: %.1fx the average, at frame %d -> %s\n", x, peak, x < 3 ? "no clicks" : "CLICKS");
    return x >= 3;
}
