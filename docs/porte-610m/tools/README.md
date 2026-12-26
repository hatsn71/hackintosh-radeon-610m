<!-- SPDX-License-Identifier: GPL-2.0-only | Copyright (C) 2026 Roger Luft <https://github.com/RLuf> | https://github.com/RLuf/hackintosh-radeon-610m-sequoia -->
# docs/porte-610m/tools/ — research tools of the port

Small programs written during the port to read what the hardware, the firmware and the Linux headers say, and to generate the tables the driver uses. All are read-only on their inputs. The Python ones use only the standard library.

## Video BIOS and firmware

| Tool | What it does | Usage |
|---|---|---|
| `vfct_dump.py` | Dumps an ACPI `VFCT` table: the images it carries, the PCIR header and the ATOM master data table. | `python3 vfct_dump.py VFCT.bin` |
| `atom_paths.py` | Prints the display paths, the eDP information and the external display connection information of an ATOM ROM, from the table offsets given in a JSON file. | `python3 atom_paths.py ROM TABLES.json` |
| `fwhdr.py` | Prints the common `amdgpu` firmware header (`common_firmware_header` of `amdgpu_ucode.h`) of each file: sizes, header and IP versions, microcode version and a short SHA-256. | `python3 fwhdr.py FILE...` |

## Linux register headers

| Tool | What it does | Usage |
|---|---|---|
| `regoff.py` | Prints the `#define` line, the offset and the `BASE_IDX` of register names in a header. | `python3 regoff.py HEADER NAME...` |
| `dcn_fielddiff.py` | Lists the fields (`REG__FIELD_MASK`) present in two `sh_mask` headers with different masks, and counts the ones present in only one. | `python3 dcn_fielddiff.py A_sh_mask.h B_sh_mask.h [LIMIT]` |
| `dcn_remap_gen.py` | Pairs registers by name between two Linux DCN offset headers and lists the ones whose absolute dword address differs; `--emit` writes the table, `--check` compares with an existing one. Generated [`../generated/dcnremap-302-to-316.hpp`](../generated/dcnremap-302-to-316.hpp). | `python3 dcn_remap_gen.py FROM_offset.h TO_offset.h [--check dcnremap.hpp] [--emit out.hpp] [--label X]` |
| `phyvalid_gen.py` | Rebuilds the bitmap of valid DCN segment 2 PHY register offsets (`phyvalid.hpp` of RembrandtGfx) from the DPCS and DCN offset headers; `--skip` drops names by regular expression. Generated [`../generated/phyvalid-316.txt`](../generated/phyvalid-316.txt). | `python3 phyvalid_gen.py DPCS_offset.h DCN_offset.h [--check phyvalid.hpp] [--skip REGEX]` |

## Driver source and log

| Tool | What it does | Usage |
|---|---|---|
| `ipdisc_parse_test.py` | User-space test of `ipdisc.cpp`, the IP discovery reader of the port: cuts the parser out of the real source, compiles it with ASan and UBSan and runs it over a fake register bank, valid tables, tables corrupted on purpose and random mutations. `--decode` prints what the kext would print for a real discovery binary; `--write-sample` writes the valid synthetic table. | `python3 ipdisc_parse_test.py PATH/src/RembrandtGfx/ipdisc.cpp [iterations]` |
| `m1_compile_check.sh` | Compiles each RembrandtGfx object with the exact flags of its `Makefile`, without linking. | `SDK=.../MacKernelSDK LILU=.../Lilu-1.7.2/Lilu bash m1_compile_check.sh REPO_ROOT OUT_DIR ["extra flags for ipdisc.cpp"]` |
| `fz-recorta-log.sh` ("cut the log") | On macOS, cuts the last boot out of the cumulative driver log, stores it in `~/fzdrv` with the stage, the patch and the kext SHA in the name, and shows the lines that decide stage 3. | `bash fz-recorta-log.sh [log file, default /private/var/log/rmb-msgbuf.log]` |

## DMCUB and display registers

| Tool | What it does |
|---|---|
| `dmcub_capture.py`, `reg_capture.py` | On Linux: record the DMCUB's commands and the display registers (see [`../LINUX-DMCUB-CAPTURE.md`](../LINUX-DMCUB-CAPTURE.md)). |
| `macos_readall.sh` | The same registers on macOS, through the kext. |
| `dcn316_regs_full.txt`, `mmhub230_regs_full.txt` | The register lists they read. |
| `dmcub-re/` | Disassembly helpers for the DMCUB firmware (see [`../DMCUB-FW-RE.md`](../DMCUB-FW-RE.md)). |
