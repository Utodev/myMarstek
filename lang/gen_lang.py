#!/usr/bin/env python3
"""Genera src/langdata.inc desde lang/translations.tsv y comprueba que todas las
claves Tr('...') del código tienen traducción.

TSV (UTF-8, separado por tabuladores, cabecera): es en fr it de nl ro pt gl ca eu
Uso: python3 lang/gen_lang.py
"""
import csv, re, sys, pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
COLS = ['en', 'es', 'fr', 'it', 'de', 'nl', 'ro', 'pt', 'gl', 'ca', 'eu']   # orden de TLangCode

def pas(s):
    return "'" + s.replace("'", "''") + "'"

rows = []
with open(ROOT / 'lang' / 'translations.tsv', encoding='utf-8', newline='') as f:
    rd = csv.DictReader(f, delimiter='\t', quoting=csv.QUOTE_NONE)
    for r in rd:
        rows.append({c: (r.get(c) or '').replace('\\n', '\n') for c in COLS})

keys = {r['es'] for r in rows}
errors = 0
# claves usadas en el código
used = set()
for p in list((ROOT / 'src').glob('*.pas')) + [ROOT / 'myMarstek.lpr']:
    txt = p.read_text(encoding='utf-8')
    for m in re.finditer(r"Tr\('((?:[^']|'')*)'\)", txt):
        used.add(m.group(1).replace("''", "'"))
for k in sorted(used - keys):
    print('FALTA traducción:', repr(k)); errors += 1
for k in sorted(keys - used):
    print('aviso: clave sin uso:', repr(k))
for r in rows:
    for c in COLS:
        if not r[c]:
            print(f'FALTA {c}:', repr(r['es'])); errors += 1
        # mismos marcadores de formato
        if re.findall(r'%[-.0-9]*[sdfx%]', r[c]) != re.findall(r'%[-.0-9]*[sdfx%]', r['es']):
            print(f'MARCADORES distintos en {c}:', repr(r['es']), '->', repr(r[c])); errors += 1

out = ['{ Generado por lang/gen_lang.py desde lang/translations.tsv: no editar a mano }',
       'const',
       f'  LangTable: array[0..{len(rows)-1}] of array[TLangCode] of string = (']
for i, r in enumerate(rows):
    vals = []
    for c in COLS:
        parts = r[c].split('\n')
        vals.append(' + LineEnding + '.join(pas(x) for x in parts) if len(parts) > 1 else pas(r[c]))
    out.append('    (' + ', '.join(vals) + ')' + (',' if i < len(rows) - 1 else ''))
out.append('  );')
(ROOT / 'src' / 'langdata.inc').write_text('\n'.join(out) + '\n', encoding='utf-8')
print(f'{len(rows)} entradas, {len(used)} claves usadas, {errors} errores')
sys.exit(1 if errors else 0)
