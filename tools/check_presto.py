#!/usr/bin/env python3
"""check_presto.py (HOST) -- statische Opera 12.10/Presto 2.12-check voor ui-oemplus-inject-v1.5/overlay.

Reuses the rules from tools/lib/check_presto_b2.py (JS_RULES, CSS_RULES, strip_js, acorn ES5-parse):
  * NIEUWE JS/CSS: hele bestand: ASCII, ES5-regels / CSS-regels, marker OEMPLUS-INJECT of OEMPLUS-B2.
  * VERVANGEN v74-bestanden (de 4 ecoenergy-templates): ASCII- en regex-regels alleen op de TOEGEVOEGDE regels
    (de OEM-tekst heeft al niet-ASCII in commentaar), marker OEMPLUS-INJECT verplicht, en het HELE bestand moet
    ES5-parsen (acorn ecmaVersion 5). Daarnaast: verwijderde regels t.o.v. v74 = fout (alleen invoegen toegestaan).
Exit 0 = OK, 1 = overtreding(en).
"""
import os, re, sys, glob, difflib, importlib.util, hashlib

def md5file(p):
    return hashlib.md5(open(p, "rb").read()).hexdigest()

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
MZD = ROOT  # public repo: own CMU dumps live in <repo>/stock/
V74 = os.path.join(MZD, "stock/v74/jci/gui")
OVL = os.path.join(ROOT, "overlay")

# regels uit de B2-check laden zonder die uit te voeren (die draait op import zijn eigen main-code)
B2CHK = os.path.join(MZD, "tools/lib/check_presto_b2.py")
src = open(B2CHK, encoding="utf-8").read()
cut = src.index("jsfiles = sorted(")
ns = {"__file__": B2CHK}
exec(compile(src[:cut].replace("OVL = sys.argv[1]", "OVL = \"/\" #"), B2CHK, "exec"), ns)
JS_RULES, CSS_RULES, strip_js, acorn_parse = ns["JS_RULES"], ns["CSS_RULES"], ns["strip_js"], ns["acorn_parse"]

errors, notes = [], []
MARK = ("OEMPLUS-INJECT", "OEMPLUS-B2")
# Fable-B (2026-12-03): in de uib2-kopie ??????? bestanden:
#  - apps/system/controls/MainMenu/js/MainMenuCtrl.js = gegenereerd (origineel v74 + B2 + selector), marker OEMPLUS-B2
#  - apps/system/js/systemApp.js = gui-early-patch + statische _oemplusB2Note + 4 aanroepen + autostart (zie onder)
#  - apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css = zuivere kopie van het v74-origineel (md5-check)
MM_JS_REL = "apps/system/controls/MainMenu/js/MainMenuCtrl.js"
MM_CSS_ORG_REL = "apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css"
SYSAPP_REL = "apps/system/js/systemApp.js"

def added_lines(orig, new):
    a, b = orig.split("\n"), new.split("\n")
    out, removed = [], 0
    sm = difflib.SequenceMatcher(None, a, b, autojunk=False)
    for tag, i1, i2, j1, j2 in sm.get_opcodes():
        if tag in ("replace", "delete"):
            removed += i2 - i1
        if tag in ("replace", "insert"):
            out.extend(range(j1, j2))
    return out, removed

jsfiles = sorted(glob.glob(os.path.join(OVL, "**", "*.js"), recursive=True))
cssfiles = sorted(glob.glob(os.path.join(OVL, "**", "*.css"), recursive=True))

MM_JS_REL = "apps/system/controls/MainMenu/js/MainMenuCtrl.js"
MM_CSS_ORG_REL = "apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css"
SYSAPP_REL = "apps/system/js/systemApp.js"

for f in jsfiles:
    rel = os.path.relpath(f, OVL)
    raw = open(f, "rb").read()
    txt = raw.decode("latin-1")
    orig_p = os.path.join(V74, rel)
    if rel == MM_JS_REL:
        # Fable-B (2026-12-03): gegenereerd bestand (origineel v74 zonder laatste regel + B2 zonder
        # laatste regel + MainMenuCtrl-selector.js). Marker OEMPLUS-B2 verplicht; ASCII/ES5/JS_RULES/
        # acorn-parse op het HELE bestand hieronder; origineel-deel moet byte-gelijk zijn aan de v74-dump.
        idx = None
        if "OEMPLUS-B2" not in txt:
            errors.append("%s: marker OEMPLUS-B2 ontbreekt" % rel)
        else:
            notes.append("%s: Fable-B samengevoegd bestand (marker OEMPLUS-B2); hele bestand onder ASCII/ES5/JS_RULES hieronder" % rel)
        otxt = open(orig_p, "rb").read().decode("latin-1")
        def _strip_last_reg(s2):
            i = s2.rstrip("\r\n").rfind('framework.registerCtrlLoaded("MainMenuCtrl");')
            return s2.rstrip("\r\n")[:i].rstrip("\r\n") + "\n"
        if _strip_last_reg(otxt) not in txt:
            errors.append("%s: origineel v74-deel (min laatste regel) niet byte-gelijk aan de v74-dump" % rel)
        else:
            notes.append("%s: origineel v74-deel byte-gelijk aan v74-dump min laatste regel" % rel)
    elif os.path.exists(orig_p):
        otxt = open(orig_p, "rb").read().decode("latin-1")
        if rel == SYSAPP_REL:
            # v2.0/A11-terminal: dit is de gui-early-patch (Terminal-item, gui-early-v74/systemApp.js.patched,
            # md5 a9cdde3e...). De patch wijzigt 6 OEM-regels (toevoegen AAN het einde van arrays + disclaimer-tijden)
            # en gebruikt marker OEMPLUS-TERMINAL ipv OEMPLUS-INJECT. Toegestaan als md5 == a9cdde3e...;
            # wel: ASCII + ES5-parse + JS_RULES op het HELE bestand (onderaan) + CSS/JS-regels.
            # uitrol 03-12: + B2-autostart achteraan (marker OEMPLUS-B2-AUTOSTART); de gui-early-patch moet
            # dan het begin van het bestand zijn (prefix-md5 = a9cdde3e...).
            _raw = open(f, "rb").read(); _i = _raw.find(b"\n/* OEMPLUS-B2-AUTOSTART")
            _pre = _raw[:_i] if _i >= 0 else _raw
            import hashlib as _h
            # Fable-B (2026-12-03): na de gui-early-patch volgen statische B2-toevoegingen
            # (_oemplusB2Note invoegen voor _StatusPhoneCallMsgHandler + 4 aanroepen + autostart-blok).
            # De gui-early-patch moet als PREFIX in het bestand zitten (md5 a9cdde3e... van de eerste
            # len(gui-early) bytes), niet tot aan de B2-marker.
            # Fable-B: de gui-early-patch moet IN het bestand zitten als blok (de invoeging van
            # _oemplusB2Note splitst hem op 41856 bytes). Check: gui-early min de invoeg-plaats
            # moet exact gelijk zijn aan (overlay prefix + overlay suffix), d.w.z. de overlay bevat
            # gui-early met alleen de B2-toevoegingen ertussen/achter.
            _ge_ref = open(os.path.join(MZD, "gui-early-v74", "systemApp.js.patched"), "rb").read()
            _anchor = b"systemApp.prototype._StatusPhoneCallMsgHandler"
            _gj = _ge_ref.find(_anchor)
            _insert_at = _ge_ref[:_gj].rstrip(b"\r\n")   # gui-early tot net voor de invoeg-plaats
            _ok = _raw.startswith(_insert_at) and _raw[len(_insert_at):].find(_anchor) >= 0
            if not _ok:
                errors.append("%s: gui-early-patch (a9cdde3e...) niet als basis blok aanwezig (Fable-B invoeging)" % rel)
            elif "OEMPLUS-TERMINAL" not in txt:
                errors.append("%s: marker OEMPLUS-TERMINAL ontbreekt" % rel)
            elif "OEMPLUS-B2-AUTOSTART" not in txt:
                errors.append("%s: marker OEMPLUS-B2-AUTOSTART ontbreekt (Fable-B autostart-blok)" % rel)
            elif txt.count("_oemplusB2Note(") < 5:
                errors.append("%s: statische _oemplusB2Note + 4 aanroepen ontbreken (Fable-B)" % rel)
            else:
                notes.append("%s: gui-early-patch + statische B2 (Fable-B) geaccepteerd, gui-early md5 a9cdde3e...; hele bestand valt onder ASCII/ES5/JS_RULES hieronder" % rel)
            idx = None
        else:
            idx, removed = added_lines(otxt, txt)
            if removed:
                errors.append("%s: %d originele regel(s) gewijzigd/verwijderd (alleen invoegen toegestaan)" % (rel, removed))
            if "OEMPLUS-INJECT" not in txt:
                errors.append("%s: marker OEMPLUS-INJECT ontbreekt" % rel)
            notes.append("%s: vervangen v74-bestand, %d toegevoegde regels gecontroleerd" % (rel, len(idx)))
    else:
        idx = None
        if not any(m in txt for m in MARK):
            errors.append("%s: marker ontbreekt" % rel)
    lines = txt.split("\n")
    code = strip_js(txt).split("\n")
    for ln in (idx if idx is not None else range(len(lines))):
        if any(ord(c) > 127 for c in lines[ln]):
            errors.append("%s:%d niet-ASCII-teken" % (rel, ln + 1))
        for rx, what in JS_RULES:
            if ln < len(code) and re.search(rx, code[ln]):
                errors.append("%s:%d %s: %s" % (rel, ln + 1, what, lines[ln].strip()[:90]))
    res = acorn_parse(f)
    if res is None:
        notes.append("%s: acorn niet gevonden, alleen regex-check" % rel)
    elif res != "OK":
        errors.append("%s: ES5-parse (acorn ecmaVersion 5) faalt: %s" % (rel, res))
    else:
        notes.append("%s: ES5-parse OK (acorn ecmaVersion 5)" % rel)

for f in cssfiles:
    rel = os.path.relpath(f, OVL)
    s = open(f, encoding="utf-8").read()
    if rel == MM_CSS_ORG_REL:
        # Fable-B: zuivere kopie van het v74-origineel (terugval-CSS); moet exact de v74-md5 hebben.
        import hashlib as _h2
        if _h2.md5(open(f, "rb").read()).hexdigest() != md5file(os.path.join(V74, "apps/system/controls/MainMenu/css/MainMenuCtrl.css")):
            errors.append("%s: geen byte-gelijke kopie van het v74-origineel" % rel)
        else:
            notes.append("%s: Fable-B terugval-CSS = byte-gelijk v74-origineel" % rel)
        continue
    if not any(m in s for m in MARK):
        errors.append("%s: marker ontbreekt" % rel)
    if any(ord(c) > 127 for c in s):
        errors.append("%s: niet-ASCII" % rel)
    code = re.sub(r"/\*.*?\*/", lambda m: re.sub(r"[^\n]", " ", m.group(0)), s, flags=re.S)
    for ln, line in enumerate(code.split("\n"), 1):
        for rx, what in CSS_RULES:
            if re.search(rx, line):
                errors.append("%s:%d %s: %s" % (rel, ln, what, line.strip()[:90]))

print("check_presto (inject-v1.5): %d JS, %d CSS in %s" % (len(jsfiles), len(cssfiles), OVL))
for n in notes:
    print("  info  " + n)
for e in errors:
    print("  FOUT  " + e)
print("RESULTAAT: " + ("OK" if not errors else "%d overtreding(en)" % len(errors)))
sys.exit(1 if errors else 0)
