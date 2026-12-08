#!/bin/bash
# Instalador do driver da Radeon 610M (RembrandtGfx) para macOS Sequoia 15.8.1 ou Tahoe 26 com OpenCore.
#
# Sem opções, só CONFERE: detecta a GPU, o caminho dela, a BIOS de vídeo e a EFI do OpenCore,
# monta tudo numa pasta temporária e mostra o que mudaria. Não grava nada na EFI.
#
#   bash instala-610m.sh                 confere (nada é gravado)
#   bash instala-610m.sh --aplicar       faz cópia de segurança da EFI e instala
#   bash instala-610m.sh --desfazer      devolve a EFI/OC da cópia de segurança mais nova
#
# Opções (para quando a detecção automática não basta):
#   --kext ARQ        RembrandtGfx.kext ou o .zip da release (padrão: o kext ao lado deste script,
#                     senão baixa a release mais nova e confere o SHA256SUMS)
#   --vfct ARQ        cópia da tabela ACPI VFCT (de /sys/firmware/acpi/tables/VFCT num Linux
#                     ligado pelo pendrive), se o macOS não a publicar
#   --gpu-path CAM    caminho da GPU no OpenCore, ex.: 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'
#   --vram-mb N       memória de vídeo reservada pela BIOS (UMA), em MB (padrão 2048)
#   --efi DISCO       partição EFI a usar, ex.: disk0s1 (padrão: a que o OpenCore usou no boot)
set -euo pipefail

REPO=RLuf/hackintosh-radeon-610m-sequoia
LILU_URL=https://github.com/acidanthera/Lilu/releases/download/1.7.2/Lilu-1.7.2-RELEASE.zip
OCGUID=4D1FDA02-38C7-4A6A-9CC6-4BCCA8B30102
AQUI=$(cd "$(dirname "$0")" && pwd)
PY=$AQUI/radeon610m.py
BACKUPS=$HOME/Radeon610M-backup

MODO=conferir; KEXT=; VFCT=; GPU=; VRAM=2048; EFIDISK=
while [ $# -gt 0 ]; do
  case "$1" in
    --aplicar) MODO=aplicar ;;
    --desfazer) MODO=desfazer ;;
    --kext) KEXT=$2; shift ;;
    --vfct) VFCT=$2; shift ;;
    --gpu-path) GPU=$2; shift ;;
    --vram-mb) VRAM=$2; shift ;;
    --efi) EFIDISK=$2; shift ;;
    -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
    *) echo "opção desconhecida: $1 (veja --help)"; exit 2 ;;
  esac
  shift
done

passo() { printf '\n== %s\n' "$*"; }
ok() { printf '   ok  %s\n' "$*"; }
aviso() { printf '   AVISO  %s\n' "$*"; }
para() { printf '\nPAROU: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = Darwin ] || para "este instalador roda no macOS da máquina com a Radeon 610M."
command -v python3 >/dev/null && python3 -c 1 2>/dev/null || para "falta o python3. Instale as ferramentas de linha de comando da Apple com: xcode-select --install"
W=$(mktemp -d /tmp/radeon610m.XXXXXX)
MP=; MONTEI=
limpa() { [ -n "$MONTEI" ] && diskutil unmount "$MP" >/dev/null 2>&1 || true; rm -rf "$W"; }
trap limpa EXIT

# ---------------------------------------------------------------- EFI
monta_efi() {
  passo "Partição EFI do OpenCore"
  if [ -z "$EFIDISK" ]; then
    BP=$(nvram "$OCGUID:boot-path" 2>/dev/null | cut -f2- || true)
    UUID=$(printf '%s' "$BP" | grep -Eio 'GPT,[0-9A-F-]{36}' | head -1 | cut -c5- || true)
    [ -n "$UUID" ] || para "não achei a partição que o OpenCore usou no boot (variável boot-path). Passe --efi diskXsY (veja: diskutil list)."
    EFIDISK=$UUID
  fi
  INFO=$(diskutil info "$EFIDISK") || para "diskutil não reconhece '$EFIDISK'."
  DEV=$(printf '%s\n' "$INFO" | sed -n 's/^ *Device Identifier: *//p')
  PUUID=$(printf '%s\n' "$INFO" | sed -n 's/^ *Disk \/ Partition UUID: *//p')
  printf '%s\n' "$INFO" | grep -Eq 'Partition Type: +EFI' || para "$DEV não é uma partição EFI."
  if printf '%s\n' "$INFO" | grep -Eq '(Removable Media|Device Location): +(Removable|External)'; then
    aviso "$DEV está num disco externo/removível (pendrive?). O driver será instalado NELE."
  fi
  MP=$(printf '%s\n' "$INFO" | sed -n 's/^ *Mount Point: *//p')
  if [ -z "$MP" ]; then
    echo "   montando $DEV (pede a senha do administrador)"
    sudo diskutil mount "$DEV" >/dev/null || para "não consegui montar $DEV."
    MONTEI=1
    MP=$(diskutil info "$DEV" | sed -n 's/^ *Mount Point: *//p')
  fi
  OC=$MP/EFI/OC
  [ -f "$OC/config.plist" ] || para "não há EFI/OC/config.plist em $DEV ($MP)."
  ok "$DEV montada em $MP, OpenCore em EFI/OC"
}

# ---------------------------------------------------------------- desfazer
if [ "$MODO" = desfazer ]; then
  ULT=$(ls -1d "$BACKUPS"/*/ 2>/dev/null | sort | tail -1 || true)
  [ -n "$ULT" ] && [ -f "$ULT/EFI/OC/config.plist" ] || para "não há cópia de segurança em $BACKUPS."
  # a partição é guardada pelo UUID: ligando pelo pendrive, o disco interno pode mudar de número
  if [ -z "$EFIDISK" ] && [ -f "$ULT/efi-disco" ]; then EFIDISK=$(cat "$ULT/efi-disco"); fi
  monta_efi
  echo "   vai devolver EFI/OC de: $ULT"
  printf '   Digite SIM para continuar: '; read -r R; [ "$R" = SIM ] || para "cancelado."
  sudo rm -rf "$OC" && sudo ditto "$ULT/EFI/OC" "$OC"
  ok "EFI/OC devolvida. Reinicie o computador."
  exit 0
fi

# ---------------------------------------------------------------- máquina
passo "Máquina"
VER=$(sw_vers -productVersion)
case "$VER" in
  15.8.1) ok "macOS $VER (medido na 610M)" ;;
  26.*)
    ok "macOS $VER (Tahoe: binários conferidos no 26.7.3, ainda sem teste na 610M)"
    echo "   conferindo os binários da Apple deste macOS (leva ~30 s)"
    python3 -I "$AQUI/confere-binarios.py" | sed 's/^/   /' && R=0 || R=$?
    [ "$R" = 0 ] || para "os binários da Apple deste macOS não têm o que o driver usa (veja FALHA acima)."
    ;;
  *) aviso "macOS $VER: o driver é feito para o macOS 15.8.1 e o Tahoe 26. Se não subir, a volta é --desfazer ou o pendrive." ;;
esac

python3 -I "$PY" detectar --salvar-vfct "$W/VFCT.bin" --saida-caminho "$W/gpu-path" | sed 's/^/   /' || true
if [ -z "$GPU" ]; then
  [ -s "$W/gpu-path" ] || para "não consegui montar o caminho da GPU. Passe --gpu-path (o guia explica como achar)."
  GPU=$(cat "$W/gpu-path")
fi
ok "caminho da GPU: $GPU"
if [ -n "$VFCT" ]; then cp "$VFCT" "$W/VFCT.bin"; fi
[ -s "$W/VFCT.bin" ] || para "falta a tabela VFCT (BIOS de vídeo). Passe --vfct ARQ (o guia explica como tirar)."

# ---------------------------------------------------------------- ROM
passo "BIOS de vídeo para o driver"
python3 -I "$PY" rom "$W/VFCT.bin" "$W/610m-73ff-aug.rom" --vram-mb "$VRAM" | sed 's/^/   /'

# ---------------------------------------------------------------- kext
passo "Driver (RembrandtGfx.kext)"
if [ -z "$KEXT" ] && [ -d "$AQUI/../RembrandtGfx.kext" ]; then KEXT=$AQUI/../RembrandtGfx.kext; fi
if [ -z "$KEXT" ]; then
  echo "   baixando a release mais nova de github.com/$REPO"
  curl -fsSL -o "$W/SHA256SUMS" "https://github.com/$REPO/releases/latest/download/SHA256SUMS" || para "não consegui baixar o SHA256SUMS da release."
  ZIP=$(awk '$2 ~ /^RembrandtGfx-.*\.zip$/ {print $2; exit}' "$W/SHA256SUMS")
  [ -n "$ZIP" ] || para "SHA256SUMS da release sem o .zip do kext."
  curl -fsSL -o "$W/$ZIP" "https://github.com/$REPO/releases/latest/download/$ZIP" || para "não consegui baixar $ZIP."
  (cd "$W" && grep " $ZIP\$" SHA256SUMS | shasum -a 256 -c - >/dev/null) || para "o $ZIP baixado não confere com o SHA256SUMS."
  ok "$ZIP baixado e conferido"
  KEXT=$W/$ZIP
fi
case "$KEXT" in
  *.zip) mkdir -p "$W/kext"; ditto -x -k "$KEXT" "$W/kext"; KEXT=$W/kext/RembrandtGfx.kext ;;
esac
[ -f "$KEXT/Contents/MacOS/RembrandtGfx" ] || para "$KEXT não é um RembrandtGfx.kext."
ok "kext: $KEXT ($(shasum -a 256 "$KEXT/Contents/MacOS/RembrandtGfx" | cut -c1-16)…)"

# ---------------------------------------------------------------- EFI e config
monta_efi
cp "$OC/config.plist" "$W/config.plist"
LILU=sim
[ -d "$OC/Kexts/Lilu.kext" ] || LILU=nao
if [ $LILU = nao ]; then
  aviso "Lilu.kext não está em EFI/OC/Kexts; será instalado o Lilu 1.7.2 oficial."
  python3 -I - "$W/config.plist" <<'PY'
import plistlib, sys
p = sys.argv[1]; c = plistlib.load(open(p, 'rb'))
ka = c.setdefault('Kernel', {}).setdefault('Add', [])
if not any(e.get('BundlePath') == 'Lilu.kext' for e in ka):
    ka.insert(0, {'Arch': 'Any', 'BundlePath': 'Lilu.kext', 'Comment': 'Lilu', 'Enabled': True,
                  'ExecutablePath': 'Contents/MacOS/Lilu', 'MaxKernel': '', 'MinKernel': '', 'PlistPath': 'Contents/Info.plist'})
for e in ka:
    if e.get('BundlePath') == 'Lilu.kext': e['Enabled'] = True
plistlib.dump(c, open(p, 'wb'))
PY
fi
passo "Mudanças no config.plist"
python3 -I "$PY" config "$W/config.plist" --rom "$W/610m-73ff-aug.rom" --gpu-path "$GPU" --simular | sed 's/^/  /'

if [ "$MODO" = conferir ]; then
  printf '\nConferência terminada. Nada foi gravado na EFI.\nPara instalar, rode o mesmo comando acrescentando --aplicar.\n'
  exit 0
fi

# ---------------------------------------------------------------- aplicar
passo "Instalação"
DATA=$(date +%Y%m%d-%H%M%S)
B=$BACKUPS/$DATA
echo "   1. copia de segurança de toda a EFI para $B"
echo "   2. copia RembrandtGfx.kext$( [ $LILU = nao ] && printf ' e Lilu.kext') para EFI/OC/Kexts"
echo "   3. grava o config.plist com as mudanças acima"
printf '   Digite SIM para continuar: '; read -r R; [ "$R" = SIM ] || para "cancelado. Nada foi gravado."
mkdir -p "$B"
ditto "$MP/EFI" "$B/EFI"
printf '%s\n' "${PUUID:-$DEV}" > "$B/efi-disco"
[ -f "$B/EFI/OC/config.plist" ] && cmp -s "$B/EFI/OC/config.plist" "$OC/config.plist" || para "a cópia de segurança não confere. Nada foi gravado."
ok "cópia de segurança em $B"
if [ $LILU = nao ]; then
  curl -fsSL -o "$W/lilu.zip" "$LILU_URL" || para "não consegui baixar o Lilu."
  mkdir -p "$W/lilu" && ditto -x -k "$W/lilu.zip" "$W/lilu"
  sudo ditto "$W/lilu/Lilu.kext" "$OC/Kexts/Lilu.kext"
  ok "Lilu 1.7.2 instalado"
fi
sudo rm -rf "$OC/Kexts/RembrandtGfx.kext"
sudo ditto "$KEXT" "$OC/Kexts/RembrandtGfx.kext"
ok "RembrandtGfx.kext instalado"
python3 -I "$PY" config "$W/config.plist" --rom "$W/610m-73ff-aug.rom" --gpu-path "$GPU" | tail -1 | sed 's/^/   /'
sudo cp "$W/config.plist" "$OC/config.plist"
cmp -s "$W/config.plist" "$OC/config.plist" || para "o config.plist gravado não confere. Rode: bash $0 --desfazer"
ok "config.plist gravado"
cat <<FIM

Pronto. Reinicie o computador.
- Na volta, rode:  bash $AQUI/confere-610m.sh
- Se não subir: ligue pelo pendrive de instalação (ou outra EFI) e rode
    bash $0 --desfazer
  A cópia de segurança está em $B
FIM
