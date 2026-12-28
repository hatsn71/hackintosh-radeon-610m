<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# simplehda-mic/ — the clicks in the built-in microphone

With [SimpleHDA](https://github.com/laobamac/SimpleHDA) 1.0.3 on an AMD audio controller (`1022:15e3`), the microphone clicks at every read, in every app: the AppleHDA inside SimpleHDA reads the last frames before the controller has written them. The fix stops 32 frames earlier, as Linux does. Cause and measurements: [`docs/porte-610m/AUDIO.md`](../../docs/porte-610m/AUDIO.md#clicks-in-the-microphone-the-last-frames-before-the-dma-position).

**Status:** works (2026-12-28, Lenovo V14 G4 AMN, ALC257, macOS 26.7.3, one boot): 9.2x the average before, 1.1x after. Not tested: after a sleep, the 16-bit input format.

| File | What it holds |
|---|---|
| `mic-clicks.c` | Listens for 8 s and prints how much the strongest place in a block stands out. Saves no sound. |
| [`../../installer/audio-alc257.sh`](../../installer/audio-alc257.sh) | Holds the patch (`MIC_PATCH`) and applies it: `mic` puts it in, `mic-undo` takes it out |

## Use

```bash
bash installer/audio-alc257.sh mic
```

Then restart. It makes a backup, asks for `YES`, and writes nothing if `SimpleHDA.kext` is not version 1.0.3. A replaced `SimpleHDA.kext` needs it again. To measure, before and after:

```bash
clang -O2 -o /tmp/mic-clicks third_party/simplehda-mic/mic-clicks.c -framework CoreAudio -framework CoreFoundation && /tmp/mic-clicks
```
