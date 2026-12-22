# Built-in audio (Realtek ALC257): layout, speaker dropout, microphone noise

Status 2026-12-22: cause of the three problems below found; the fix is prepared in
[`installer/audio-alc257.sh`](../../installer/audio-alc257.sh) and installed. Of the three only the "Headphones" entry is
confirmed so far, see [First boot with the fix](#first-boot-with-the-fix-2026-12-22-1732).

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
   Most likely cause: the codec's automatic EAPD (coefficient `0x10` bit 9), with which it switches the speaker amplifier
   off by itself. Linux clears that bit on the ALC257 (`alc_fill_eapd_coef`, "Change EAPD to verb control"), several
   ALC255/ALC256 layouts of AppleALC write `0x0020` there, and no ALC257 layout does. **Inferred**: the coefficient has not
   been read on this laptop yet; `audio-alc257.sh codec` does that.
   A second candidate is SimpleHDA 1.0.3 itself: its built-in AppleALC data gives interruptions on an ALC256 that go away
   with the real AppleALC next to it ([SimpleHDA issue 14](https://github.com/laobamac/SimpleHDA/issues/14), same binary).
2. **"Headphones" is listed with nothing plugged in.** Layout 100 gives the jack its own output device, which exists
   whether or not something is plugged in. It is not the Bluetooth headset. Choosing it sends the sound to the empty jack.
3. **The internal microphone is noisy.** Layouts 100 and 101 set the pin's boost to 3, the maximum (+30 dB). Linux limits
   it on the related IdeaPad Slim 3 15ABR8 (`17aa:3862`, `ALC269_FIXUP_LIMIT_INT_MIC_BOOST`: "boosts on level 2 and 3 are
   too noisy") and runs the V15 G4 AMN with 0 dB.

## The fix

`bash audio-alc257.sh install`, then a restart:

- **Layout 11** instead of 100. Speakers and jack share one output, so Headphones appears only while something is plugged
  in, and the jack keeps working. No microphone boost. Everything else in the two layouts is the same.
- **AppleALC 1.9.8** (official release, checksum checked) next to SimpleHDA, which then leaves the codec to it.
- **Coefficient `0x10` = `0x0020`** (verbs `02050010 02040020`), added to layout 11's boot and wake verbs in the
  `Info.plist` of that AppleALC. The wake verbs matter: the codec loses its registers in S3.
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
- Coefficient `0x36` is `0x7151`. Linux also clears its bit 13 on the ALC257, which this fix does not do. If the
  speakers still go silent, `0x36` = `0x5151` (verbs `02050036 02045151`) is the next thing to try.

## If the speakers still go silent

Run `bash audio-alc257.sh codec` once while there is sound and once in the silence, and compare the two files.
Something has to be playing both times: an idle codec sleeps (power 3, speaker muted, stream 0), which is normal.

| In the silence | Meaning |
|---|---|
| `amp` without `0x02` | the amplifier was switched off by a verb |
| `coef 0x10` with bit 9 (`0x0200`) set | the verb was not applied, or the codec lost it |
| `power` 3 on `0x01`, `0x02` or `0x14` | AppleHDA put the codec to sleep during playback |
| `stream` 0 | the converter lost its stream |
| nothing differs | the cause is after the codec |

Layout 101 was used until 2026-12-16 and had the same microphone noise (same boost).
