#!/bin/bash
# readall.sh CHUNKS OUT: reads every "addr count" (hex, count <= 0x40) of CHUNKS through the kext's
# rmb-hdmi=r request (kext 0089+, -rmbhdmiout; it polls NVRAM every 500 ms) and writes the log lines to OUT.
# The sudo password comes from the environment: SUDO_PW=... bash readall.sh CHUNKS OUT
L=/private/var/log/rmb-msgbuf.log
N=$(/usr/bin/grep -an "disklog: new boot" $L | tail -1 | cut -d: -f1)
got(){ tail -n +$N $L | /usr/bin/grep -ao "hdmiout: r [0-9a-f]*:" | awk '{print $3}' | tr -d ':' | sort -u; }
for pass in 1 2 3; do
  have=$(got)
  while read a c; do
    echo "$have" | grep -qx "$a" && continue
    printf "%s\n" "$SUDO_PW" | sudo -S -p '' nvram rmb-hdmi-reg="$a $c"
    printf "%s\n" "$SUDO_PW" | sudo -S -p '' nvram rmb-hdmi=r
    sleep 0.8
    printf "%s\n" "$SUDO_PW" | sudo -S -p '' nvram -d rmb-hdmi
    sleep 0.7
  done < "$1"
done
tail -n +$N $L | /usr/bin/grep -ao "RembrandtGfx: hdmiout: r [0-9a-f]*: [0-9a-f ]*" | cut -c24- | sort -u > "$2"
echo "lines $(wc -l < "$2")"
