#!/usr/bin/env python3
"""make_overlay.py (HOST) -- bouwt ui-oemplus-inject-v1.5/overlay/ uit:
  * v74-dump (stock/v74/jci/gui): 4 ecoenergy-templates, byte-exact patched (2 insertions)
  * src/OemplusInject.{js,css}                       -> apps/ecoenergy/oemplus/
  * v1.2 B2-bestanden (DEZE map, overlay-src/apps/... en overlay-src/common/...):
      MainMenuCtrl-oemplusb2.js/.css (v1.2+fixes: SBN-reservering bovenin, seed uit systemApp-cache, B1/B2/B3)
      StatusBarCtrl-oemplusb2.css  (B2-blok onder body.OemplusB2Home; SBN blijft zichtbaar)
      SbnCtrl-oemplusb2.css        (v1.2: B2-stijl voor de SBN-banner, fail-visible)
      images/b2/*.png (overlay-src) -> apps/system/controls/MainMenu/images/b2/
  * v1.3 / P0: common/oemplusb2/css/B2Sub-00-base.css + common/oemplusb2/images/*.png (uit overlay-src/common/oemplusb2/)
  * B2 MainMenuCtrl.js/.css come from this repo's overlay-src/ (own copies, earlier versions stay untouched).
  Stock v74 files in the test copy: only the 4 templates + the generated MainMenu/systemApp files are replaced; the rest is NEW.
  Schrijft ORIGINAL-MD5.txt, OVERLAY-MD5.txt, SHA256SUMS. Eist dat de v74-dump de CMU-md5 heeft (MD5SUMS.cmu).
"""
import os, re, sys, glob, shutil, hashlib

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
MZD = ROOT  # public repo: own CMU dumps live in <repo>/stock/
V74 = os.path.join(MZD, "stock/v74/jci/gui")
CMU_MD5 = os.path.join(MZD, "stock/v74/MD5SUMS.cmu")
SRCB2 = os.path.join(ROOT, "overlay-src")          # v1.2: aangepaste B2 MainMenu/StatusBar/Sbn bestanden
OUT = os.path.join(ROOT, "overlay")

TEMPLATES = ["FuelConsumption", "EcoStatus", "EcoFlow", "EcoEffect"]

HOOK_CTOR = b"    /* OEMPLUS-INJECT v2.3 */ try { OemplusInjectHook(this); } catch (eOemplusInject) { }\r\n"
HOOK_FILE = (
    b"/* OEMPLUS-INJECT v2.3 (2026-12-04): laadt eenmalig apps/ecoenergy/oemplus/OemplusInject.js (B2-keuzepaneel) en hangt\r\n"
    b" * het paneel aan dit eco-template. Runtime-fouten in de haak (try/catch) laten het eco-scherm ongemoeid;\r\n"
    b" * een laad-/parsefout van dit bestand zelf niet (State Timeout -> reset, zie README). */\r\n"
    b"function OemplusInjectHook(tmpl)\r\n"
    b"{\r\n"
    b"    try\r\n"
    b"    {\r\n"
    b"        if (window.OemplusInject && window.OemplusInject.attach)\r\n"
    b"        {\r\n"
    b"            window.OemplusInject.attach(tmpl);\r\n"
    b"        }\r\n"
    b"        else\r\n"
    b"        {\r\n"
    b"            window.OemplusInjectPending = tmpl;\r\n"
    b"        }\r\n"
    b"    }\r\n"
    b"    catch (e) { }\r\n"
    b"}\r\n"
    b"try\r\n"
    b"{\r\n"
    b"    if (!window.OemplusInject && !window.OemplusInjectLoading)\r\n"
    b"    {\r\n"
    b"        window.OemplusInjectLoading = true;\r\n"
    b"        utility.loadCss(\"apps/ecoenergy/oemplus/OemplusInject.css\");\r\n"
    b"        utility.loadScript(\"apps/ecoenergy/oemplus/OemplusInject.js\");\r\n"
    b"    }\r\n"
    b"}\r\n"
    b"catch (eOemplusInject) { }\r\n"
    b"\r\n"
)

def md5(p):
    return hashlib.md5(open(p, "rb").read()).hexdigest()

def sha256(p):
    return hashlib.sha256(open(p, "rb").read()).hexdigest()

def cmu_md5s():
    d = {}
    for line in open(CMU_MD5, encoding="utf-8", errors="replace"):
        m = re.match(r"([0-9a-f]{32})\s+\*?(.+)$", line.strip())
        if m:
            p = m.group(2)
            p = re.sub(r"^(\./)?(jci/gui/|/jci/gui/)?", "", p)
            d[p] = m.group(1)
    return d

def patch_template(name, data):
    nl = b"\r\n" if b"\r\n" in data else b"\n"
    hook_ctor = HOOK_CTOR.replace(b"\r\n", nl)
    hook_file = HOOK_FILE.replace(b"\r\n", nl)
    m = re.search(rb"function " + name.encode() + rb"Tmplt\s*\([^)]*\)\s*\{", data)
    if not m:
        raise SystemExit("constructor niet gevonden in " + name)
    # eerste regel die alleen '}' bevat na de constructor-kop = einde constructor
    m2 = re.compile(rb"(^|\n)\}[ \t]*\r?\n").search(data, m.end())
    if not m2:
        raise SystemExit("einde constructor niet gevonden in " + name)
    pos = m2.start() + (1 if data[m2.start():m2.start() + 1] == b"\n" else 0)
    data = data[:pos] + hook_ctor + data[pos:]
    idx = data.rfind(b"framework.registerTmpltLoaded(")
    if idx < 0:
        raise SystemExit("registerTmpltLoaded niet gevonden in " + name)
    data = data[:idx] + hook_file + data[idx:]
    return data

# ---------------------------------------------------------------------------
# Fable-B (2026-12-03, docs/designs/FABLE-B2-AANPAK-HOLISTISCH-2026-12-03.md):
# bouwstap voor het STATISCHE B2-home in de uib2-kopie.
#   1. apps/system/controls/MainMenu/js/MainMenuCtrl.js  = gegenereerd: origineel v74 (zonder
#      laatste regel) + B2 (zonder laatste regel) + MainMenuCtrl-selector.js, elk verpakt in een
#      IIFE die de gedeclareerde MainMenuCtrl teruggeeft (hernoemen overbodig; bron blijft
#      byte-gelijk aan zijn bron op de laatste regel na).
#   2. apps/system/controls/MainMenu/css/MainMenuCtrl.css      = B2-CSS + statusbalk/SBN-regels
#   3. apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css = origineel v74 CSS (terugval)
#   4. apps/system/js/systemApp.js = gui-early-patch + statische _oemplusB2Note + 4 aanroepen
#      + nieuw OEMPLUS-B2-AUTOSTART-blok (wacht op system-app, laadt OemplusInject, apply()).
# De generator WEIGERT bij een verkeerde md5 van het origineel of een onverwachte laatste regel.
# ---------------------------------------------------------------------------

MM_REL = "apps/system/controls/MainMenu/js/MainMenuCtrl.js"
MM_CSS_REL = "apps/system/controls/MainMenu/css/MainMenuCtrl.css"
MM_CSS_ORG_REL = "apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css"
MM_CSS_B2_REL = "apps/system/controls/MainMenu/css/MainMenuCtrl-oemplusb2.css"
SB_CSS_REL = "common/controls/StatusBar/css/StatusBarCtrl-oemplusb2.css"
SBN_CSS_REL = "common/controls/Sbn/css/SbnCtrl-oemplusb2.css"
SYSAPP_REL = "apps/system/js/systemApp.js"
REG_LAST = b'framework.registerCtrlLoaded("MainMenuCtrl");'

def _strip_last_reg(data, label):
    """Verwijder de laatste regel (registerCtrlLoaded) van een bronbestand; weiger bij verrasching."""
    if not data.rstrip(b"\r\n").endswith(REG_LAST):
        raise SystemExit("%s: laatste regel is niet de verwachte registerCtrlLoaded-regel" % label)
    stripped = data.rstrip(b"\r\n")
    # de regel zelf (plus preceding lege regel-line) eraf: we snijden op de laatste occurrence
    idx = stripped.rfind(REG_LAST)
    head = stripped[:idx].rstrip(b"\r\n") + b"\n"
    return head

def build_mainmenu_merged():
    """Genereer het samengevoegde MainMenuCtrl.js (uib2-kopie). Weigert bij verkeerde md5."""
    cmu = cmu_md5s()
    orig = os.path.join(V74, MM_REL)
    b2 = os.path.join(SRCB2, "apps/system/controls/MainMenu/js/MainMenuCtrl-oemplusb2.js")
    sel = os.path.join(SRCB2, "apps/system/controls/MainMenu/js/MainMenuCtrl-selector.js")
    if cmu.get(MM_REL) and cmu[MM_REL] != md5(orig):
        raise SystemExit("v74-dump wijkt af van CMU-md5: " + MM_REL + " (dump " + md5(orig) + " != CMU " + cmu.get(MM_REL, "?") + ")")
    o = open(orig, "rb").read()
    b = open(b2, "rb").read()
    s = open(sel, "rb").read()
    if not s.rstrip(b"\r\n").endswith(REG_LAST):
        raise SystemExit("MainMenuCtrl-selector.js: laatste regel is niet de registerCtrlLoaded-regel")
    nl = b"\r\n" if b"\r\n" in o else b"\n"
    o_head = _strip_last_reg(o, "origineel v74 " + MM_REL)
    b_head = _strip_last_reg(b, "B2 MainMenuCtrl-oemplusb2.js")
    sel_body = s.rstrip(b"\r\n")[:-len(REG_LAST)].rstrip(b"\r\n") + b"\n"
    # selector-omulsel eindigt NIET meer op de register-regel; die staat in de footer
    out = (b"/* OEMPLUS-B2 STATISCH (Fable-B, 2026-12-03): dit bestand is gegenereerd door tools/make_overlay.py.\n"
           b" * Bronnen: origineel v74 " + MM_REL.encode() + b" (md5 " + md5(orig).encode() + b", CMU-gecontroleerd),\n"
           b" * B2 MainMenuCtrl-oemplusb2.js (md5 " + md5(b2).encode() + b") en MainMenuCtrl-selector.js (keuzefunctie met vangnet).\n"
           b" * Origineel en B2 zitten elk in een IIFE; de keuzefunctie bouwt B2 en valt bij elke B2-fout\n"
           b" * terug op het origineel. Niet handmatig bewerken: bron wijzigen + make_overlay.py opnieuw draaien. */\n"
           b"\n"
           b"var MainMenuCtrlOrig = (function ()\n{\n")
    out += o_head + nl
    out += (b"    return MainMenuCtrl;\n"
            b"})();\n"
            b"\n"
            b"/* B6 (o@m fixronde): de B2-IIFE in try/catch: een runtime-fout tijdens het LADEN van het\n"
            b" * B2-deel (geen syntaxfout) mag het hele bestand niet breken; MainMenuCtrlB2 wordt dan null\n"
            b" * en de keuzefunctie valt terug op het origineel. Het B2-deel zelf blijft byte-gelijk. */\n"
            b"var MainMenuCtrlB2 = (function ()\n{\n"
            b"    try\n    {\n")
    out += b_head + nl
    out += (b"    return MainMenuCtrl;\n"
            b"    }\n"
            b"    catch (eB2Load) { return null; }\n"
            b"})();\n"
            b"\n")
    out += sel_body + nl
    out += REG_LAST + nl
    return out

def build_systemapp_uib2(ge_data):
    """gui-early-patch + statische _oemplusB2Note + 4 aanroepen + nieuw autostart-blok."""
    cmu = cmu_md5s()
    stock = os.path.join(V74, SYSAPP_REL)
    if cmu.get(SYSAPP_REL) and cmu[SYSAPP_REL] != md5(stock):
        raise SystemExit("v74-dump wijkt af van CMU-md5: " + SYSAPP_REL)
    note = open(os.path.join(SRCB2, "apps/system/js/systemApp-b2-note.js"), "rb").read()
    auto = open(os.path.join(SRCB2, "apps/system/js/systemApp-uib2-autostart.js"), "rb").read()
    nl = b"\r\n" if b"\r\n" in ge_data else b"\n"
    def to_nl(d):
        return d.replace(b"\r\n", b"\n").replace(b"\n", nl)
    data = ge_data
    # 1. oude autostart-blok (als die er al in zit) verwijderen: marker tot einde bestand
    marker = b"/* OEMPLUS-B2-AUTOSTART"
    i = data.find(marker)
    if i >= 0:
        data = data[:i].rstrip(b"\r\n") + nl
    # 2. _oemplusB2Note-prototype invoegen voor de eerste handler-sectie
    anchor = b"systemApp.prototype._StatusPhoneCallMsgHandler"
    j = data.find(anchor)
    if j < 0:
        raise SystemExit("systemApp: anchor _StatusPhoneCallMsgHandler niet gevonden")
    data = data[:j] + to_nl(note) + nl + data[j:]
    # 3. vier aanroepen: direct na elke OEMPLUS-B2-aanroep-anker in de handlers
    calls = [
        (b"systemApp.prototype._StatusUpdateNotificationsHandler = function(msg)" + nl + b"{" + nl,
         b'    this._oemplusB2Note("StatusUpdateNotifications", msg); /* OEMPLUS-B2 */\n'),
        (b"systemApp.prototype._StatusUpdateAudioSourceMsgHandler = function(msg)" + nl + b"{" + nl,
         b'    this._oemplusB2Note("StatusUpdateAudioSource", msg); /* OEMPLUS-B2 */\n'),
        # W10 (o@m, fixronde B2 v2.1): GEEN _lastAudioSource-regel meer -- de fallback in de Ent-seed kon nooit
        # draaien (het bericht staat al in sys._oemplusB2Data op het moment dat de regel zou lopen, dus de seed
        # draait sowieso niet). Lege info-panelen worden live onderzocht (zie wijzigingsdoc sectie 4).
        (b"systemApp.prototype._StatusUpdateMissedCallCountMsgHandler = function(msg)" + nl + b"{" + nl,
         b'    this._oemplusB2Note("StatusUpdateMissedCallCount", msg); /* OEMPLUS-B2 */\n'),
        (b"systemApp.prototype._StatusUpdateSchedMaintHandler = function(msg)" + nl + b"{" + nl,
         b'    this._oemplusB2Note("StatusUpdateSchedMaint", msg); /* OEMPLUS-B2 */\n'),
    ]
    for anchor_fn, call in calls:
        k = data.find(anchor_fn)
        if k < 0:
            raise SystemExit("systemApp: handler-anchor niet gevonden: " + anchor_fn.decode().split("\n")[0])
        pos = k + len(anchor_fn)
        data = data[:pos] + to_nl(call) + data[pos:]
    # 3b. v2.3 (live 12-04): eigen Applicaties-items (Wissel UI, Rit) in de STOCK _menuItemSelectCallback zelf
    #     afhandelen -- live bereikte een tik deze functie (GUICORE "Unrecognized system event (1508)") i.p.v. een
    #     wrapper. Nooit ons eigen event naar MMUI; afhandeling in OemplusInject.onStockSelect (als geladen).
    sel_anchor = b"    framework.sendEventToMmui(this.uiaId, appData.mmuiEvent, {}, params.fromVui);" + nl + b"};"
    if data.count(sel_anchor) != 1:
        raise SystemExit("systemApp: _menuItemSelectCallback-anker niet (precies 1x) gevonden")
    sel_block = (b"    // OEMPLUS-B2 v2.3: eigen items (Wissel UI / Rit) lokaal afhandelen, NOOIT naar MMUI\n"
                 b"    if (appData && (appData.appName === 'oemplusuiswap' || appData.appName === 'oemplusrit'))\n"
                 b"    {\n"
                 b"        log.info(\"OEMPLUS select stock-pad: \" + appData.appName);\n"
                 b"        try { if (window.OemplusInject && window.OemplusInject.onStockSelect) { window.OemplusInject.onStockSelect(listCtrlObj, appData, params); } else { log.info(\"OEMPLUS select: OemplusInject niet geladen\"); } }\n"
                 b"        catch (eOsel) { log.error(\"OEMPLUS select: \" + eOsel); }\n"
                 b"        return;\n"
                 b"    }\n")
    data = data.replace(sel_anchor, to_nl(sel_block) + sel_anchor)
    # 4. nieuw autostart-blok achteraan
    data = data.rstrip(b"\r\n") + nl + nl + to_nl(auto)
    return data

def build_mm_css_b2():
    """MainMenuCtrl.css in de kopie = B2-CSS + statusbalk- en SBN-regels erachter (altijd geladen;
 * die regels gelden alleen onder body.OemplusB2Home / body.OemplusB2, zie F7-opmerking in
 * SbnCtrl-oemplusb2.css: body.OemplusB2Home.OemplusB2 (0,3,1) wint op home ongeacht laadvolgorde)."""
    b2 = open(os.path.join(SRCB2, MM_CSS_B2_REL), "rb").read()
    sb = open(os.path.join(SRCB2, SB_CSS_REL), "rb").read()
    sbn = open(os.path.join(SRCB2, SBN_CSS_REL), "rb").read()
    nl = b"\r\n" if b"\r\n" in b2 else b"\n"
    def to_nl(d):
        return d.replace(b"\r\n", b"\n").replace(b"\n", nl)
    out = (b"/* OEMPLUS-B2 STATISCH (Fable-B, 2026-12-03): dit bestand is gegenereerd door tools/make_overlay.py.\n"
           b" * = MainMenuCtrl-oemplusb2.css + StatusBarCtrl-oemplusb2.css + SbnCtrl-oemplusb2.css. Het origineel\n"
           b" * v74 staat als MainMenuCtrl-orig.css in deze map (terugval van de keuzefunctie in MainMenuCtrl.js).\n"
           b" * De statusbalk-/SBN-regels gelden alleen onder body.OemplusB2Home / body.OemplusB2, dus ze mogen\n"
           b" * altijd geladen zijn (geen afhankelijkheid van laadvolgorde; zie F7 in SbnCtrl-oemplusb2.css). */\n"
           b"\n")
    out += to_nl(b2).rstrip(b"\r\n") + nl + nl + to_nl(sb).rstrip(b"\r\n") + nl + nl + to_nl(sbn)
    return out

def main():
    cmu = cmu_md5s()
    if os.path.isdir(OUT):
        shutil.rmtree(OUT)
    os.makedirs(OUT)
    replaced, new = [], []

    for t in TEMPLATES:
        rel = "apps/ecoenergy/templates/%s/js/%sTmplt.js" % (t, t)
        src = os.path.join(V74, rel)
        if cmu.get(rel) and cmu[rel] != md5(src):
            raise SystemExit("v74-dump wijkt af van CMU-md5: " + rel)
        if not cmu.get(rel):
            print("let op: geen CMU-md5 voor " + rel + " (dump-md5 " + md5(src) + ")")
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        open(dst, "wb").write(patch_template(t, open(src, "rb").read()))
        replaced.append((rel, md5(src)))

    def put(src, rel):
        dst = os.path.join(OUT, rel)
        os.makedirs(os.path.dirname(dst), exist_ok=True)
        shutil.copyfile(src, dst)
        if os.path.exists(os.path.join(V74, rel)):
            raise SystemExit("nieuw bestand bestaat al in v74: " + rel)
        new.append(rel)

    put(os.path.join(ROOT, "src/OemplusInject.js"), "apps/ecoenergy/oemplus/OemplusInject.js")
    put(os.path.join(ROOT, "src/OemplusLive.js"), "apps/ecoenergy/oemplus/OemplusLive.js")
    put(os.path.join(ROOT, "src/OemplusInject.css"), "apps/ecoenergy/oemplus/OemplusInject.css")
    # B2 MainMenuCtrl + StatusBar + Sbn come from SRC-B2 (this repo's overlay-src)
    put(os.path.join(SRCB2, "apps/system/controls/MainMenu/js/MainMenuCtrl-oemplusb2.js"), "apps/system/controls/MainMenu/js/MainMenuCtrl-oemplusb2.js")
    put(os.path.join(SRCB2, "apps/system/controls/MainMenu/css/MainMenuCtrl-oemplusb2.css"), "apps/system/controls/MainMenu/css/MainMenuCtrl-oemplusb2.css")
    put(os.path.join(SRCB2, "common/controls/StatusBar/css/StatusBarCtrl-oemplusb2.css"), "common/controls/StatusBar/css/StatusBarCtrl-oemplusb2.css")
    put(os.path.join(SRCB2, "common/controls/Sbn/css/SbnCtrl-oemplusb2.css"), "common/controls/Sbn/css/SbnCtrl-oemplusb2.css")
    # Fable-B (2026-12-03): in de uib2-kopie wordt MainMenuCtrl.js/CSS STATISCH vervangen (zie boven).
    # MainMenuCtrl-oemplusb2.js/.css blijven OOK als losse bronbestanden in de overlay (bron voor de
    # generator + los bruikbaar); MainMenuCtrl.js/.css worden VERVANGEN (bestaan in v74) en
    # MainMenuCtrl-orig.css is NIEUW.
    mm_merged = build_mainmenu_merged()
    rel_mm = MM_REL
    dst = os.path.join(OUT, rel_mm)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    open(dst, "wb").write(mm_merged)
    replaced.append((rel_mm, md5(os.path.join(V74, rel_mm))))
    dst = os.path.join(OUT, MM_CSS_REL)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    open(dst, "wb").write(build_mm_css_b2())
    replaced.append((MM_CSS_REL, md5(os.path.join(V74, MM_CSS_REL))))
    # MainMenuCtrl-orig.css = origineel v74 CSS (nieuw in de overlay)
    dst = os.path.join(OUT, MM_CSS_ORG_REL)
    os.makedirs(os.path.dirname(dst), exist_ok=True)
    shutil.copyfile(os.path.join(V74, MM_CSS_REL), dst)
    if os.path.exists(os.path.join(V74, MM_CSS_ORG_REL)):
        raise SystemExit("nieuw bestand bestaat al in v74: " + MM_CSS_ORG_REL)
    new.append(MM_CSS_ORG_REL)
    for png in sorted(glob.glob(os.path.join(SRCB2, "apps/system/controls/MainMenu/images/b2/*.png"))):
        put(png, "apps/system/controls/MainMenu/images/b2/" + os.path.basename(png))
    # v1.3 / P0: B2-submenu basis (BOUWPLAN.md P0) uit overlay-src/common/oemplusb2/.
    # Alleen .css, .png en .jpg landen in de overlay; de *-PLACEHOLDER.txt/README blijven in overlay-src (documentatie
    # voor de P1-P4-agents) en worden NIET naar de CMU gekopieerd.
    SUB = os.path.join(SRCB2, "common/oemplusb2")
    for css in sorted(glob.glob(os.path.join(SUB, "css/*.css"))):
        put(css, "common/oemplusb2/css/" + os.path.basename(css))
    for png in sorted(glob.glob(os.path.join(SUB, "images/*.png"))):
        put(png, "common/oemplusb2/images/" + os.path.basename(png))
    # v1.4-r2 FIX (review): P5-foto B2EcoCarPhoto_B.jpg ontbrak in overlay + bundel (alleen *.png werd
    # gekopieerd); het harnas maskeerde dat met een overlay-src-fallback. Nu ook *.jpg.
    for jpg in sorted(glob.glob(os.path.join(SUB, "images/*.jpg"))):
        put(jpg, "common/oemplusb2/images/" + os.path.basename(jpg))
    # v1.5: B2DriveView.js (paneel "Rit & rijstijl", uit ui-mockup-v1.0/rit-live/proto) + B2Sub-70-drive.css landen
    # in de overlay; OemplusInject.js laadt ze lazy bij de eerste keer openen van het paneel.
    for js in sorted(glob.glob(os.path.join(SUB, "js/*.js"))):
        put(js, "common/oemplusb2/js/" + os.path.basename(js))
    # (B2Sub-70-drive.css en B2Drive*.png zijn hierboven al meegenomen via css/*.css en images/*.png)

    # v2.0 / A11-terminal: de kopie mount OVER /jci/gui, dus apps/system/js/systemApp.js moet in de
    # overlay zitten met de gui-early-patch (Terminal-item in Applicaties; bron gui-early-v74/
    # systemApp.js.patched, md5 a9cdde3ecde4647183d1e4d6575978a7). Stock v74 = 383d7e68... -> dit is
    # een VERVANGING (net als de 4 eco-templates), gelogd in ORIGINAL-MD5.txt. Zie NOTITIE-V20.md.
    GE = os.path.normpath(os.path.join(MZD, "gui-early-v74", "systemApp.js.patched"))
    ge_md5 = md5(GE)
    if ge_md5 != "a9cdde3ecde4647183d1e4d6575978a7":
        raise SystemExit("gui-early patch md5 falsch: " + ge_md5)
    rel_ge = "apps/system/js/systemApp.js"
    stock = os.path.join(V74, rel_ge)
    if cmu.get(rel_ge) and cmu[rel_ge] != md5(stock):
        raise SystemExit("v74-dump wijkt af van CMU-md5: " + rel_ge)
    # Fable-B: systemApp.js in de kopie = gui-early-patch + statische _oemplusB2Note + 4 aanroepen
    # + nieuw OEMPLUS-B2-AUTOSTART-blok (wacht op system-app, laadt OemplusInject, apply()).
    sysapp = build_systemapp_uib2(open(GE, "rb").read())
    dst_ge = os.path.join(OUT, rel_ge)
    os.makedirs(os.path.dirname(dst_ge), exist_ok=True)
    open(dst_ge, "wb").write(sysapp)
    replaced.append((rel_ge, md5(stock)))

    with open(os.path.join(OUT, "ORIGINAL-MD5.txt"), "w") as f:
        f.write("# inject-v2.0 - originele v74-bestanden die de overlay in de proefkopie VERVANGT (bron: v74-dump = MD5SUMS.cmu).\n")
        f.write("# v2.0: apps/system/js/systemApp.js = gui-early-patch (Terminal-item), md5 a9cdde3e... (stock 383d7e68...).\n")
        f.write("# Fable-B (2026-12-03): + MainMenuCtrl.js/.css vervangen (statisch B2 + vangnet; zie build_mainmenu_merged)\n")
        f.write("#   en systemApp.js = gui-early + _oemplusB2Note (statisch) + 4 aanroepen + nieuw OEMPLUS-B2-AUTOSTART.\n")
        f.write("# Pad relatief t.o.v. /data_persist/oemplus-test/gui.\n")
        for rel, m in replaced:
            f.write("%s  %s\n" % (m, rel))
        f.write("# Nieuwe bestanden (bestaan niet in v74):\n")
        for rel in new:
            f.write("#NEW %s\n" % rel)
    files = sorted(replaced and [r for r, _ in replaced] + new)
    with open(os.path.join(OUT, "OVERLAY-MD5.txt"), "w") as f:
        for rel in files:
            f.write("%s  %s\n" % (md5(os.path.join(OUT, rel)), rel))
    with open(os.path.join(OUT, "SHA256SUMS"), "w") as f:
        for rel in files:
            f.write("%s  %s\n" % (sha256(os.path.join(OUT, rel)), rel))
    print("overlay: %d vervangen, %d nieuw -> %s" % (len(replaced), len(new), OUT))

if __name__ == "__main__":
    main()
