#!/usr/bin/env python3
"""Confere se os binários da Apple do macOS em uso têm o que o RembrandtGfx espera.

O kext foi medido no macOS 15.8.1. Ele engata em funções da Apple pelo nome (Lilu) e, em alguns
pontos, procura sequências exatas de bytes ou endereços medidos naquela versão. Num macOS novo
(Tahoe 26, por exemplo) é preciso saber, antes de ligar a máquina com o driver, se esses pontos
ainda estão lá. Este script só LÊ:

  - /System/Library/KernelCollections/*.kc   (kexts AMD, IOPCIFamily, kernel)
  - o dyld shared cache                       (driver Metal AMDRadeonX6000MTLDriver)

e compara com a lista de símbolos do código (opcional, --fonte) e com os padrões abaixo, que são
cópia dos que estão no código (kern_start.cpp, display.cpp, probe.cpp, umdpatch.cpp).

  python3 -I instalador/confere-binarios.py [--fonte PASTA/src/RembrandtGfx]

Roda em qualquer Mac Intel/Hackintosh com o macOS a conferir; não precisa da Radeon 610M.
Sai com código 1 se algo que o estado que funciona usa não for encontrado.

Checks the Apple binaries of the running macOS against what RembrandtGfx expects (symbols,
byte patterns, prologues measured on 15.8.1). Read-only; does not need the 610M.
"""
import argparse
import glob
import mmap
import os
import re
import struct
import subprocess
import sys

KC_SYS = "/System/Library/KernelCollections/SystemKernelExtensions.kc"
KC_BOOT = "/System/Library/KernelCollections/BootKernelExtensions.kc"
DYLD_GLOBS = ["/System/Volumes/Preboot/Cryptexes/OS/System/Library/dyld/dyld_shared_cache_x86_64h*",
              "/System/Library/dyld/dyld_shared_cache_x86_64h*"]

FB = "com.apple.kext.AMDRadeonX6000Framebuffer"
ACCEL = "com.apple.kext.AMDRadeonX6000"
HWLIBS = "com.apple.kext.AMDRadeonX6000HWLibs"
HWSERV = "com.apple.kext.AMDRadeonX6000HWServices"
OUTROS = ["com.apple.driver.AppleBacklight", "com.apple.iokit.IOPCIFamily", "com.apple.kernel",
          "com.apple.AppleGraphicsDeviceControl", "com.apple.driver.usb.AppleUSBXHCI"]

# --------------------------------------------------------------------- Mach-O fileset (KC)


class KC:
    def __init__(self, caminho):
        self.caminho = caminho
        self.f = open(caminho, "rb")
        self.d = mmap.mmap(self.f.fileno(), 0, access=mmap.ACCESS_READ)
        self.segs = []      # (vmaddr, vmsize, fileoff, filesize) do arquivo inteiro
        self.entradas = {}  # bundle id -> fileoff do cabeçalho
        for cmd, p in self._lcs(0):
            if cmd == 0x19:  # LC_SEGMENT_64
                self.segs.append(struct.unpack_from("<QQQQ", self.d, p + 24))
            elif cmd == 0x80000035:  # LC_FILESET_ENTRY
                _, fileoff, nameoff = struct.unpack_from("<QQI", self.d, p + 8)
                fim = self.d.find(b"\0", p + nameoff)
                self.entradas[self.d[p + nameoff:fim].decode()] = fileoff

    def _lcs(self, off):
        magic, _, _, _, ncmds = struct.unpack_from("<IiiII", self.d, off)
        if magic != 0xFEEDFACF:
            raise ValueError("não é Mach-O 64 em %#x" % off)
        p = off + 32
        for _ in range(ncmds):
            cmd, tam = struct.unpack_from("<II", self.d, p)
            yield cmd, p
            p += tam

    def vm2off(self, vm):
        for va, vs, fo, fs in self.segs:
            if va <= vm < va + min(vs, fs):
                return fo + vm - va
        return None

    def segmentos(self, bid):
        """Segmentos de código/dados constantes da entrada: lista de (nome, vmaddr, fileoff, tamanho)."""
        out = []
        for cmd, p in self._lcs(self.entradas[bid]):
            if cmd == 0x19:
                nome = self.d[p + 8:p + 24].split(b"\0")[0].decode()
                va, vs, fo, fs = struct.unpack_from("<QQQQ", self.d, p + 24)
                if fs and nome in ("__TEXT", "__TEXT_EXEC"):
                    out.append((nome, va, fo, fs))
        return out

    def simbolos(self, bid):
        """Símbolos definidos da entrada: nome -> vmaddr."""
        r = {}
        for cmd, p in self._lcs(self.entradas[bid]):
            if cmd != 2:  # LC_SYMTAB
                continue
            symoff, nsyms, stroff, _ = struct.unpack_from("<IIII", self.d, p + 8)
            for i in range(nsyms):
                strx, ntype, _, _, val = struct.unpack_from("<IBBHQ", self.d, symoff + i * 16)
                if ntype & 0x0E == 0x0E:
                    fim = self.d.find(b"\0", stroff + strx)
                    r[self.d[stroff + strx:fim].decode("latin1")] = val
        return r

    def busca(self, bid, padrao, passo=1):
        """Posições (vmaddr) de padrao nos segmentos __TEXT/__TEXT_EXEC da entrada."""
        achados = []
        for _, va, fo, fs in self.segmentos(bid):
            i = self.d.find(padrao, fo, fo + fs)
            while i != -1:
                if (i - fo) % passo == 0:
                    achados.append(va + i - fo)
                i = self.d.find(padrao, i + 1, fo + fs)
        return achados

    def bytes_em(self, vm, n):
        o = self.vm2off(vm)
        return None if o is None else bytes(self.d[o:o + n])

    def base(self, bid):
        """vmaddr do cabeçalho Mach-O da entrada (o 'address' que o Lilu passa ao kext)."""
        return min(va for _, va, _, _ in self.segmentos(bid))


# --------------------------------------------------------------------- padrões (cópia do código)

def u32s(*v):
    return b"".join(struct.pack("<I", x) for x in v)


# Framebuffer, kern_start.cpp capPipes(): res_cap_dcn302 e dcn302_resource_construct
PIPES_TAB = u32s(5, 5, 5, 5, 5, 0, 1, 5, 16, 5)
PIPES_COD = bytes([0x48, 0xb9, 0x05, 0x00, 0x00, 0x00, 0xff, 0xff, 0xff, 0xff, 0x49, 0x89, 0x8d, 0xa8, 0x02, 0x00,
                   0x00, 0x41, 0xc7, 0x85, 0x78, 0x03, 0x00, 0x00, 0x05, 0x00, 0x00, 0x00])
# Framebuffer, kern_start.cpp capHdmiPixelClock() (só estágio 0)
HDMI = bytes([0x0f, 0, 0, 0, 0x04, 0, 0, 0, 0xc0, 0x27, 0x09, 0x00, 0x01])
# Framebuffer, kern_start.cpp ihMmioWptr(): IH get-wptr, 2 funções, prólogo 9 bytes antes
IH_WPTR = bytes([0xf6, 0x86, 0xe4, 0x00, 0x00, 0x00, 0x02, 0x75, 0x0d, 0xbe, 0x24, 0x11, 0x00, 0x00,
                 0xff, 0x97, 0xb0, 0x43, 0x00, 0x00, 0xeb, 0x06, 0x48, 0x8b, 0x43, 0x48, 0x8b, 0x00])
IH_PROLOGO = bytes([0x55, 0x48, 0x89, 0xe5, 0x53, 0x50, 0x48, 0x89, 0xf3])
# Framebuffer, kern_start.cpp safeModes(): connectFlags é um stub vazio
CONNECT_FLAGS = "__ZN35AMDRadeonX6000_AmdRadeonFramebuffer12connectFlagsEiiPj"
STUB_VAZIO = bytes([0x55, 0x48, 0x89, 0xe5, 0x31, 0xc0, 0x5d, 0xc3])
# Framebuffer, display.cpp: endereços sem símbolo medidos no 15.8.1 (relativos a FbTextBase)
FB_TEXT_BASE = 0xBFE6000
FB_FIXOS = [
    ("generic_reg_wait", 0xC0F6BD7, bytes([0x55, 0x48, 0x89, 0xe5, 0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x53])),
    ("dm_logger_write", 0xC14FB83, bytes([0x55, 0x48, 0x89, 0xe5, 0x41, 0x57, 0x41, 0x56, 0x41, 0x55, 0x41, 0x54, 0x53,
                                          0x48, 0x81, 0xec])),
]
# Acelerador, probe.cpp (-rmbibdump, só medição)
IBDUMP_FN = "__ZN30AMDRadeonX6000_AMDAccelChannel38writePendingCommandInfoDiagnosisReportERPcRjP18AMD_COMMAND_BUFFERP11IOAccelTask"
IBDUMP = (0x305, bytes([0x45, 0x8d, 0x85, 0x00, 0x01, 0x00, 0x00]))
# AppleUSBXHCI, kern_start.cpp xhciPrimaryInterrupter() (só estágio 0)
XHCI = [
    ("setup", bytes([0x48, 0x89, 0x01, 0xc7, 0x41, 0x08, 0x08, 0x00, 0x40, 0x00])),
    ("normal", bytes([0xc7, 0x44, 0x08, 0x08, 0x00, 0x00, 0x40, 0x00, 0xc7, 0x44, 0x08, 0x0c, 0x21, 0x04, 0x00, 0x00])),
    ("data", bytes([0x44, 0x09, 0xf1, 0x81, 0xc9, 0x00, 0x00, 0x40, 0x00, 0x42, 0x89, 0x4c, 0x2a, 0x08])),
    ("event", bytes([0x48, 0xc7, 0x04, 0x18, 0x00, 0x00, 0x00, 0x00, 0xc7, 0x44, 0x18, 0x08, 0x00, 0x00, 0x40, 0x00])),
    ("status", bytes([0xc7, 0x44, 0x08, 0x08, 0x00, 0x00, 0x40, 0x00, 0xc7, 0x44, 0x08, 0x0c, 0x00, 0x18, 0x00, 0x00])),
    ("sparse", bytes([0x41, 0xb8, 0x00, 0x00, 0x40, 0x00, 0x44, 0x89, 0x44, 0x3e, 0x08])),
]
# Driver Metal (dyld cache), umdpatch.cpp. (nome, padrão, boot-arg, usado no estado que funciona)
UMD = [
    ("pipeBankXor 0 (HwlComputePipeBankXor)", bytes([0x48, 0x63, 0x04, 0x87, 0x48, 0x01, 0xf8, 0x8b, 0x76, 0x04, 0x83,
     0xe6, 0x07, 0x8b, 0x04, 0xb0, 0x80, 0xc1, 0x02, 0xd3, 0xe0, 0x89, 0x42, 0x04]), "padrão (desliga: -rmbnoxor0)", True),
    ("WALK_FENCE_SIZE render pipeline", bytes([0x48, 0xc7, 0x43, 0x48, 0xb8, 0x01, 0x02, 0x06]), "-rmbwalkfence2", False),
    ("WALK_FENCE_SIZE blt draw", bytes([0x81, 0xc9, 0xb0, 0x01, 0x02, 0x06]), "-rmbwalkfence2", False),
    ("GE_PC_ALLOC lines 512 -> 256", bytes([0x8b, 0x47, 0x78, 0x89, 0xc1, 0xc1, 0xe1, 0x09, 0xff, 0xc9, 0xba, 0xff,
     0x03, 0x00, 0x00]), "-rmbpclines256", False),
    ("PA_SC_BINNER_CNTL_0 binning off", bytes([0xb9, 0x00, 0xe0, 0xff, 0x19, 0xba, 0x00, 0xe0, 0x7f, 0x18, 0x0f, 0x44,
     0xd1]), "-rmbnobinning", False),
    ("GE_PC_ALLOC 0x3ff -> 0x7e", bytes([0xb8, 0xff, 0x03, 0x00, 0x00, 0x23, 0x87, 0xac, 0x00, 0x00, 0x00, 0x8d, 0x04,
     0x45, 0x01, 0x00, 0x00, 0x00]), "-rmbpcalloc7e", True),
]

# --------------------------------------------------------------------- saída

falhas, avisos = [], []


def ok(msg):
    print("   ok     " + msg)


def aviso(msg):
    print("   AVISO  " + msg)
    avisos.append(msg)


def falha(msg):
    print("   FALHA  " + msg)
    falhas.append(msg)


def passo(msg):
    print("\n== " + msg)


def hx(v):
    return "%#x" % v


# --------------------------------------------------------------------- conferências


def confere_kexts(kcs):
    passo("Kexts da Apple que o RembrandtGfx procura")
    onde = {}
    for bid in [HWLIBS, FB, ACCEL, HWSERV] + OUTROS:
        kc = next((k for k in kcs if bid in k.entradas), None)
        if kc:
            onde[bid] = kc
            ok("%s em %s" % (bid, os.path.basename(kc.caminho)))
        elif bid in (HWLIBS, FB, ACCEL, HWSERV, "com.apple.iokit.IOPCIFamily", "com.apple.kernel"):
            falha("%s não está em nenhuma kernel collection" % bid)
        else:
            aviso("%s não está em nenhuma kernel collection (usado só fora do estado que funciona)" % bid)
    return onde


def confere_pci(onde):
    passo("Device-id 0x73FF (Navi 23, alvo do spoof) nas personalidades da Apple")
    for k in ("AMDRadeonX6000HWServices", "AMDRadeonX6000Framebuffer", "AMDRadeonX6000"):
        plist = "/System/Library/Extensions/%s.kext/Contents/Info.plist" % k
        try:
            txt = subprocess.run(["plutil", "-convert", "xml1", "-o", "-", plist], capture_output=True,
                                 text=True, check=True).stdout
        except (OSError, subprocess.CalledProcessError):
            aviso("não consegui ler %s" % plist)
            continue
        if re.search(r"0x73[fF][fF]1002", txt):
            ok("%s casa 0x73FF1002" % k)
        else:
            falha("%s não casa mais 0x73FF1002: o spoof para RX 6600 não carrega este kext" % k)


def confere_simbolos(onde, fonte):
    passo("Símbolos usados pelo código")
    if not fonte:
        print("   (pulado: passe --fonte PASTA/src/RembrandtGfx para conferir os ~200 símbolos)")
        return
    nomes = set()
    for arq in glob.glob(os.path.join(fonte, "*.cpp")):
        nomes.update(re.findall(r'"(_[A-Za-z0-9_]+)"', open(arq, encoding="utf-8", errors="replace").read()))
    todos = set()
    for bid, kc in onde.items():
        todos.update(kc.simbolos(bid))
    # nomes usados como prefixo (ex.: classe sem método) contam se algum símbolo começar com eles
    faltam = sorted(n for n in nomes if n not in todos and not any(t.startswith(n) for t in todos))
    if faltam:
        for n in faltam:
            falha("símbolo não encontrado: " + n)
    else:
        ok("todos os %d símbolos citados no código existem" % len(nomes))


def confere_fb(kc):
    passo("Framebuffer (AMDRadeonX6000Framebuffer)")
    n = len(kc.busca(FB, PIPES_TAB, 4))
    (ok if n else falha)("res_cap_dcn302 (5 pipes -> 4): %d tabela(s)" % n)
    n = len(kc.busca(FB, PIPES_COD))
    (ok if n else falha)("dcn302_resource_construct pipe/mpcc count: %d lugar(es)" % n)
    ih = kc.busca(FB, IH_WPTR)
    if len(ih) >= 2:
        ok("IH get-wptr (estágio 3): %d lugar(es)" % len(ih))
    else:
        falha("IH get-wptr (estágio 3): %d lugar(es), o código espera 2" % len(ih))
    for k, vm in enumerate(ih[:2]):
        b = kc.bytes_em(vm - 9, len(IH_PROLOGO))
        (ok if b == IH_PROLOGO else falha)("IH get-wptr #%d: prólogo %s" % (k, "confere" if b == IH_PROLOGO else "diferente"))
    n = len(kc.busca(FB, HDMI))
    (ok if n else aviso)("max_hdmi_pixel_clock (só estágio 0): %d tabela(s)" % n)
    sims = kc.simbolos(FB)
    vm = sims.get(CONNECT_FLAGS)
    b = kc.bytes_em(vm, len(STUB_VAZIO)) if vm else None
    if b == STUB_VAZIO:
        ok("connectFlags é o stub vazio (só estágio 0)")
    else:
        aviso("connectFlags %s (só estágio 0)" % ("não encontrado" if vm is None else "não é mais o stub vazio"))
    base = kc.base(FB)
    for nome, end, prol in FB_FIXOS:
        b = kc.bytes_em(base + end - FB_TEXT_BASE, len(prol))
        if b == prol:
            ok("%s no endereço medido no 15.8.1 (+%s)" % (nome, hx(end - FB_TEXT_BASE)))
        else:
            # procura o prólogo perto: indica que a função mudou de lugar
            aviso("%s não está no endereço medido no 15.8.1 (+%s): o kext confere o prólogo e não engata "
                  "(só estágio 0, diagnóstico da DAL; atualize o endereço em display.cpp)" % (nome, hx(end - FB_TEXT_BASE)))


def confere_accel(kc):
    passo("Acelerador (AMDRadeonX6000)")
    vm = kc.simbolos(ACCEL).get(IBDUMP_FN)
    off, want = IBDUMP
    b = kc.bytes_em(vm + off, len(want)) if vm else None
    (ok if b == want else aviso)("writePendingCommandInfoDiagnosisReport +%s (só -rmbibdump): %s"
                                 % (hx(off), "confere" if b == want else "diferente"))


def confere_xhci(kc):
    passo("AppleUSBXHCI (só estágio 0)")
    bid = "com.apple.driver.usb.AppleUSBXHCI"
    for nome, pad in XHCI:
        n = len(kc.busca(bid, pad))
        (ok if n else aviso)("TRB interrupter %s: %d lugar(es)" % (nome, n))


UMD_IMAGEM = "/System/Library/Extensions/AMDRadeonX6000MTLDriver.bundle/Contents/MacOS/AMDRadeonX6000MTLDriver"


def texto_da_imagem_no_cache(arqs, caminho):
    """__TEXT da imagem `caminho` dentro do dyld shared cache (arquivo principal + subcaches)."""
    mapas = []  # (vmaddr, tamanho, fileoff, mmap)
    principal = None
    for a in arqs:
        f = open(a, "rb")
        d = mmap.mmap(f.fileno(), 0, access=mmap.ACCESS_READ)
        if not d[:7] == b"dyld_v1":
            continue
        mo, mc = struct.unpack_from("<II", d, 0x10)
        for i in range(mc):
            va, tam, fo = struct.unpack_from("<QQQ", d, mo + i * 32)
            mapas.append((va, tam, fo, d))
        if principal is None:
            principal = d

    def le(vm, n):
        for va, tam, fo, d in mapas:
            if va <= vm and vm + n <= va + tam:
                return bytes(d[fo + vm - va:fo + vm - va + n])
        return None

    io, ic = struct.unpack_from("<II", principal, 0x1C0)
    if not ic:
        io, ic = struct.unpack_from("<II", principal, 0x18)
    for i in range(ic):
        end, _, _, po = struct.unpack_from("<QQQI", principal, io + i * 32)
        if principal[po:principal.find(b"\0", po)].decode("latin1") != caminho:
            continue
        cab = le(end, 32)
        magic, _, _, _, ncmds, tamcmds = struct.unpack_from("<IiiIII", cab)
        if magic != 0xFEEDFACF:
            return None
        lcs = le(end + 32, tamcmds)
        p = 0
        for _ in range(ncmds):
            cmd, tam = struct.unpack_from("<II", lcs, p)
            if cmd == 0x19 and lcs[p + 8:p + 24].split(b"\0")[0] == b"__TEXT":
                va, vs = struct.unpack_from("<QQ", lcs, p + 24)
                return le(va, vs)
            p += tam
    return None


def confere_umd():
    passo("Driver Metal (AMDRadeonX6000MTLDriver no dyld shared cache)")
    arqs = []
    for g in DYLD_GLOBS:
        arqs = sorted(a for a in glob.glob(g) if not a.endswith((".map", ".atlas")))
        if arqs:
            break
    if not arqs:
        falha("dyld shared cache x86_64h não encontrado")
        return
    texto = texto_da_imagem_no_cache(arqs, UMD_IMAGEM)
    if texto is None:
        falha("AMDRadeonX6000MTLDriver não está no dyld shared cache")
        return
    ok("AMDRadeonX6000MTLDriver: __TEXT de %d KB" % (len(texto) // 1024))
    cont = {}
    for nome, pad, _, _ in UMD:
        n, i = 0, texto.find(pad)
        while i != -1:
            n += 1
            i = texto.find(pad, i + 1)
        cont[nome] = n
    for nome, _, arg, usado in UMD:
        n = cont[nome]
        msg = "%s [%s]: %d lugar(es)" % (nome, arg, n)
        if n == 1:
            ok(msg)
        elif usado:
            falha(msg + ", o código espera exatamente 1")
        else:
            aviso(msg + ", esperado 1")


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--fonte", help="pasta src/RembrandtGfx com os patches aplicados (confere os símbolos)")
    ap.add_argument("--sem-umd", action="store_true", help="não varre o dyld shared cache (lento: ~6 GB)")
    a = ap.parse_args()

    ver = subprocess.run(["sw_vers", "-productVersion"], capture_output=True, text=True).stdout.strip()
    build = subprocess.run(["sw_vers", "-buildVersion"], capture_output=True, text=True).stdout.strip()
    print("macOS %s (%s)" % (ver, build))
    kcs = [KC(c) for c in (KC_SYS, KC_BOOT) if os.path.exists(c)]
    if not kcs:
        sys.exit("ERRO: não achei as kernel collections em /System/Library/KernelCollections")
    onde = confere_kexts(kcs)
    confere_pci(onde)
    confere_simbolos(onde, a.fonte)
    if FB in onde:
        confere_fb(onde[FB])
    if ACCEL in onde:
        confere_accel(onde[ACCEL])
    if "com.apple.driver.usb.AppleUSBXHCI" in onde:
        confere_xhci(onde["com.apple.driver.usb.AppleUSBXHCI"])
    if not a.sem_umd:
        confere_umd()

    passo("Resumo")
    print("   %d falha(s), %d aviso(s)" % (len(falhas), len(avisos)))
    if falhas:
        print("   O estado que funciona (rmbstage=3 ...) depende de algo que mudou neste macOS.")
        sys.exit(1)
    print("   O que o estado que funciona usa está presente. Avisos tocam só diagnóstico ou outros estágios.")


if __name__ == "__main__":
    main()
