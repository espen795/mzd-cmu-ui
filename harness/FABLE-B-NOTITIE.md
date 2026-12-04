# Fable-B (2026-12-03): impact op de inject-harnas-checks

`docs/designs/FABLE-B2-AANPAK-HOLISTISCH-2026-12-03.md` verandert de uib2-kopie naar **statisch B2
met vangnet**: `MainMenuCtrl.js` is een gegenereerd bestand (origineel v74 + B2 + keuzefunctie),
`MainMenuCtrl.css` = B2-CSS (+statusbalk/SBN), `MainMenuCtrl-orig.css` = origineel, en
`systemApp.js` bevat statische `_oemplusB2Note` + 4 aanroepen + een nieuw autostart-blok.
`OemplusInject.js` is verkleind: geen home-CSS, geen constructorwissel, geen B2-laden, geen
systemApp-haken meer - alleen submenu's/SBN/Terminal/Rit/TPMS/eco-paneel. "B2 aan/uit" werkt via
de vlag `window.OemplusB2Off` (gelezen door de keuzefunctie in het statische MainMenuCtrl.js).

## Wat dit betekent voor de harnas-scripts (NIET gedraaid in deze change)

De harnas-suites (`run_inject.py`, `run_v15_inject.py`, `checks_p1.py`, `run_v15_*.py`) testen de
**runtime-injectie in een draaiende stock-GUI** (root-stock boot + mount van root-inject halverwege).
Dat pad bestaat in de uib2-kopie niet meer: daar laadt de framework het statische bestand zelf.
De suites blijven geldig voor de **inject-proefkopie** (mount over een draaiende v74, zonder uib2),
waar OemplusInject nog steeds het eco-paneel + submenu's doet, maar de volgende checks zijn nu
verouderd/aanpassing nodig:

- `run_inject.py` / `run_v15_inject.py`:
  - checks 4/5/5b/6/7/8-13 meten `b2On`/`b2Off` met constructorwissel, home-CSS-wissel
    (`orgCss`/`b2Css`/`sbCss`/`sbnCss`-links), `loadB2Ctor` (404/timeout/te-laat), `guardedCtor`
    fallback en `status()`-velden `ctor`/`b2Loaded`/`cssOn`/`liveB2`/`b2Errors`/`regHooked`.
    Na Fable-B: `b2On(cb)` wist alleen `window.OemplusB2Off` en zet het runtime-deel aan;
    `b2Off()` zet de vlag; home-CSS/constructor zit in het statische bestand. Deze checks moeten
    herwerkt worden naar: vlag + `status().b2Off/lastHome/ctor`, en de home-gerelateerde
    fallback-checks (8-13) gaan voortaan via `guard-v2/tests/b2-static-node-test.js` (die laadt
    het ECHT samengevoegde bestand in een vm). De submenu/SBN/Terminal/Rit/TPMS-checks (H1-H9)
    blijven ongewijzigd.
  - `home_is_original()`/`HOME_JS` verwijst naar `MainMenuCtrl-oemplusb2.css`-link; in de
    uib2-kopie heet de B2-CSS `MainMenuCtrl.css` en het origineel `MainMenuCtrl-orig.css`.
- `checks_p1.py`: alleen submenu-gerelateerd (`subOn`, `OemplusB2`, B2Sub-links, H1-H9) - blijft
  werken; `b2On`/`b2Off`-aanroepen werken nog (vlag + runtime), maar de home-weergave van die
  suites is de inject-proefkopie, niet de uib2-kopie.

## Wat WEL groen is geverifieerd voor Fable-B (2026-12-03)

- `guard-v2/tests/b2-static-node-test.js`: 64 PASS / 0 FAIL (fixronde o@m 2026-12-03: scenario's a-i incl. B1/B2/B3/B4/B6/B7, T1-T4; op oude commit 6d7022bd: 16 FAIL) - laadt het echte gegenereerde
  `overlay/apps/system/controls/MainMenu/js/MainMenuCtrl.js` in een vm met mock framework/log/DOM;
  scenario's a-f uit het Fable-testplan + autostart-blok (g).
- `ui-oemplus-inject-v2.0/tools/check_presto.py`: RESULTAAT OK (10 JS, 14 CSS; acorn ES5-parse OK
  op het samengevoegde MainMenuCtrl.js, systemApp.js en OemplusInject.js; origineel-deel
  byte-gelijk aan v74-dump min laatste regel; MainMenuCtrl-orig.css byte-gelijk aan v74).
- `guard-v2/tests/run-bb119-tests.sh`: 52 scenario's OK / 0 FAIL, tests **PASS=207 FAIL=0**
  (inclusief uib2_mount/uib2_full_tree met de md5's; fixronde o@m 2026-12-03: MainMenuCtrl.js `66739237...`,
  MainMenuCtrl.css `c3f87aaf...` (ongewijzigd), MainMenuCtrl-orig.css `84071812...` (ongewijzigd),
  systemApp.js `8a2247e1...`, OemplusInject.js `5c1efc33...`).
- generator reproduceerbaar: `make_overlay.py` twee keer draaien = zelfde md5's.
