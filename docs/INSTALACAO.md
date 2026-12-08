# Instalação do driver da Radeon 610M

🌐 [English](INSTALL.md) · **Português (Brasil)**

Este guia leva o driver (`RembrandtGfx.kext`) para um macOS Sequoia 15.8.1 (ou, em caráter experimental, Tahoe 26) que **já sobe pelo OpenCore**, mas ainda sem aceleração de vídeo. Um instalador faz o trabalho técnico: detecta a GPU, gera a BIOS de vídeo no formato que o driver da Apple espera, copia o kext e ajusta o `config.plist`. Antes de gravar qualquer coisa, ele faz uma cópia de segurança da EFI.

> [!WARNING]
> É um driver experimental de GPU em nível de kernel. Siga a **Etapa 1** (pendrive de resgate) antes de instalar. Sem ela, um boot que falhe deixa você sem um jeito fácil de voltar.

---

## Antes de começar

| Requisito | Como conferir |
|---|---|
| Notebook com **AMD Radeon 610M** (`1002:1506`: Ryzen 5 7520U, Ryzen 3 7320U e outros Mendocino) | `Relatório do Sistema` > `Gráficos/Monitores` mostra `ID do Dispositivo: 0x1506` |
| **macOS Sequoia 15.8.1** (medido) ou **Tahoe 26** (experimental, veja abaixo) instalado e subindo pelo **OpenCore** | `sw_vers -productVersion` mostra `15.8.1` ou `26.x` |
| **Lilu** na EFI (se faltar, o instalador põe o Lilu 1.7.2 oficial) | `EFI/OC/Kexts/Lilu.kext` |
| Ferramentas de linha de comando da Apple (para o `python3`) | `python3 --version`. Se faltar: `xcode-select --install` |
| Internet (para baixar o driver, se você não tiver o `.zip` da release) | — |

**Máquina de referência:** Lenovo IdeaPad 1 `82X5` (Ryzen 5 7520U), BIOS com 2048 MB de vídeo. Conte na [issue](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/issues) como foi na sua máquina.

**Não use junto:** WhateverGreen e NootedRed. O instalador desliga os dois no `config.plist`, porque eles disputam a GPU com este driver.

---

## Etapa 1 — Pendrive de resgate

Guarde o pendrive com que você instalou o macOS: ele tem uma EFI que sobe o sistema **sem** este driver. Se não tiver mais, copie sua EFI atual para um pendrive formatado em FAT32 (esquema GUID), na pasta `EFI` da raiz.

Teste antes de seguir: reinicie, escolha o pendrive no menu de boot da BIOS (no Lenovo, em geral `F12`) e confira se o macOS sobe por ele.

## Etapa 2 — Baixar

Se a [última release](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/releases/latest) tiver o arquivo `Radeon610M-<versão>.zip`, baixe ele: já traz o driver, o instalador e este guia (entre na pasta `instalador` de dentro dele). Se não tiver, na página do repositório clique em **Code** > **Download ZIP** e descompacte.

Abra o **Terminal** e entre na pasta do instalador, por exemplo:

```bash
cd ~/Downloads/hackintosh-radeon-610m-sequoia-main/instalador
```

Com o `Radeon610M-<versão>.zip`, o instalador usa o driver que vem junto. Com o ZIP do código, ele baixa o driver da última release e confere a soma `SHA256SUMS` dela.

## Etapa 3 — Conferir (não grava nada)

```bash
bash instala-610m.sh
```

O instalador mostra, nesta ordem:

1. a versão do macOS;
2. o **caminho da GPU** (no Lenovo 82X5: `PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)`);
3. a **tabela VFCT** (a BIOS de vídeo que a placa-mãe guarda);
4. a ROM gerada (46.592 bytes no Lenovo 82X5);
5. o driver baixado e conferido;
6. a partição EFI que o OpenCore usou no boot (ele pede a senha para montá-la);
7. a lista exata do que mudaria no `config.plist`.

Se algum item falhar, ele para e diz o motivo. Veja [Problemas comuns](#problemas-comuns).

## Etapa 4 — Instalar

```bash
bash instala-610m.sh --aplicar
```

Ele repete a conferência, mostra o que vai fazer e só continua se você digitar `SIM`. Então:

1. copia **toda a EFI** para `~/Radeon610M-backup/<data-hora>/`;
2. copia o `RembrandtGfx.kext` (e o `Lilu.kext`, se faltava) para `EFI/OC/Kexts`;
3. grava o `config.plist` com:
   - o `RembrandtGfx.kext` em `Kernel > Add`, logo depois do Lilu;
   - em `DeviceProperties` da GPU: `device-id` `FF730000`, `ATY,bin_image` (a ROM gerada), `CFG_NO_BOOT_PWDN`, `CFG_USE_AGDC` e `model`;
   - os boot-args `rmbstage=3 -rmbfbstubs -rmbirqauto -rmbgopfb -rmbpcalloc7e -rmbagdc -rmbgopflip -rmbgoplinear` (os que você já tinha, como `-v`, continuam).

## Etapa 5 — Reiniciar e conferir

Reinicie e, já no macOS, rode no Terminal:

```bash
bash confere-610m.sh
```

Se tudo passar, o macOS está usando a GPU. Para medir o Metal, use um app como o Geekbench (teste de GPU Metal) ou abra o fundo animado *Sequoia* em `Ajustes do Sistema` > `Papel de Parede`.

## Se não subir

1. Ligue pelo **pendrive de resgate** (Etapa 1).
2. No Terminal, na pasta do instalador:

   ```bash
   bash instala-610m.sh --desfazer
   ```

   Ele devolve a `EFI/OC` da cópia de segurança mais nova (pede `SIM`).
3. Reinicie normalmente. Abra uma [issue](https://github.com/RLuf/hackintosh-radeon-610m-sequoia/issues) com o modelo do notebook, a saída da Etapa 3 e, se existir, o arquivo `/private/var/log/rmb-msgbuf.log`.

---

## Problemas comuns

**"tabela VFCT: NÃO publicada pelo macOS"**
Tire a tabela por um Linux ligado pelo pendrive (qualquer live USB, como o Ubuntu):

```bash
sudo cp /sys/firmware/acpi/tables/VFCT ~/VFCT.bin
```

Copie o `VFCT.bin` para o macOS e rode `bash instala-610m.sh --vfct ~/VFCT.bin`.

**"não consegui montar o caminho da GPU"**
Use o [gfxutil](https://github.com/acidanthera/gfxutil/releases) da acidanthera: rode `./gfxutil` e procure a linha com `1002:1506`. O texto depois do `=` é o caminho. Então rode `bash instala-610m.sh --gpu-path 'PciRoot(0x1)/Pci(0x8,0x1)/Pci(0x0,0x0)'`, trocando pelo seu.

**Memória de vídeo diferente de 2048 MB**
O instalador usa 2048 MB, o valor da BIOS do Lenovo 82X5. Se a sua BIOS reserva outro tamanho (opção *UMA Frame Buffer Size*, ou `sudo dmesg | grep -i "VRAM:"` no Linux), passe-o: `--vram-mb 1024`, por exemplo.

**"não achei a partição que o OpenCore usou no boot"**
Veja as partições com `diskutil list`, ache a `EFI` do disco com o OpenCore e passe-a: `--efi disk0s1`.

**O macOS não é o 15.8.1**
O driver adapta binários da Apple medidos no 15.8.1. Em outra versão ele pode não subir. O instalador avisa, mas deixa você seguir; a volta é a mesma de [Se não subir](#se-não-subir).

**macOS Tahoe 26 (experimental)**
No `26.x` o instalador roda antes o `confere-binarios.py`, que compara os kexts AMD e o driver Metal da Apple deste macOS com cada símbolo, padrão de bytes e prólogo que o driver usa. Se faltar algo, ele para antes de mexer na EFI. No 26.7.3 (`25G342`) a conferência passa com 0 falhas, mas a 610M **ainda não foi ligada no Tahoe**. Use o Lilu 1.7.2 ou mais novo: Lilu mais antigo não carrega no 26. A conferência roda sozinha, em qualquer máquina com Tahoe: `python3 -I confere-binarios.py`.

---

## O que funciona

Medido no Lenovo IdeaPad 1 82X5 (detalhes no [README](../README.pt-BR.md) e no [CHANGELOG](../CHANGELOG.md)):

- aceleração **Metal 3D** e **OpenGL**, computação na GPU;
- tela interna composta pela GPU (WindowServer de ~49% para ~3% de CPU);
- clock da GPU dinâmico, até 1900 MHz sob carga.

## Desinstalar

`bash instala-610m.sh --desfazer` devolve a `EFI/OC` de antes da instalação. As cópias de segurança ficam em `~/Radeon610M-backup/`; apague-as quando não precisar mais.
