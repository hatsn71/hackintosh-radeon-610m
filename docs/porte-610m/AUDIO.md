# Built-in audio (Realtek ALC257): layout, speaker dropout, microphone noise

Status 2026-12-22: cause of the three problems below found; the fix is prepared in
[`installer/audio-alc257.sh`](../../installer/audio-alc257.sh) and installed. Of the three only the "Headphones" entry is
confirmed so far. The first version did not cure the dropout. The second (`AFGLowPowerState` 0) **lost the internal
microphone** (2026-12-23), see [below](#second-version-afglowpowerstate-0-wrong). The third uses 1
and brought it back (booted 2026-12-23 10:43); the dropout after a wake is **not tested yet**.

## Hardware and drivers

| | |
|---|---|
| Codec | Realtek ALC257 `10ec:0257`, revision `100001`, on the Ryzen HD Audio controller `1022:15e3`, subsystem `17aa:3863` |
| Pins | speakers `0x14`, headphone jack `0x21`, headset microphone `0x19`, internal microphone `0x12` |
| Jack | one 3.5 mm headphone / microphone combo jack (Lenovo PSREF, V14 G4 AMN) |
| Driver | [SimpleHDA](https://github.com/laobamac/SimpleHDA) 1.0.3: macOS 26 has no AppleHDA, SimpleHDA brings it back and carries AppleALC's layouts |

The pins are those Linux finds on the V15 G4 AMN, whose controller has the same subsystem id
([probe](https://linux-hardware.org/?probe=f17a1eb208)), and agree with every ALC257 layout of AppleALC. HDMI audio is
another device and does not work.

## What was wrong (layout 100, `shdaid=100`)

1. **The speakers go silent after a while.** macOS' side keeps running: at 17:13:32 to 17:15:52 on 2026-12-22 `coreaudiod`
   played 6173696 frames to the speaker engine without an error, and there was no sound. Choosing Headphones and then the
   speakers again brings it back (three times that day, confirmed by the user), because that programs the pin and its
   amplifier again. So the codec's output stage is what stops.
   Cause: AppleHDA puts the whole codec to sleep while a stream is running, see
   [The dropout](#the-dropout-the-codec-is-put-to-sleep-while-it-plays). The first guess, the automatic EAPD (coefficient
   `0x10` bit 9), was wrong: the sound went away with that bit cleared and the amplifier on.
2. **"Headphones" is listed with nothing plugged in.** Layout 100 gives the jack its own output device, which exists
   whether or not something is plugged in. It is not the Bluetooth headset. Choosing it sends the sound to the empty jack.
3. **The internal microphone is noisy.** Layouts 100 and 101 set the pin's boost to 3, the maximum (+30 dB). Linux limits
   it on the related IdeaPad Slim 3 15ABR8 (`17aa:3862`, `ALC269_FIXUP_LIMIT_INT_MIC_BOOST`: "boosts on level 2 and 3 are
   too noisy") and runs the V15 G4 AMN with 0 dB.

## The dropout: the codec is put to sleep while it plays

Read on 2026-12-22 at 19:25, music running, no sound, after two sleeps (awake again at 19:22:45):

| | with sound (18:38) | in the silence (19:25) |
|---|---|---|
| codec (AFG `0x01`) power | `0x000`, D0 | `0x233`, **D3** |
| DAC `0x02`, speaker `0x14` power | `0x00` | `0x30`: D0 asked for, D3 actual |
| stream, volume, pin, amplifier, mute, coefficients | | the same |

- macOS' side was up: engine running, `IOAudioPowerState` 2 (active).
- `AppleHDAFunctionGroup::setPowerState` counts users, and at zero sends the codec to `AFGLowPowerState`, 3 in
  AppleALC's layouts. An engine's path is powered down 30 s after the engine stops (`0x7530` ms in `AppleHDADriver`).
- The microphone stopped at 19:23:21.3 with the music still running. 30 s later is 19:23:51.3; the user
  reported the silence as following a volume change, and the first one is from 19:23:51.8. The moment the codec went to
  D3 was not logged, only that it was there at 19:25:11. The earlier dropouts fit too: each choice of Headphones and back stopped an engine.
- It does not recover by pausing: the driver is still "active", so nothing powers the codec up again. After the driver went
  idle (a few minutes without sound) a new stream was fine.
- Checked with a silent file: writing D3 to the codec gives exactly the values of the silence, writing D0 the good ones.

**Inferred**, not traced: that the count is one too low after a wake. The log shows the power-up being completed twice then
(19:22:46.325 and 19:22:47.213), and before the first sleep of a boot no dropout was seen.

To bring the sound back without a restart: `~/Radeon610M-kexts/AppleALC-1.9.8/alc-verb 0x01 0x705 0`

## The fix

`bash audio-alc257.sh install`, then a restart:

- **Layout 11** instead of 100. Speakers and jack share one output, so Headphones appears only while something is plugged
  in, and the jack keeps working. No microphone boost. Everything else in the two layouts is the same.
- **AppleALC 1.9.8** (official release, checksum checked) next to SimpleHDA, which then leaves the codec to it.
- **`AFGLowPowerState` 1** (D1) instead of 3, in layout 11's entry in that AppleALC's `Info.plist`. Every power-down of the
  codec in AppleHDA takes this value; AppleHDA itself uses 1 for the ALC262 and ALC885. Whether the speakers still play
  in D1, which is what would cure the dropout, is **not known**: the DAC follows the codec to D1. The effect on the
  battery has not been measured.
- **Coefficient `0x10` = `0x0020`** (verbs `02050010 02040020`), added to layout 11's boot and wake verbs in the
  same `Info.plist`: automatic EAPD off, as Linux does. Not the cause of the dropout, kept as a precaution. The wake verbs matter: the codec loses its registers in S3.
- `alcverbs=1`, so that `audio-alc257.sh codec` can read the codec.

The microphone is quieter without the boost: raise the input volume in System Settings > Sound > Input.

`bash audio-alc257.sh undo` takes AppleALC out again and puts the earlier audio boot-args back; the rest of
`config.plist` stays as it is then.

## First boot with the fix (2026-12-22, 17:32)

- AppleALC 1.9.8 and SimpleHDA 1.0.3 load together, no boot problem.
- **"Headphones" is gone**: one Built-in Output, source Internal Speakers, and it is the default output.
- Read while nothing played: coefficient `0x10` is `0x0020` (bit 9 clear), microphone boost 0. The value from before the
  fix was never read, so this shows the setting, not that it was the cause.
- The speaker engine ran from 17:35:53 to 17:53:04 without an error. That alone proves nothing, the old dropouts had no
  error either. Not confirmed yet: sound to the ear for that long, sound after a sleep, microphone noise, the jack.
- Reference while music plays on the speakers (18:38, engine running): power 0 on `0x01`, `0x02` and `0x14`, stream
  `0x10`, volume `0x57`, speaker output `0x40`, amp `0x02`, not muted, coefficient `0x10` = `0x0020`. This is what a
  reading taken in the silence has to be compared with.
- The DAC's volume always reads `0x57`, whatever the slider says (63 % and 58 % tried while it played): macOS sets the
  volume before the codec. It says nothing about a dropout.
- Coefficient `0x36` is `0x7151`. Linux also clears its bit 13 on the ALC257; nothing here points at it, so it is left alone.

## Second version: `AFGLowPowerState` 0, wrong

Installed 2026-12-22, booted 19:34:29. Reported on 2026-12-23: the internal microphone cannot be used.

- **The internal microphone's input does not exist.** The first version made two inputs in each boot, `imic` (path 0) and
  `line` (the jack, path 1). The second makes only `line`, "Built-in Line Input", in every boot looked at. The jack is
  empty, so that input is silent: `coreaudiod` measured -120 dB. Between the two versions only this value changed.
- **The speaker pin can stay in D3.** Read at 10:31 with an engine running: pin `0x14` `0x33` (D3), DAC `0x02` `0x00` (D0).
  To bring the sound back without a restart: `~/Radeon610M-kexts/AppleALC-1.9.8/alc-verb 0x14 0x705 0`
- **Cause, from AppleHDA's code**: `AppleHDANode::setPowerState` returns an error (`0xE00002EB`) when a node is already in the
  state asked for. With 0, the power-down at the last user is D0 to D0, always that error, and
  `AppleHDAPath::setPowerState` stops there: the pin is off, the rest is on, and the path still counts as on, so the next
  start does not power the pin up. An input engine whose `init` fails is dropped without a message
  (`createAudioInputEngine`). **Inferred**, not traced: that this error is what fails `init`; it is not in the log.

## Third version: `AFGLowPowerState` 1

D0 to D1 is a real change, so that error cannot occur. Tried by hand with a silent file: the codec and the DAC go to D1 and
come back, stream, pin and amplifier unchanged.

Booted 2026-12-23 10:43:15: **"Built-in Microphone" (`imic`, path 0) is there again** next to the jack's line input, and at
10:44:55 `coreaudiod` measured -42 dB (peak -5 dB) on a built-in input, against -120 dB before. That fits the cause given
above. Idle, the codec is in D1 and the pins in D3, as intended. Still to be tested: the dropout case (a wake, music on the
speakers, the microphone used and closed, 40 s), and how the microphone sounds without the boost.

## Clicks in the microphone: the last frames before the DMA position

Found 2026-12-28. The noise that stayed without the boost is a click at every read of the microphone, in every app (100 a
second in Chrome, which reads 441 frames at a time). Measured with CoreAudio directly:

- The clicks follow the block size of the program that reads (441, 512, 2048), not the speakers, the CPU load or the
  sample rate, and one program's reads put clicks into another program's recording.
- With a voice-processing client open, AppleHDA leaves its own filters out and the samples are the codec's 24-bit
  numbers. The damage is then one to a few samples just before the hardware position, and in 204 reads out of 264 a sample
  there is bit for bit the one from 6144 frames (one lap of the ring) earlier: old data, read before the new was in memory.
- Layout 11's noise reduction and equalizer, both made for a Mac's microphone, turn each into an audible click.

**Cause:** at every read `AppleHDAEngine::convertInputSamples_StereoToStereo_32` converts the ring up to the position the
controller reports and never looks at those frames again. This controller reports frames that are not in memory yet. Linux
corrects the capture position of `1022:15e3` by 32 frames for this (`azx_get_pos_fifo`, `AMD_FIFO_SIZE`).

**Fix:** `bash audio-alc257.sh mic`, then a restart. It changes the AppleHDA inside `SimpleHDA.kext` 1.0.3 so that both
conversion functions (24 and 16 bit) stop 32 frames earlier; programs read 93 frames behind the position, so nothing is
delayed. `mic-undo` takes it out. A new SimpleHDA.kext needs it again; another version is refused.

[`third_party/simplehda-mic/mic-clicks.c`](../../third_party/simplehda-mic/mic-clicks.c) measures it: 9.2x the average before the patch. The patched code ran
outside the kernel for all 6144 positions. **Works**, booted 2026-12-28 22:50: 1.1x, twice. In recordings made in the browser,
the strongest place in each 10 ms went from 2.4 to 7.0x the average to 1.2 to 1.3x. Not tested yet: after a sleep.

## If the speakers still go silent

Run `bash audio-alc257.sh codec` once while there is sound and once in the silence, and compare the two files.
Something has to be playing both times: an idle codec sleeps (power 3, speaker muted, stream 0), which is normal.

| In the silence | Meaning |
|---|---|
| `amp` without `0x02` | the amplifier was switched off by a verb |
| codec power `0x233`, DAC and speaker `0x30` | the dropout above, `AFGLowPowerState` 3 in effect |
| codec power `0x11`, DAC `0x10` | the same dropout with `AFGLowPowerState` 1: D1 does not play either |
| only speaker `0x33` | the pin was not powered up, see the second version |
| `coef 0x10` with bit 9 (`0x0200`) set | the verb was not applied, or the codec lost it |
| `stream` 0 | the converter lost its stream |
| nothing differs | the cause is after the codec |

Layout 101 was used until 2026-12-16 and had the same microphone noise (same boost).
