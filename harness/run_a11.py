#!/usr/bin/env python3
"""A11 harnas (v2.0, HOST): rendert de phone-schermen VOOR (v1.5.1 images) en NA (v2.0 images)
in headless Chromium in een draaiende v74-GUI (zelfde MountHarness-mechanisme als run_p6_phone.py)
en checkt dat de hoorn-iconen nu de nieuwe B2UmpPh/B2CallIcon PNG's gebruiken.

Schermen (shots in harness/shots-a11/):
  a11-incoming-v151.png / a11-incoming-v20.png   phone/IncomingCall Style04 (2 knoppen answer/reject)
  a11-active-v151.png   / a11-active-v20.png     phone/ActiveCall (InCall2 + UMP7, incl. hangup schijf)

IMAGESET=v151 serveert de images uit ui-oemplus-inject-v1.5.1/overlay (oude streep-hoorn),
IMAGESET=v20 (default) uit DEZE v2.0 overlay (gevulde hoorn). De CSS/JS is steeds v2.0; alleen de
PNG-bytes verschillen, zodat het shot-paar puur het A11-icoon-verschil toont.

Checks:
  A11-1 t/m A11-6: per scherm computed backgroundImage van de hoorn-elementen bevat de
                  B2CallIcon_*/B2CallBtn2_*/B2UmpPhHangup_* PNG (v20) resp. dezelfde namen in v151
                  (de namen zijn gelijk; de bytes verschillen) + PNG-bytes van root-inject == v2.0
  A11-7: md5(root-inject .../B2CallIcon_Active.png) == md5(v2.0 overlay-src) != md5(v1.5.1)
  A11-8: overlay bevat apps/system/js/systemApp.js met md5 a9cdde3e... (Terminal in kopie)
  A11-9: PNG-maten hoorn-assets gelijk v1.5.1 (hitbox-invariant H1: 51x51, 58x58, 330x80, 220x80, 38x38)
  A11-10: VERSION in src/OemplusInject.js = inject-v2.0

Gebruik:  python3 harness/run_a11.py           (v20 vs v151 in een run)
Output:   harness/shots-a11/a11-*.png + harness/RESULTS-A11.json ; exit 1 bij fail.
"""
import os, sys, json, re, hashlib
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, ".."))
MZD = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
B2H = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib")
sys.path.insert(0, B2H)
import hlib
hlib.SHIM += ("\nObject.defineProperty(Element.prototype, 'currentStyle', { configurable: true,"
              " get: function(){ return getComputedStyle(this); } });\n")
from hlib import Harness

SHOTS = os.path.join(HERE, "shots-a11")
os.makedirs(SHOTS, exist_ok=True)
results = []

def check(name, ok, detail=""):
    results.append({"check": name, "ok": bool(ok), "detail": detail if isinstance(detail, (str, int, float, bool, list, dict)) else str(detail)})
    print(("PASS " if ok else "FAIL ") + name + ("  -- " + str(detail)[:260] if detail != "" else ""))

def md5(p):
    return hashlib.md5(open(p, "rb").read()).hexdigest()

class MountHarness(Harness):
    """Zelfde als run_p6_phone.MountHarness, maar de oemplusb2-images komen uit IMAGESET
    (v20 = deze overlay, v151 = de v1.5.1-overlay) zodat het voor/na-paar puur de PNG-wissel is."""
    def __init__(self, imageset):
        Harness.__init__(self, "stock")
        self.root = os.path.join(HERE, "root-stock")
        self.phase = "boot"
        self.requests = []
        self.imageset = imageset
        if imageset == "v151":
            self.imgdir = os.path.join(MZD, "ui-oemplus-inject-v1.5.1", "overlay", "common", "oemplusb2", "images")
        else:
            self.imgdir = os.path.join(ROOT, "overlay", "common", "oemplusb2", "images")
    def mount(self):
        self.root = os.path.join(HERE, "root-inject")
        self.phase = "mounted"
    def _serve(self, route):
        path = re.sub(r"^https?://[^/]+/", "", route.request.url).split("?")[0]
        self.requests.append((self.phase, path))
        fp = os.path.normpath(os.path.join(self.root, path))
        if not os.path.isfile(fp) and path.startswith("common/oemplusb2/images/"):
            fp = os.path.join(self.imgdir, os.path.basename(path))  # A11: image-wissel v151/v20
        if not os.path.isfile(fp):
            self.missing.append(path)
            return route.fulfill(status=404, body="")
        import mimetypes
        ctype = mimetypes.guess_type(fp)[0] or "application/octet-stream"
        data = open(fp, "rb").read()
        if fp.endswith(".css"):
            txt = data.decode("utf-8", "replace")
            txt = re.sub(r"-o-(transition|transform|transform-origin)\b", r"\1", txt)
            data = txt.encode(); ctype = "text/css"
        return route.fulfill(status=200, body=data, headers={"Content-Type": ctype})

def sysmsg(msgId, payload, uiaId="system"):
    return {"msgType": "msg", "uiaId": uiaId, "msgId": msgId, "params": {"payload": payload}}

def goto(h, uia, ctxt, wait=2600):
    if not h.ev("!!framework.getAppInstance('%s')" % uia):
        h.mmui({"msgType": "ctxtChg", "ctxtId": ctxt, "uiaId": uia, "params": None})
        for _ in range(25):
            h.page.wait_for_timeout(400)
            if h.ev("!!framework.getAppInstance('%s')" % uia):
                break
        h.page.wait_for_timeout(800)
    for _ in range(4):
        h.ev("framework.debug.fakeCtxtChgMsgs('%s','%s')" % (uia, ctxt))
        h.page.wait_for_timeout(wait)
        for _ in range(12):
            st = h.ev("({app: framework.getCurrentApp(), ctxt: framework.getCurrCtxtId()})")
            if isinstance(st, dict) and st.get("app") == uia and st.get("ctxt") == ctxt:
                return True
            h.page.wait_for_timeout(400)
    return False

def hide_panel(h):
    h.ev("(function(){ var p = document.querySelector('.OemplusInjPanel'); if (p) p.style.display = 'none'; })()")

DLG_JS = """() => {
  var t = framework.getAppInstance(framework.getCurrentApp())._currentContextTemplate;
  var c = t && t.dialog3Ctrl, btns = [];
  if (c) for (var k in c) { if (/^buttonCtrl_/.test(k) && c[k] && c[k].divElt) {
    btns.push({i: k, cls: c[k].divElt.getAttribute('class'),
               bg: getComputedStyle(c[k].divElt).backgroundImage}); } }
  return {app: framework.getCurrentApp(), ctxt: framework.getCurrCtxtId(),
          subCls: document.body.classList.contains('OemplusB2'), btns: btns, errors: window.__errors.slice()};
}"""

INCALL_JS = """() => {
  var t = framework.getAppInstance('phone')._currentContextTemplate;
  var c = t && t.inCall2Ctrl, out = {hasCtrl: !!c, subCls: document.body.classList.contains('OemplusB2')};
  if (!c) return out;
  function bg(sel){ var e = c.divElt.querySelector(sel); return e ? getComputedStyle(e).backgroundImage : null; }
  out.activePhone = bg('.InCall2ActivePhone');
  out.inactivePhone = bg('.InCall2InactivePhone');
  out.umpIcons = [];
  var ic = c.divElt.querySelectorAll('.Ump3CtrlButtonIcon');
  for (var i = 0; i < ic.length; i++) out.umpIcons.push({style: ic[i].getAttribute('style'), bg: getComputedStyle(ic[i]).backgroundImage});
  return out;
}"""

def run_imageset(imageset, tag):
    h = MountHarness(imageset)
    p = h.start()
    p.wait_for_timeout(2500)
    h.ev("framework.localize.setLanguage('nl_NL', false)")
    p.wait_for_timeout(700)
    h.ev("framework.common.updateSbClock(new Date(2026,11,1,10,9,0).getTime())")
    h.mmui(sysmsg("FuelType", {"FuelType": 0}, "ecoenergy"),
           sysmsg("StatusMenu", {"statusMenu": {"appName": "ecoenergy", "appStatus": "Available"}}))
    p.wait_for_timeout(1200)
    goto(h, "system", "HomeScreen", 2200)
    h.mount()
    goto(h, "ecoenergy", "FuelConsumption", 2400)
    p.keyboard.press("m"); p.wait_for_timeout(300); p.keyboard.press("n"); p.wait_for_timeout(400)
    p.keyboard.press("Enter"); p.wait_for_timeout(1600)
    inj = h.ev("OemplusInject.status()")
    nlinks = inj.get("subLinks")
    if not isinstance(nlinks, int):
        nlinks = len(nlinks) if isinstance(nlinks, list) else -1
    check("A11 setup %s: B2 aan (subOn, %s links)" % (tag, nlinks),
          inj.get("on") and inj.get("subOn") is True, {k: inj.get(k) for k in ("on", "subOn", "subLinks")})
    # IncomingCall Style04
    goto(h, "phone", "IncomingCall", 3000)
    hide_panel(h)
    h.ev("""(function(){ var a = framework.getAppInstance('phone'); var t = a._currentContextTemplate;
        if (t && t.dialog3Ctrl) t.dialog3Ctrl._setDialogConfig({contentStyle:'style04', text1:'Test Contact',
          text2:'Mobiel +31 6 00000000', imagePath1:'common/images/icons/IcnContactImagePlaceholder_Active.png'}); })()""")
    p.wait_for_timeout(500)
    d = h.ev(DLG_JS)
    p.screenshot(path=os.path.join(SHOTS, "a11-incoming-%s.png" % tag))
    bgs = [b["bg"] for b in d["btns"]]
    check("A11-%s incoming: green knop = B2CallBtn2_Answer_*.png (hoorn erin)" % tag,
          any("B2CallBtn2_Answer" in (b or "") for b in bgs), bgs)
    check("A11-%s incoming: red knop = B2CallBtn2_Reject_*.png" % tag,
          any("B2CallBtn2_Reject" in (b or "") for b in bgs), bgs)
    # ActiveCall
    goto(h, "phone", "ActiveCall", 3200)
    hide_panel(h)
    h.ev("""(function(){ var a = framework.getAppInstance('phone'); var t = a._currentContextTemplate;
        if (t && t.inCall2Ctrl) { t.inCall2Ctrl.setContact1Config({isActive: true, contactName: 'Test Contact',
          phoneNumber: '+31 6 00000000', phoneType: 'Mobiel'}); t.inCall2Ctrl.setContact1ElapsedTime(83); } })()""")
    p.wait_for_timeout(600)
    ic = h.ev(INCALL_JS)
    p.screenshot(path=os.path.join(SHOTS, "a11-active-%s.png" % tag))
    check("A11-%s activecall: .InCall2ActivePhone = B2CallIcon_Active.png" % tag,
          "B2CallIcon_Active" in (ic.get("activePhone") or ""), ic.get("activePhone"))
    hang = [u for u in ic.get("umpIcons", []) if "IcnUmpHangup" in (u.get("style") or "")]
    check("A11-%s activecall: hangup-icoon = B2UmpPhHangup_En.png (rode schijf + hoorn)" % tag,
          hang and "B2UmpPhHangup_En" in (hang[0].get("bg") or ""), hang)
    add = [u for u in ic.get("umpIcons", []) if "IcnUmpAddCall" in (u.get("style") or "")]
    check("A11-%s activecall: addcall-icoon = B2UmpPhAddCall_En.png (hoorn + plus)" % tag,
          add and "B2UmpPhAddCall_En" in (add[0].get("bg") or ""), add)
    check("A11-%s: geen JS-fouten" % tag, not (d.get("errors") or ic.get("errors")), d.get("errors"))
    h.stop()
    return d, ic

def main():
    # ---- static checks ----
    img20 = os.path.join(ROOT, "overlay-src", "common", "oemplusb2", "images")
    img151 = os.path.join(MZD, "ui-oemplus-inject-v1.5.1", "overlay-src", "common", "oemplusb2", "images")
    from PIL import Image
    maten = {"B2CallIcon_Active.png": (51, 51), "B2CallIcon_Inactive.png": (51, 51),
             "B2UmpPhHangup_En.png": (58, 58), "B2UmpPhHangup_Ds.png": (58, 58),
             "B2UmpPhAddCall_En.png": (38, 38), "B2CallBtn2_Answer_En.png": (330, 80),
             "B2CallBtn2_Reject_En.png": (330, 80), "B2CallBtn3_Answer_En.png": (220, 80)}
    bad = []
    for n, m in maten.items():
        s20, s151 = Image.open(os.path.join(img20, n)).size, Image.open(os.path.join(img151, n)).size
        if s20 != m or s20 != s151:
            bad.append((n, s20, s151, m))
    check("A11-9 static: hoorn-PNG-maten v2.0 == v1.5.1 == OEM (H1 hitbox-invariant)", not bad, bad)
    hoorn = ["B2CallIcon_Active.png", "B2CallIcon_Inactive.png", "B2UmpPhHangup_En.png", "B2UmpPhHangup_Ds.png",
             "B2UmpPhAddCall_En.png", "B2UmpPhAddCall_Ds.png", "B2CallBtn2_Answer_En.png", "B2CallBtn2_Answer_Focus.png",
             "B2CallBtn2_Answer_Hit.png", "B2CallBtn2_Reject_En.png", "B2CallBtn2_Reject_Focus.png", "B2CallBtn2_Reject_Hit.png"]
    diff = [n for n in hoorn if md5(os.path.join(img20, n)) != md5(os.path.join(img151, n))]
    check("A11 static: hoorn-bevattende PNG bytes v2.0 != v1.5.1 (echt nieuw icoon, %d/%d)" % (len(diff), len(hoorn)),
          len(diff) == len(hoorn), diff)
    # A11-7: root-inject == v2.0 overlay-src
    ri = os.path.join(HERE, "root-inject", "common", "oemplusb2", "images", "B2CallIcon_Active.png")
    check("A11-7: harness root-inject B2CallIcon_Active.png == v2.0 (md5 %s)" % md5(ri)[:8],
          md5(ri) == md5(os.path.join(img20, "B2CallIcon_Active.png")) and md5(ri) != md5(os.path.join(img151, "B2CallIcon_Active.png")))
    # A11-8: systemApp.js in overlay
    sa = os.path.join(ROOT, "overlay", "apps", "system", "js", "systemApp.js")
    check("A11-8: overlay/apps/system/js/systemApp.js = gui-early patch md5 a9cdde3e... (Terminal in kopie)",
          os.path.isfile(sa) and md5(sa) == "a9cdde3ecde4647183d1e4d6575978a7", md5(sa) if os.path.isfile(sa) else "ontbreekt")
    orig = open(os.path.join(ROOT, "overlay", "ORIGINAL-MD5.txt")).read()
    check("A11-8b: ORIGINAL-MD5.txt logt systemApp.js als vervangen (stock 383d7e68...)",
          "383d7e688256e09b825ced9e3eb69ee9  apps/system/js/systemApp.js" in orig)
    # A11-10: VERSION
    srcjs = open(os.path.join(ROOT, "src", "OemplusInject.js"), encoding="utf-8").read()
    check("A11-10: VERSION = inject-v2.0 in src/OemplusInject.js", 'VERSION = "inject-v2.0 (2026-12-01)"' in srcjs)
    # ---- live voor/na ----
    run_imageset("v151", "v151")
    run_imageset("v20", "v20")
    nfail = sum(1 for r in results if r["ok"] is False)
    json.dump({"pakket": "A11 hoorn-icoon v2.0 -- voor/na phone-schermen (v1.5.1 vs v2.0 images)",
               "checks": results, "failed": nfail},
              open(os.path.join(HERE, "RESULTS-A11.json"), "w"), indent=1)
    print("\n%d checks, %d gefaald" % (len(results), nfail))
    sys.exit(1 if nfail else 0)

if __name__ == "__main__":
    main()
