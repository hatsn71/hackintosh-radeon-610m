# HDMI port (Radeon 610M, DCN 3.1.6): status and how to drive it

Status 2026-12-19 (kext `0182`): the kext brings the HDMI port up as **a second display macOS extends the desktop onto**,
at the monitor's preferred mode (single-link TMDS up to 165 MHz, 8 bpc), by itself when a monitor is plugged in, and takes
it away when it is unplugged. With `-rmbdalhdmi` and `-rmbdalhcur` macOS' flips and the cursor there go through Apple's
display core. Tested at 1920x1080. Not yet: monitors of another width than the panel, pixel clocks over 165 MHz, audio.

Up to `0181` the steps could be asked for by hand (NVRAM `rmb-hdmi=<letter>` and the `rmb-hdmi-*` experiments), which is how
the CHANGELOG describes them. `0182` removed those; what they ended up with is what the kext does now.

## How it works

DCN 3.1.6's VBIOS has no ATOM tables for the encoder, transmitter or pixel clock: those exist only inside the
DMCUB firmware, so the PHY (PHY B, DIG1) is driven by VBIOS-type commands to the DMCUB, as Linux does.

- `dmubLoad` (step `L`) has the PSP load Linux's DMCUB firmware over the GOP's (PSP LOAD_IP_FW, type 35), sets the windows
  (CW3 the clean VBIOS rebuilt from `ATY,bin_image`, CW4 mailbox, CW5/REGION5 trace, CW6 state, CW7) in the
  16 MB console reservation, keeps the GOP's REGION4, boot options `0x80`, and releases it.
- `enable` (step `h`) programs pipe 1 (OTG1 timing from the EDID, OPP1/DPG1 pattern, DIG1 FE/BE, HDMI packets) and sends
  SET_PIXEL_CLOCK, DIGX_ENCODER_CONTROL STREAM_SETUP and DIG1_TRANSMITTER_CONTROL ENABLE; `disable` (step `0`) undoes it.
- `extend` (step `X`, 0119-0124) brings Apple's fb1 online as the HDMI display: one mode from the EDID's preferred timing,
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

Nothing needs to be typed: once the desktop is up, plugging the monitor in brings it up as a second display, unplugging
takes it away. The first plug of a boot takes longer, because Linux's DMCUB firmware is loaded first. `sudo nvram
rmb-hdmi-auto=0` turns this off from the next boot on; `sudo nvram -d rmb-hdmi-auto` turns it back on.

The log is `/private/var/log/rmb-msgbuf.log` (`hdmiout:` and `hdmidiag:` lines). The kext tries twice per plug; if the
firmware stops answering it is loaded again at the next plug.
