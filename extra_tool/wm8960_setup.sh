#!/usr/bin/env bash
# Konfiguracja miksera WM8960 pod mostek domofonowy (hybryda).
#   Odtwarzanie: DAC -> mikser wyjsciowy -> HEADPHONE_R (prawy kanal)
#   Nagrywanie : RINPUT1 -> PGA -> ADC (prawy kanal), lewy kanal wyciszony
#
# Uzycie:
#   ./wm8960_setup.sh              ustaw wszystko (domyslne wartosci)
#   ./wm8960_setup.sh show         pokaz biezace ustawienia
#   ./wm8960_setup.sh tone [Hz]    sinus 1 kHz na prawym kanale (pomiar Vpp)
#   ./wm8960_setup.sh rec [s]      nagraj prawy kanal i pokaz amplitude szczytowa
#   ./wm8960_setup.sh store        zapamietaj ustawienia (alsactl store, wymaga sudo)
#
# Wartosci mozna zmienic zmiennymi srodowiskowymi, np.:
#   HP_VOL=105 PGA_VOL=27 ./wm8960_setup.sh
#
#   HP_VOL   0..127  glosnosc wyjscia sluchawkowego (121 = 0 dB, ponizej 48 = cisza)
#   PGA_VOL  0..63   wzmocnienie wejscia (0,75 dB/krok, 23 = 0 dB)
#   ADC_VOL  0..255  cyfrowe wzmocnienie ADC (195 = 0 dB)
#   DAC_VOL  0..255  cyfrowa glosnosc odtwarzania (255 = 0 dB)

set -u

CARD="${CARD:-wm8960soundcard}"
HP_VOL="${HP_VOL:-100}"     # start ostrozny (ok. -21 dB); dobierz po pomiarach
PGA_VOL="${PGA_VOL:-23}"
ADC_VOL="${ADC_VOL:-195}"
DAC_VOL="${DAC_VOL:-255}"

command -v amixer >/dev/null || { echo "Brak amixer (sudo apt install alsa-utils)"; exit 1; }

if ! amixer -c "$CARD" info >/dev/null 2>&1; then
    # druga proba: znajdz karte po nazwie w aplay -l
    found="$(aplay -l 2>/dev/null | sed -n 's/^card \([0-9]*\): .*[Ww][Mm]8960.*/\1/p' | head -n1)"
    if [ -n "$found" ]; then CARD="$found"; else
        echo "Nie znaleziono karty WM8960. Sprawdz: aplay -l, potem uruchom: CARD=<numer> $0"
        exit 1
    fi
fi

FAILED=0
warn() { echo "  UWAGA: $*" >&2; FAILED=$((FAILED+1)); }

# sw "Nazwa" "wartosc"  - przelacznik, enum lub para "lewy,prawy"
sw() {
    amixer -c "$CARD" -q cset name="$1" "$2" 2>/dev/null || warn "nie ustawiono '$1' = $2 (brak kontrolki?)"
}

# vol "Nazwa" lewy prawy - wartosc calkowita, przycieta do maksimum kontrolki
vol() {
    local name="$1" l="$2" r="$3" max
    max="$(amixer -c "$CARD" cget name="$name" 2>/dev/null | sed -n 's/.*max=\([0-9]*\).*/\1/p' | head -n1)"
    if [ -z "$max" ]; then warn "brak kontrolki '$name'"; return; fi
    [ "$l" -gt "$max" ] && { echo "  '$name': $l > max $max, ustawiam $max"; l="$max"; }
    [ "$r" -gt "$max" ] && { echo "  '$name': $r > max $max, ustawiam $max"; r="$max"; }
    amixer -c "$CARD" -q cset name="$name" "$l,$r" 2>/dev/null || warn "nie ustawiono '$name'"
}

do_setup() {
    echo "Karta: $CARD  | HP_VOL=$HP_VOL PGA_VOL=$PGA_VOL ADC_VOL=$ADC_VOL DAC_VOL=$DAC_VOL"

    echo "[odtwarzanie]"
    vol "Playback Volume"            "$DAC_VOL" "$DAC_VOL"
    vol "Headphone Playback Volume"  "$HP_VOL"  "$HP_VOL"
    sw  "PCM Playback -6dB Switch"   off
    sw  "Left Output Mixer PCM Playback Switch"   on
    sw  "Right Output Mixer PCM Playback Switch"  on
    # sciezki obejscia: wejscie -> wyjscie. Przy wlaczeniu wlasny sygnal wraca na linie (echo)
    sw  "Left Output Mixer Boost Bypass Switch"   off
    sw  "Right Output Mixer Boost Bypass Switch"  off
    sw  "Left Output Mixer LINPUT3 Switch"        off
    sw  "Right Output Mixer RINPUT3 Switch"       off

    echo "[nagrywanie]"
    # tylko RINPUT1 -> PGA -> ADC (prawy kanal)
    sw  "Right Boost Mixer RINPUT1 Switch"  on
    sw  "Right Boost Mixer RINPUT2 Switch"  off
    sw  "Right Boost Mixer RINPUT3 Switch"  off
    sw  "Right Input Mixer Boost Switch"    on
    sw  "Left Boost Mixer LINPUT1 Switch"   off
    sw  "Left Boost Mixer LINPUT2 Switch"   off
    sw  "Left Boost Mixer LINPUT3 Switch"   off
    sw  "Left Input Mixer Boost Switch"     off
    sw  "Capture Switch"                    off,on      # lewy wyciszony, prawy wlaczony
    vol "Capture Volume"                    0 "$PGA_VOL"
    vol "ADC PCM Capture Volume"            0 "$ADC_VOL"
    sw  "ADC High Pass Filter Switch"       on          # usuwa skladowa stala
    sw  "ALC Function"                      Off         # AGC zniekszalcaloby sygnal
    sw  "Noise Gate Switch"                 off

    if [ "$FAILED" -gt 0 ]; then
        echo
        echo "$FAILED ustawien sie nie powiodlo. Nazwy kontrolek w Twoim sterowniku sprawdzisz:"
        echo "  amixer -c $CARD contents | grep -i name"
    else
        echo "Gotowe."
    fi
}

do_show() {
    for n in "Playback Volume" "Headphone Playback Volume" "Capture Volume" "Capture Switch" \
             "ADC PCM Capture Volume" "Right Boost Mixer RINPUT1 Switch" "Right Input Mixer Boost Switch" \
             "Right Output Mixer PCM Playback Switch" "Right Output Mixer Boost Bypass Switch" \
             "ALC Function" "Noise Gate Switch"; do
        printf '%-42s ' "$n"
        amixer -c "$CARD" cget name="$n" 2>/dev/null | sed -n 's/^ *: values=//p' | head -n1 \
            || echo "?"
    done
}

case "${1:-setup}" in
    setup) do_setup ;;
    show)  do_show ;;
    tone)
        F="${2:-1000}"
        AMP="${AMP:-0.8}"        # amplituda cyfrowa 0..1 (zapas przed przesterowaniem DAC)
        echo "Ciagly sinus ${F} Hz na prawym kanale (Ctrl+C konczy). Mierz Vpp na HEADPHONE_R."
        if command -v sox >/dev/null; then
            # nieskonczony strumien: sox generuje, aplay gra bez konca; lewy kanal cichy
            sox -q -n -r 48000 -b 16 -c 2 -t wav - synth sine "$F" remix 0 1 vol "$AMP" \
                | aplay -q -D "plughw:${CARD}"
        else
            # bez sox: python3 generuje bez konca surowe probki, aplay gra je bez przerw
            # (speaker-test w trybie sine gra kanaly po kolei z przerwami - nie uzywac)
            python3 -u - "$F" "$AMP" <<'PY' | aplay -q -D "plughw:${CARD}" -t raw -f S16_LE -r 48000 -c 2
import sys, math, struct
f, amp, rate = round(float(sys.argv[1])), float(sys.argv[2]), 48000
# blok dokladnie 1 s = f pelnych okresow (f calkowite), wiec powtarzany bez skoku fazy;
# liczony raz, wiec nie obciaza Raspberry
buf = b''.join(struct.pack('<hh', 0, int(32767 * amp * math.sin(2 * math.pi * f * i / rate)))
               for i in range(rate))
out = sys.stdout.buffer
while True:
    out.write(buf)
    out.flush()
PY
        fi
        ;;
    rec)
        S="${2:-5}"
        OUT="/tmp/wm8960_rec.wav"
        arecord -D "plughw:${CARD}" -f S16_LE -r 48000 -c 2 -d "$S" "$OUT" || exit 1
        echo "Zapisano $OUT"
        if command -v sox >/dev/null; then
            sox "$OUT" -n remix 2 stat 2>&1 | grep -E "Maximum amplitude|Minimum amplitude|RMS     amplitude"
            echo "(Maximum amplitude bliskie 1.0 = przesterowanie; RMS ponizej ok. 0.01 = za cicho)"
        else
            echo "Zainstaluj sox (sudo apt install sox), aby zobaczyc amplitude szczytowa."
        fi
        ;;
    store) sudo alsactl store ;;
    *) sed -n '2,19p' "$0"; exit 1 ;;
esac
