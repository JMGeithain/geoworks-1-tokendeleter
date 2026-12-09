# Token Deleter für GeoWorks 1

Zeigt die Token-Datenbank (`SYSTEM\TOKEN.DB`) von GeoWorks 1 (getestet mit GeoWorks 1.28 / Ensemble 1.2) als Icon-Raster an und löscht einzelne Einträge. Geschrieben in 8086-Assembler mit dem [pcgeos-1-sdk-v2](https://github.com/dnesbitt142/pcgeos-1-sdk-v2). Vorbild ist der gemeinfreie Token Deleter von Marcus Groeber aus PC/GEOS 2 / FreeGEOS.

- echtes GeoWorks-Fenster mit Bildlaufleiste (auch Mausrad, Bild auf/ab), feste Kopfzeile, nutzt bildschirmfüllend die ganze Breite
- Klick oder Pfeiltasten wählen ein Token (die Ansicht rollt mit), **Entf** löscht nach Rückfrage
- Löscht genau den gewählten Eintrag, auch doppelte und solche, die GeoWorks selbst wegen eines Suchfehlers nicht findet (z. B. `"TIME",0` hinter `"TIME",222`)
- Erkennt Icons mit beschädigten Bilddaten (würden GeoWorks abstürzen lassen) und zeigt sie als roten Rahmen
- Packt die Icons selbst aus und lässt GeoWorks nur ungepackte Bitmaps zeichnen

Die ausführliche deutsche Anleitung, auch zum Verkleinern von `TOKEN.DB`, steht in [liesmich.txt](liesmich.txt). Das fertige Programm ist [g1tokdel.geo](g1tokdel.geo).

**Vor dem Löschen eine Sicherung von `TOKEN.DB` anlegen.**

## Selbst bauen

SDK klonen, den Patch aus `sdk-patch/icon-support.patch` anwenden (Icon- und Fenstergrößen-Unterstützung), `tokendel-asm/` nach `examples/tokendel-asm/` kopieren und bauen:

```
perl sdk.pl build --project examples/tokendel-asm
python3 tools/scrollview.py build/g1tokdel/g1tokdel.geo G1TOKDEL.GEO
```

`tools/scrollview.py` (aus diesem Repo) macht aus der GenView des SDK eine Ansicht mit senkrechter Bildlaufleiste (dieselben View-Einstellungen wie beim [Translator](https://github.com/JMGeithain/geoworks-1-translator)); die Dokumentgröße meldet das Programm selbst.

Voraussetzungen: Perl und NASM. Das Programm importiert neben `ui` auch die Bibliothek `dbase` (Protokoll 601.0); die benutzten UI- und DB-Routinen sind im Kopf von `tokendel.nasm` beschrieben.

## Lizenz

Copyright 2026 Johannes Möller

Lizenziert unter der Apache License 2.0, siehe [LICENSE](LICENSE).
