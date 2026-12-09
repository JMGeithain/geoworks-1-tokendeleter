#!/usr/bin/env python3
"""Nachbearbeitung fuer Token Deleter (pcgeos-1-sdk-v2, ensemble12):
macht aus der GenView des SDK eine Ansicht mit senkrechter Bildlaufleiste.

Die View ist Chunk 0x28 im Interface-Block (Ressource 3). Geaendert werden
nur Woerter innerhalb der vorhandenen Instanzdaten (gleiche Groesse):
  +0x2e  0x8010  Klick in die Ansicht holt den Tastaturfokus zurueck
  +0x30  0x8000  senkrecht scrollbar (Byte 0x31 = 0x80), waagerecht nicht
  +0x3a/+0x3c    Scroll-Schritt = Zeilenhoehe der Token-Zeilen
Die Dokumentgroesse meldet das Programm selbst (MSG 0x421F).
Gleiche Werte wie beim Translator (JMGeithain/geoworks-1-translator).

Aufruf: scrollview.py in.geo out.geo [schritt]
"""
import struct, sys

def w(b, o): return struct.unpack_from('<H', b, o)[0]

src, dst = sys.argv[1], sys.argv[2]
step = int(sys.argv[3]) if len(sys.argv) > 3 else 62
raw = bytearray(open(src, 'rb').read())
if raw[:4] != bytes.fromhex('c745cf53'):
    sys.exit('keine GEOS-1-Datei: %s' % src)
nres, nimp, nexp = w(raw, 0x118), w(raw, 0x114), w(raw, 0x112)
ra = 0x120 + 14 * nimp + 4 * nexp
if nres < 5:
    sys.exit('unerwarteter Aufbau: %d Ressourcen' % nres)
size = w(raw, ra + 2 * 3)
pos = struct.unpack_from('<I', raw, ra + 2 * nres + 4 * 3)[0]
blk = raw[pos:pos + size]
view = w(blk, 0x28)                      # Chunk-Handle 0x28 -> Offset
if w(blk, view + 2) != 75:               # Klassen-Nummer GenViewClass
    sys.exit('Chunk 0x28 ist keine GenView')
if w(blk, view + 0x2e) != 0x8000 or w(blk, view + 0x3a) != 10:
    sys.exit('View-Daten weichen vom SDK ab - Annahme verletzt')
for off, val in ((0x2e, 0x8010), (0x30, 0x8000), (0x3a, step), (0x3c, step)):
    struct.pack_into('<H', raw, pos + view + off, val)
open(dst, 'wb').write(raw)
print('%s: Bildlaufleiste eingebaut (Schritt %d)' % (dst, step))
