# HDMI port (Radeon 610M, DCN 3.1.6): status and how to drive it

Status 2026-12-18: the kext lights the HDMI port at the monitor's preferred mode (single-link TMDS up to 165 MHz,
8 bpc), with a test pattern (DPG1 colour squares, `h`), **mirroring the eDP** (`M`: pipe 1 scans out the
panel's surface, flips and the hardware cursor follow) or **as a second display macOS extends the desktop onto**
(`X`: fb1 comes online with the monitor's EDID and mode, WindowServer composites it and the accelerator's flips
for fb1 go to HUBP1; windows and the cursor show there). Tested at 1920x1080 on both. Since 0125 plugging and
unplugging the monitor is handled by the kext; since 0126 fb1 has its own hardware cursor (also in macOS's Mirror
mode). Not yet: monitors of another width than the panel for `X`, audio.

## How it works

DCN 3.1.6's VBIOS has no ATOM tables for the encoder, transmitter or pixel clock: those exist only inside the
DMCUB firmware, so the PHY (PHY B, DIG1) is driven by VBIOS-type commands to the DMCUB, as Linux does.

- Step `L` has the PSP load Linux's DMCUB firmware over the GOP's (PSP LOAD_IP_FW, type 35), sets the windows
  (CW3 the clean VBIOS rebuilt from `ATY,bin_image`, CW4 mailbox, CW5/REGION5 trace, CW6 state, CW7) in the
  16 MB console reservation, keeps the GOP's REGION4, boot options `0x80`, and releases it.
- Step `h` programs pipe 1 (OTG1 timing from the EDID, OPP1/DPG1 pattern, DIG1 FE/BE, HDMI packets) and sends
  SET_PIXEL_CLOCK, DIGX_ENCODER_CONTROL STREAM_SETUP and DIG1_TRANSMITTER_CONTROL ENABLE; `0` disables it again.
- Step `X` (0119-0124) brings Apple's fb1 online as the HDMI display: one mode from the EDID's preferred timing,
  the EDID itself (`getDDCBlock`), its own screen at VRAM `+0x1800000` (`ATY,fb_offset`/`fb_size`, needed by the
  accelerator's screen reservation), a `'dci '` interrupt so IOFramebuffer probes it, and AGDC `0x711` (scaler
  capability) / `0x921` (link timing) answered for fb 1, without which IOPresentment has no device for it and
  CoreDisplay never sends a transaction ("No plane indices"). The accelerator's `'amtr'` flips for fb1 go to
  HUBP1.
- The kext's view of the carve-out is cached on the CPU side even with `kIOMapInhibitCache`, while the DMCUB
  reads and writes DRAM directly: every buffer shared with the DMCUB is `CLFLUSH`ed (`carveFlush`, patch 0115).
  Without that the firmware reads zeros for every command (trace `0x16`, type 0) and its replies never show up.
  See `DMCUB-FW-RE.md` and the CHANGELOG (0080-0116) for the whole path.

## Requirements

- Boot-arg `-rmbhdmiout` (`installer/features.sh on hdmiout`), stage 3 with the GOP framebuffer.
- The kext built with **Linux's DMCUB firmware `dcn_3_1_6_dmcub.bin` ucode_version `0x06001800`** (Fedora 45's
  `linux-firmware`; build with `FWSRC=<dir>`). With `0x06001900` the firmware hung after its PHY init in the
  runs before 0115 (not re-tested since). The build prints the version it embeds
  (`dmcub=dcn_3_1_6_dmcub.bin:0x6001800:...`).

## Use

Since patch 0125 nothing needs to be typed: once the desktop is up, plugging the monitor in brings it up as a
second display (`L` on the first plug, then `h` and `X`), unplugging takes it away (`0`). `sudo nvram
rmb-hdmi-auto=0` turns that off (takes effect at the next boot); the requests below still work, and a manual `0`
with the monitor in keeps it off until it is unplugged.

```
sudo nvram rmb-hdmi=L     # once per boot: Linux DMCUB firmware up (eDP stays on)
# plug the HDMI monitor in (or have it plugged in), wait a second
sudo nvram rmb-hdmi=h     # pipe 1 + PHY B on: colour squares on the monitor
sudo nvram rmb-hdmi=M     # after h: pipe 1 scans out the eDP's surface (HDMI mirrors the panel; patch 0117)
sudo nvram rmb-hdmi=X     # after h: fb1 becomes the HDMI display, macOS extends the desktop (0119-0124, same-width monitors)
sudo nvram rmb-hdmi=0     # off again (undoes M first); h works again afterwards
```

`rmb-hdmi=J` runs `L` and `h` back to back. Each new value of `rmb-hdmi` runs once (set another value or delete
it in between). Results go to the kernel log and `/private/var/log/rmb-msgbuf.log` (`hdmiout:` lines; `f`
prints clocks, OTG1's measured pixel clock and the firmware's trace).

Seen once: with the monitor already plugged in at boot, the firmware hung right after `L`; a second `L` (allowed
when the firmware is stuck) then worked. Plugging the monitor in after `L` has worked every time.

## Overrides (NVRAM, for experiments)

| Variable | Default | Meaning |
|---|---|---|
| `rmb-hdmi-rst` | `7` | parts of the kext's own DMCUB stop to leave out (1 DMUIF reset, 2 CNTL2/ENABLE, 4 STOP_FW) |
| `rmb-hdmi-r4` | keep | `0`: point REGION4 at the kext's copy instead of the GOP's |
| `rmb-hdmi-noinit` | no INIT | `0`: send TRANSMITTER INIT before `h` |
| `rmb-hdmi-bootopt` | `80` | DMCUB boot options (SCRATCH14) |
| `rmb-hdmi-layout` | console reservation | `1` amdgpu's offsets (inside the macOS TMR, refused), or a VRAM offset |
| `rmb-hdmi-inbox`, `-preload`, `-dcninit` | off | experiments from 0106-0113 |
