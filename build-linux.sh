#!/usr/bin/env bash
# Compila la versión Linux de myMarstek (x86_64, GTK2) desde WSL o cualquier Linux.
# Resultado: bin/linux/myMarstek (unidades compiladas en lib/x86_64-linux).
#
# Requisitos (Debian/Ubuntu/WSL):  sudo apt install lazarus libgtk2.0-dev
#   (instala fpc, lcl y lcl-gtk2). Para Qt5: MYMARSTEK_WS=qt5 y sudo apt install lcl-qt5 libqt5pas-dev
#
# Uso:  ./build-linux.sh            compilación incremental
#       ./build-linux.sh -B         recompilar todo
#       MYMARSTEK_WS=qt5 ./build-linux.sh
# Ejecutar en WSL:  bin/linux/myMarstek   (necesita WSLg; el icono de bandeja depende del entorno)
set -euo pipefail
cd "$(dirname "$(readlink -f "$0")")"

if ! command -v lazbuild >/dev/null 2>&1; then
  echo "No se encuentra lazbuild. Instálalo con: sudo apt install lazarus libgtk2.0-dev" >&2
  exit 1
fi

WS="${MYMARSTEK_WS:-gtk2}"

# regenerar las traducciones si el TSV es más nuevo que langdata.inc
if [ lang/build_tsv.py -nt src/langdata.inc ] || [ lang/translations.tsv -nt src/langdata.inc ]; then
  python3 lang/build_tsv.py && python3 lang/gen_lang.py
fi

lazbuild --bm=Linux --ws="$WS" "$@" myMarstek.lpi
echo
echo "OK: $(pwd)/bin/linux/myMarstek ($(file -b bin/linux/myMarstek | cut -d, -f1-2))"
