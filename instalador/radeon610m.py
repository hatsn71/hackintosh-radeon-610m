#!/usr/bin/env python3
"""Ferramentas do instalador do RembrandtGfx para a Radeon 610M (1002:1506).

Só usa a biblioteca padrão do Python 3. Rode sempre com `python3 -I`.

Subcomandos:
  detectar [--ioreg-servico ARQ] [--ioreg-acpi ARQ] [--salvar-vfct ARQ]
      Procura a GPU 1002:1506 no registro do macOS, monta o caminho de dispositivo
      (PciRoot(...)/Pci(...)/...) e, se a tabela ACPI VFCT estiver publicada, salva uma cópia.
      Sem os --ioreg-*, chama o próprio `ioreg`. Só lê; não grava nada fora de --salvar-vfct.
  rom VFCT SAIDA.rom [--vram-mb N]
      Tira a BIOS de vídeo da 610M da VFCT, troca o device-id do PCIR para 73ff (Navi 23),
      acrescenta as duas tabelas ATOM que o driver da Apple exige (diretório PSP e vram_info)
      e acerta o checksum. Mesmo resultado, byte a byte, de scripts/vfct-rom.py seguido de
      scripts/augment-rom.py do RembrandtGfx (GPL-2.0, caoshiyuan0211-blip).
  config CONFIG.plist --rom ARQ --gpu-path CAMINHO [--simular]
      Põe no config.plist do OpenCore o que o driver precisa: o RembrandtGfx em Kernel > Add
      (depois do Lilu), as propriedades da GPU e os boot-args do estado que funciona.
      Desliga o WhateverGreen e o NootedRed se estiverem ligados. Com --simular só mostra.
"""
import argparse
import os
import plistlib
import re
import struct
import subprocess
import sys

VENDOR, DEVICE = 0x1002, 0x1506
FAKE_DEVICE = 0x73FF

# Estado medido que funciona (README, CHANGELOG): estágio 3 e o caminho de tela pela GPU.
BOOT_ARGS = ["rmbstage=3", "-rmbfbstubs", "-rmbirqauto", "-rmbgopfb", "-rmbpcalloc7e",
             "-rmbagdc", "-rmbgopflip", "-rmbgoplinear"]

# DeviceProperties do porte (docs/porte-610m/M2-NOTAS.md, seção 5; M3 usa as mesmas).
def gpu_properties(rom):
    return {
        "device-id": bytes.fromhex("FF730000"),
        "ATY,bin_image": rom,
        "CFG_NO_BOOT_PWDN": bytes.fromhex("0100000000000000"),
        "CFG_USE_AGDC": bytes(8),
        "model": "AMD Radeon RX 6600",
    }

KEXT_ENTRY = {
    "Arch": "Any",
    "BundlePath": "RembrandtGfx.kext",
    "Comment": "Radeon 610M (hatsn71/hackintosh-radeon-610m)",
    "Enabled": True,
    "ExecutablePath": "Contents/MacOS/RembrandtGfx",
    "MaxKernel": "",
    "MinKernel": "",
    "PlistPath": "Contents/Info.plist",
}

# Kexts que disputam a GPU com o RembrandtGfx: o porte roda sem o WhateverGreen (HANDOFF, M3).
CONFLITANTES = ("WhateverGreen.kext", "NootedRed.kext")


def erro(msg):
    sys.exit("ERRO: " + msg)


# ---------------------------------------------------------------- detectar

NODE_RE = re.compile(r"^([ |]*)\+-o (\S+?)(?:@([0-9A-Fa-f,]+))?\s+<class (\w+)")
PROP_RE = re.compile(r'^[ |]*"([^"]+)" = (.*)$')


def parse_ioreg(texto):
    """Lê a saída de `ioreg -l -w0` (texto). Devolve a lista de nós em ordem, cada um com
    nome, local (o que vem depois do @), classe, profundidade, pai e propriedades (texto cru)."""
    nos, pilha = [], []
    for linha in texto.splitlines():
        m = NODE_RE.match(linha)
        if m:
            prof = len(m.group(1))
            while pilha and pilha[-1]["prof"] >= prof:
                pilha.pop()
            no = {"nome": m.group(2), "local": m.group(3), "classe": m.group(4), "prof": prof,
                  "pai": pilha[-1] if pilha else None, "props": {}}
            nos.append(no)
            pilha.append(no)
            continue
        m = PROP_RE.match(linha)
        if m and nos:
            nos[-1]["props"][m.group(1)] = m.group(2).strip()
    return nos


def hexdata(valor):
    """<02100000> -> bytes. Devolve None se não for um dado entre < >."""
    m = re.fullmatch(r"<([0-9a-fA-F]*)>", valor or "")
    return bytes.fromhex(m.group(1)) if m else None


def le_id(no, chave):
    b = hexdata(no["props"].get(chave))
    return struct.unpack_from("<H", b)[0] if b and len(b) >= 2 else None


def caminho_gpu(nos):
    """Acha a 1002:1506 e monta PciRoot(UID)/Pci(d,f)/... a partir dos locais @d,f dos
    dispositivos PCI acima dela, até a ponte raiz (nó com _HID/_CID PNP0A08/PNP0A03)."""
    gpus = [n for n in nos if n["classe"] == "IOPCIDevice"
            and le_id(n, "vendor-id") == VENDOR and le_id(n, "device-id") == DEVICE]
    if not gpus:
        return None, "nenhum dispositivo PCI 1002:1506 (Radeon 610M) no registro"
    if len(gpus) > 1:
        return None, "mais de uma 1002:1506 no registro"
    partes, no = [], gpus[0]
    while no is not None:
        if no["classe"] == "IOPCIDevice":
            loc = no["local"] or ""
            d, _, f = loc.partition(",")
            try:
                partes.append("Pci(0x%x,0x%x)" % (int(d, 16), int(f or "0", 16)))
            except ValueError:
                return None, "local PCI ilegível em %s@%s" % (no["nome"], loc)
        else:
            ids = " ".join(no["props"].get(k, "") for k in ("compatible", "name", "_HID", "_CID"))
            if "PNP0A08" in ids or "PNP0A03" in ids:
                uid = no["props"].get("_UID", "").strip('"')
                if not re.fullmatch(r"[0-9]+|0x[0-9A-Fa-f]+", uid):
                    return None, "a ponte raiz %s não publica _UID; passe --gpu-path" % no["nome"]
                return "PciRoot(0x%x)/" % int(uid, 0) + "/".join(reversed(partes)), None
        no = no["pai"]
    return None, "não achei a ponte raiz PCI acima da GPU; passe --gpu-path"


def vfct_de_ioreg(texto):
    m = re.search(r'"VFCT"=<([0-9a-fA-F]+)>', texto)
    return bytes.fromhex(m.group(1)) if m else None


def ioreg(*args):
    try:
        return subprocess.run(["ioreg", *args], capture_output=True, text=True, check=True).stdout
    except (OSError, subprocess.CalledProcessError) as e:
        erro("não consegui rodar o ioreg (%s). Este passo roda no macOS." % e)


def cmd_detectar(a):
    serv = open(a.ioreg_servico).read() if a.ioreg_servico else ioreg("-l", "-w0", "-p", "IOService")
    acpi = open(a.ioreg_acpi).read() if a.ioreg_acpi else ioreg("-l", "-w0", "-r", "-c", "AppleACPIPlatformExpert", "-d", "1")
    caminho, motivo = caminho_gpu(parse_ioreg(serv))
    print("GPU 1002:1506:", caminho if caminho else "NÃO DETERMINADO (" + motivo + ")")
    vfct = vfct_de_ioreg(acpi)
    if vfct:
        print("tabela VFCT: %d bytes" % len(vfct))
        if a.salvar_vfct:
            open(a.salvar_vfct, "wb").write(vfct)
            print("VFCT salva em", a.salvar_vfct)
    else:
        print("tabela VFCT: NÃO publicada pelo macOS (use --vfct com uma cópia; veja o guia)")
    if a.saida_caminho and caminho:
        open(a.saida_caminho, "w").write(caminho + "\n")
    return 0 if caminho and vfct else 1


# ---------------------------------------------------------------- rom

PSP_SLOT, VRAM_SLOT, GDDR6 = 0x16, 0x3C, 0x70


def imagem_610m(vfct):
    sig, length = struct.unpack_from("<4sI", vfct, 0)
    if sig != b"VFCT":
        erro("o arquivo não é uma tabela VFCT (assinatura %r)" % sig)
    off, = struct.unpack_from("<I", vfct, 36 + 16)
    while off + 28 <= length:
        bus, dev, fn, ven, did, ssv, ssid, rev, ilen = struct.unpack_from("<IIIHHHHII", vfct, off)
        img = bytearray(vfct[off + 28:off + 28 + ilen])
        off += 28 + ilen
        if ven == VENDOR and did == DEVICE and ilen:
            if len(img) != ilen:
                erro("imagem da VFCT truncada")
            if img[:2] != b"\x55\xaa":
                erro("imagem sem a assinatura de option ROM (55 AA)")
            return img
    erro("a VFCT não tem imagem 1002:1506 (esta máquina não é uma Radeon 610M)")


def troca_id(img):
    pcir, = struct.unpack_from("<H", img, 0x18)
    if img[pcir:pcir + 4] != b"PCIR":
        erro("PCIR não encontrado")
    if struct.unpack_from("<HH", img, pcir + 4) != (VENDOR, DEVICE):
        erro("o ID do PCIR difere do cabeçalho da imagem na VFCT")
    struct.pack_into("<H", img, pcir + 6, FAKE_DEVICE)
    size = img[2] * 512
    img[0x21] = (img[0x21] - sum(img[:size])) & 0xFF
    assert sum(img[:size]) & 0xFF == 0
    return img


def cabecalho(size, frev, crev):
    return struct.pack("<HBB", size, frev, crev)


def psp_directory():
    t = cabecalho(0x414, 2, 1) + struct.pack("<4sIII", b"$PSP", 0, 0, 0)
    return t + bytes(0x414 - len(t))


def vram_info(vram_mb, bus_width=128):
    channel_width = 4
    channel_num = bus_width >> channel_width
    module = struct.pack("<III6sHHBBBBBBBBBB20s", vram_mb, (1 << channel_num) - 1, 0, bytes(6), 0,
                         0x34, 0, GDDR6, channel_num, channel_width, 0, 0, 0, 0, 0, 0, b"RMB-UMA\0")
    assert len(module) == 0x34
    t = cabecalho(0x358, 2, 6) + bytes(16) + struct.pack("<BBBB", 1, 0, 0, 0) + module
    return t + bytes(0x358 - len(t))


def aumenta(rom, vram_mb):
    romhdr = struct.unpack_from("<H", rom, 0x48)[0]
    if rom[romhdr + 4:romhdr + 8] != b"ATOM":
        erro("cabeçalho ATOM não encontrado")
    mdt = struct.unpack_from("<H", rom, romhdr + 0x20)[0]
    pcir = struct.unpack_from("<H", rom, 0x18)[0]
    if not rom[pcir + 0x15] & 0x80:
        erro("a ROM tem mais de uma imagem")
    if max(PSP_SLOT, VRAM_SLOT) + 2 > struct.unpack_from("<H", rom, mdt)[0]:
        erro("tabela mestra de dados curta demais")
    for slot, blob in ((PSP_SLOT, psp_directory()), (VRAM_SLOT, vram_info(vram_mb))):
        if struct.unpack_from("<H", rom, mdt + slot)[0]:
            continue
        off = (len(rom) + 0xF) & ~0xF
        rom += bytes(off - len(rom)) + blob
        if off + len(blob) > 0xFFFF:
            erro("a ROM passou de 64 KB")
        struct.pack_into("<H", rom, mdt + slot, off)
    rom += bytes(-len(rom) % 512)
    blocks = len(rom) // 512
    if blocks >= 256:
        erro("ROM grande demais")
    rom[2] = blocks
    struct.pack_into("<H", rom, pcir + 0x10, blocks)
    rom[0x21] = 0
    rom[0x21] = -sum(rom) & 0xFF
    assert sum(rom) & 0xFF == 0
    return rom


def cmd_rom(a):
    rom = aumenta(troca_id(imagem_610m(open(a.vfct, "rb").read())), a.vram_mb)
    open(a.saida, "wb").write(rom)
    print("ROM pronta: %s (%d bytes, VRAM %d MB)" % (a.saida, len(rom), a.vram_mb))


# ---------------------------------------------------------------- config

def cmd_config(a):
    if not re.fullmatch(r"PciRoot\(0x[0-9A-Fa-f]+\)(/Pci\(0x[0-9A-Fa-f]+,0x[0-9A-Fa-f]+\))+", a.gpu_path):
        erro("--gpu-path deve ter a forma PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)")
    rom = open(a.rom, "rb").read()
    if rom[:2] != b"\x55\xaa" or sum(rom) & 0xFF:
        erro("a ROM não parece pronta (assinatura ou checksum)")
    with open(a.config, "rb") as f:
        c = plistlib.load(f)
    mudancas = []

    kadd = c.setdefault("Kernel", {}).setdefault("Add", [])
    nomes = [os.path.basename(e.get("BundlePath", "")) for e in kadd]
    lilu = [i for i, n in enumerate(nomes) if n == "Lilu.kext" and kadd[i].get("Enabled")]
    if not lilu:
        erro("o config.plist não tem o Lilu.kext ligado em Kernel > Add")
    for i, n in enumerate(nomes):
        if n in CONFLITANTES and kadd[i].get("Enabled"):
            kadd[i]["Enabled"] = False
            mudancas.append("desligado %s (disputa a GPU com o RembrandtGfx)" % n)
    ja = [i for i, n in enumerate(nomes) if n == "RembrandtGfx.kext"]
    for i in reversed(ja):
        del kadd[i]
    pos = next(i for i, e in enumerate(kadd) if os.path.basename(e.get("BundlePath", "")) == "Lilu.kext" and e.get("Enabled")) + 1
    kadd.insert(pos, dict(KEXT_ENTRY))
    mudancas.append(("atualizado" if ja else "acrescentado") + " RembrandtGfx.kext em Kernel > Add, logo depois do Lilu")

    props = c.setdefault("DeviceProperties", {}).setdefault("Add", {})
    props[a.gpu_path] = dict(props.get(a.gpu_path, {}), **gpu_properties(rom))
    mudancas.append("DeviceProperties > Add > %s: device-id ff730000, ATY,bin_image (%d bytes), "
                    "CFG_NO_BOOT_PWDN, CFG_USE_AGDC, model" % (a.gpu_path, len(rom)))

    nv = c.setdefault("NVRAM", {}).setdefault("Add", {}).setdefault("7C436110-AB2A-4BBB-A880-FE41995C9F82", {})
    atuais = nv.get("boot-args", "").split()
    novos = [x for x in atuais if not (x.startswith("rmbstage=") or x.startswith("-rmb") or x.startswith("agdpmod="))] + BOOT_ARGS
    nv["boot-args"] = " ".join(novos)
    delete = c["NVRAM"].setdefault("Delete", {}).setdefault("7C436110-AB2A-4BBB-A880-FE41995C9F82", [])
    if "boot-args" not in delete:
        delete.append("boot-args")
        mudancas.append("NVRAM > Delete: boot-args (para valer o do config)")
    mudancas.append("boot-args: " + nv["boot-args"])

    for m in mudancas:
        print(" -", m)
    if a.simular:
        print("(simulação: nada gravado)")
        return
    tmp = a.config + ".novo"
    with open(tmp, "wb") as f:
        plistlib.dump(c, f)
    with open(tmp, "rb") as f:
        plistlib.load(f)
    os.replace(tmp, a.config)
    print("config gravado:", a.config)


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = ap.add_subparsers(dest="cmd", required=True)
    d = sub.add_parser("detectar")
    d.add_argument("--ioreg-servico")
    d.add_argument("--ioreg-acpi")
    d.add_argument("--salvar-vfct")
    d.add_argument("--saida-caminho")
    r = sub.add_parser("rom")
    r.add_argument("vfct")
    r.add_argument("saida")
    r.add_argument("--vram-mb", type=int, default=2048)
    k = sub.add_parser("config")
    k.add_argument("config")
    k.add_argument("--rom", required=True)
    k.add_argument("--gpu-path", required=True)
    k.add_argument("--simular", action="store_true")
    a = ap.parse_args()
    return {"detectar": cmd_detectar, "rom": cmd_rom, "config": cmd_config}[a.cmd](a) or 0


if __name__ == "__main__":
    sys.exit(main())
