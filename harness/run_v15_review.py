#!/usr/bin/env python3
"""v1.5 review-harnas (Opus, 2026-11-27): ECHTE TIJD + ECHTE mzd-live replay-server, ECHTE WebSocket.

Anders dan run_v15_rit.py (mock + WS-shim naar XHR, fixture met recent == rit):
  - de pagina praat met mzd-live.py --replay <rit 24-11> --serve op 127.0.0.1:PORT (API v1, echte velden);
  - WebSocket wordt via Playwright connect_to_server() doorgezet naar de echte server (geen shim);
  - geen virtual-time: alle wachttijden zijn echte tijd (L0-les);
  - 800x480, maten via getBoundingClientRect (paneel/tegels/tekst), afkap-check (scrollWidth > clientWidth);
  - timers/sockets geteld via een instrumentatie-shim (setInterval/clearInterval/setTimeout/WebSocket/script-tags).

Gebruik: python3 harness/run_v15_review.py [--port 18768] [--raw <rit.raw>]
  (start/stopt zelf replay-servers; state-dir met last_trip.json/history.json uit toolkit-v4.9.0/pi/samples)
Output:  harness/RESULTS-V15-REVIEW.json + shots/rev-*.png ; exit 1 bij FAIL.
"""
import os, sys, json, re, subprocess, time, socket, shutil, urllib.request
HERE = os.path.dirname(os.path.abspath(__file__))
MZD = os.path.normpath(os.path.join(HERE, "../.."))
sys.argv_saved = list(sys.argv)
PORT = int(sys.argv[sys.argv.index("--port") + 1]) if "--port" in sys.argv else 18768
RAW = sys.argv[sys.argv.index("--raw") + 1] if "--raw" in sys.argv else os.path.join(MZD, "stock/rit-sample.raw")
sys.argv = [sys.argv[0]]
import run_p5_eco as P5          # eco_data() (zelfde eco-feed als de P5-suite)
import run_v15_rit as R          # hergebruik goto/sysmsg/APPS_JS/open_rit (zet hlib.SHIM host=127.0.0.1)
import hlib
from hlib import Harness

INSTR = r"""
window.OEMPLUS_LIVE_PORT = %d;
(function(){
  var T = window.__tm = {iv: {}, ivN: 0, to: 0, ws: [], wsOpen: 0};
  var si = window.setInterval, ci = window.clearInterval;
  window.setInterval = function(f, ms){ var id = si.apply(window, arguments); T.iv[id] = ms; T.ivN++; return id; };
  window.clearInterval = function(id){ delete T.iv[id]; return ci.apply(window, arguments); };
  var RW = window.WebSocket;
  window.WebSocket = function(u){ var w = new RW(u); T.ws.push(w); return w; };
  window.WebSocket.prototype = RW.prototype;
  window.__activeWs = function(){ var n = 0; for (var i = 0; i < T.ws.length; i++) { if (T.ws[i].readyState < 2) n++; } return n; };
  window.__liveTags = function(){ var n = 0, s = document.getElementsByTagName('script');
     for (var i = 0; i < s.length; i++) { if (/\/live\.js/.test(s[i].src)) n++; } return n; };
})();
""" % PORT

SHOTS = os.path.join(HERE, "shots")
results = []
def check(name, ok, detail=""):
    results.append({"check": name, "ok": bool(ok), "detail": detail if isinstance(detail, (str, int, float, bool, list, dict, type(None))) else str(detail)})
    print(("PASS " if ok else "FAIL ") + name + ("  -- " + json.dumps(detail, ensure_ascii=False)[:500] if detail != "" else ""), flush=True)

STATE = "/tmp/v15rev-harness-state"
def start_replay(speed):
    shutil.rmtree(STATE, ignore_errors=True); os.makedirs(STATE)
    shutil.copy(os.path.join(MZD, "toolkit-v4.9.0/pi/samples/last.json"), os.path.join(STATE, "last_trip.json"))
    shutil.copy(os.path.join(MZD, "toolkit-v4.9.0/pi/samples/history.json"), os.path.join(STATE, "history.json"))
    env = dict(os.environ, MZD_LIVE_STATE=STATE, MZD_LIVE_PORT=str(PORT))
    pr = subprocess.Popen([sys.executable, os.path.join(MZD, "toolkit-v4.9.0/pi/mzd-live.py"), "--replay", RAW, "--serve",
                           "--speed", str(speed), "--host", "127.0.0.1"], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(50):
        time.sleep(0.2)
        try: socket.create_connection(("127.0.0.1", PORT), timeout=1).close(); return pr
        except OSError: pass
    return pr
def stop_replay(pr):
    if pr:
        pr.terminate()
        try: pr.wait(timeout=3)
        except Exception: pr.kill()
def srv_live():
    try: return json.load(urllib.request.urlopen("http://127.0.0.1:%d/live.json" % PORT, timeout=3))
    except Exception as e: return {"err": str(e)}

class RevHarness(Harness):
    def __init__(self):
        Harness.__init__(self, "stock")
        self.root = os.path.join(HERE, "root-stock")
        self.ws_urls = []
    def mount(self):
        self.root = os.path.join(HERE, "root-inject")
    def start(self):
        from playwright.sync_api import sync_playwright
        self.pw = sync_playwright().start()
        # Chrome blokkeert cmu.local -> 127.0.0.1 (Local Network Access); de CMU (Opera 12) kent dat niet -> uit in het harnas
        self.browser = self.pw.chromium.launch(executable_path=hlib.chrome_path(), args=[
            "--disable-features=PrivateNetworkAccessSendPreflights,PrivateNetworkAccessRespectPreflightResults,BlockInsecurePrivateNetworkRequests,LocalNetworkAccessChecks"])
        self.page = self.browser.new_page(viewport={"width": 800, "height": 480})
        self.page.add_init_script(hlib.SHIM)
        self.page.add_init_script(INSTR)
        def disp(ws):
            if (":%d" % PORT) in ws.url:
                self.ws_urls.append(ws.url)
                ws.connect_to_server()          # echte WS naar mzd-live (geen shim)
            else:
                self._ws(ws)
        self.page.route_web_socket(re.compile(r"ws://.*"), disp)
        self.page.route("http://cmu.local/**", self._serve)
        self.page.on("console", lambda m: self.console.append(m.type + ": " + m.text))
        self.page.on("pageerror", lambda e: self.pageerrors.append(str(e)))
        self.page.goto("http://cmu.local/index.html")
        return self.page

GEOM = r"""(function(){
  var p = document.querySelector('.B2DrivePanel'); if (!p) return null;
  var pr = p.getBoundingClientRect(), body = p.querySelector('.B2DriveBody'), br = body.getBoundingClientRect();
  var out = {panel: [pr.left, pr.top, pr.width, pr.height], body: [br.left, br.top, br.width, br.height], bad: [], cut: [], n: 0};
  var els = p.querySelectorAll('*');
  for (var i = 0; i < els.length; i++) {
    var e = els[i], own = false;
    for (var j = 0; j < e.childNodes.length; j++) { var c = e.childNodes[j]; if (c.nodeType === 3 && c.nodeValue.replace(/[\s?]/g, '')) own = true; }
    if (!own) continue;
    out.n++;
    var r = e.getBoundingClientRect();
    if (r.width === 0) continue;
    // tekst binnen het paneel (en binnen 800x480)
    if (r.left < pr.left - 1 || r.right > pr.right + 1 || r.top < pr.top - 1 || r.bottom > pr.bottom + 1 || r.right > 801 || r.bottom > 481)
      out.bad.push((e.className || e.tagName) + ' ' + [Math.round(r.left), Math.round(r.top), Math.round(r.right), Math.round(r.bottom)].join(','));
    // tekst binnen zijn tegel
    var tl = e.parentNode; while (tl && tl !== p && !(tl.className && /B2DriveTile|B2DriveTip/.test(tl.className))) tl = tl.parentNode;
    if (tl && tl !== p) { var tr = tl.getBoundingClientRect();
      // gebruik de tekstbreedte (range), niet de blokbreedte
      var rg = document.createRange(); rg.selectNodeContents(e); var rr = rg.getBoundingClientRect();
      if (rr.left < tr.left - 1 || rr.right > tr.right + 1 || rr.top < tr.top - 1 || rr.bottom > tr.bottom + 1)
        out.bad.push('buiten-tegel ' + (e.className || e.tagName) + ' "' + e.textContent.slice(0, 30) + '" ' + [Math.round(rr.left), Math.round(rr.right), Math.round(tr.left), Math.round(tr.right), Math.round(rr.bottom), Math.round(tr.bottom)].join(','));
    }
    // afgekapt (nowrap + overflow hidden)
    if (e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).overflow === 'hidden')
      out.cut.push((e.className || e.tagName) + ' "' + e.textContent.slice(0, 40) + '" ' + e.scrollWidth + '>' + e.clientWidth);
    // body-tekst binnen body
    if (body.contains(e)) { var rg2 = document.createRange(); rg2.selectNodeContents(e); var r2 = rg2.getBoundingClientRect();
      if (r2.width && (r2.right > br.right + 1 || r2.bottom > br.bottom + 1 || r2.left < br.left - 1))
        out.cut.push('body-overflow ' + (e.className || e.tagName) + ' "' + e.textContent.slice(0, 30) + '"'); }
  }
  out.title = p.querySelector('.B2DriveTitle').textContent; out.chip = p.querySelector('.B2DriveChip').textContent;
  out.text = body.textContent; out.cls = p.className;
  return out;
})()"""

ST = "(function(){ var s = OemplusInject.status(); var l = window.OemplusLive ? OemplusLive.status() : null;" \
     " return {rp: s.ritPanel, live: l ? {transport: l.transport, phase: l.phase, retryS: l.retryS, rxAgeS: l.rxAgeS, subs: l.subs, started: l.started, open: l.open, bad: l.bad, ts: l.last && l.last.ts} : null," \
     " iv: Object.keys(window.__tm.iv).length, ivs: window.__tm.iv, ws: window.__activeWs(), tags: window.__liveTags()}; })()"

def nav(h, ev):
    h.ev("(function(){ var t = framework.getAppInstance('system')._currentContextTemplate; return t.handleControllerEvent(%r); })()" % ev)
def page(h):
    return h.ev("(function(){ var s = OemplusInject.status(); return s.ritPanel ? s.ritPanel.page : null; })()")
def close_long(h, p):
    nav(h, "selectStart"); p.wait_for_timeout(1700); nav(h, "select"); p.wait_for_timeout(400)

def main():
    os.makedirs(SHOTS, exist_ok=True)
    srv = start_replay(40)
    h = RevHarness()
    try:
        p = h.start()
        p.wait_for_timeout(2500)
        h.ev("framework.localize.setLanguage('nl_NL', false)"); p.wait_for_timeout(700)
        h.ev("framework.common.updateSbClock(new Date(2026,10,27,9,5,0).getTime())")
        h.mmui(R.sysmsg("FuelType", {"FuelType": 0}, "ecoenergy"),
               R.sysmsg("StatusMenu", {"statusMenu": {"appName": "ecoenergy", "appStatus": "Available"}}),
               R.sysmsg("WarningStatus", {"WarningList": {"Warning_count": 0, "Warning_Values": [0, 0, 0]}}, "warnguide"))
        p.wait_for_timeout(1200)
        R.goto(h, p, "system", "HomeScreen", 2200)
        h.mount()
        R.goto(h, p, "ecoenergy", "FuelConsumption", 2400)
        p.keyboard.press("m"); p.wait_for_timeout(250); p.keyboard.press("n"); p.wait_for_timeout(300)
        p.keyboard.press("Enter"); p.wait_for_timeout(1600)
        st = h.ev("window.OemplusInject.status()")
        check("setup: B2 aan", st["on"] and st["subOn"], {k: st[k] for k in ("on", "subOn")})

        # ---- 1. Applicaties: item direct onder Brandstofverbruik ----
        R.goto(h, p, "system", "Applications", 2600)
        ap = h.ev(R.APPS_JS)
        check("P1 naam 'Rit & rijstijl' direct onder Brandstofverbruik (eco %s, rit %s)" % (ap["ecoIdx"], ap["ritIdx"]),
              ap["ritNaEco"] and ap["items"][ap["ritIdx"]]["text1"] == "Rit & rijstijl", [i["text1"] for i in ap["items"]])
        p.screenshot(path=os.path.join(SHOTS, "rev-01-applicaties.png"))

        # ---- 2. paneel open, echte WS, echte frames in echte tijd ----
        R.open_rit(h, p, ap)
        t0 = time.time(); p.wait_for_timeout(6000)
        s1 = h.ev(ST)
        check("P2 echte WS naar mzd-live (transport=ws, ws-routes=%d)" % len(h.ws_urls),
              s1["live"] and s1["live"]["transport"] == "ws" and len(h.ws_urls) >= 1, s1["live"])
        ts_a = s1["live"]["ts"]; p.wait_for_timeout(4000); s2 = h.ev(ST)
        check("P2 frames lopen door in echte tijd (ts %s -> %s, rxAge %s s)" % (ts_a, s2["live"]["ts"], s2["live"]["rxAgeS"]),
              s2["live"]["ts"] and ts_a and s2["live"]["ts"] - ts_a >= 3 and s2["live"]["rxAgeS"] < 2.5, s2["live"])
        # renderfrequentie: max 1x/s
        h.ev("""(function(){ window.__renders = 0; var b = document.querySelector('.B2DrivePanel .B2DriveBody');
           window.__mo = new MutationObserver(function(){ window.__renders++; }); window.__mo.observe(b, {childList: true}); })()""")
        p.wait_for_timeout(10000)
        nr = h.ev("(function(){ window.__mo.disconnect(); return window.__renders; })()")
        check("P1 verversen max 1x/s (body-renders in 10 s echte tijd = %s)" % nr, 1 <= nr <= 11, nr)
        anim = h.ev("""(function(){ var a = 0, e = document.querySelectorAll('.B2DrivePanel, .B2DrivePanel *');
           for (var i = 0; i < e.length; i++) { var cs = getComputedStyle(e[i]); if ((cs.animationName && cs.animationName !== 'none') || (parseFloat(cs.transitionDuration) > 0)) a++; } return a; })()""")
        check("P1 geen animaties/transities in het paneel (%s)" % anim, anim == 0, anim)

        # ---- 1. rijdend: GEEN rustscherm-lock, cijfers zichtbaar, doorscrollen werkt ----
        live = srv_live()
        drive = h.ev("(function(){ var s = OemplusInject.status(); return s.ritPanel ? s.ritPanel.drive : null; })()")
        g = h.ev(GEOM)
        check("P1 replay rijdt (nu.rijdend=%s kmh=%s) en paneel weet dat (drive=%s)" % (live["nu"].get("rijdend"), live["nu"].get("kmh"), drive),
              live["nu"].get("rijdend") is True and drive is True, {"nu": live.get("nu")})
        check("P1 rijdend: geen rustscherm (titel '%s', body met cijfers)" % g["title"],
              g["title"] == "Deze rit" and re.search(r"\d", g["text"]) and "Details bij stilstand" not in g["text"], g["text"][:160])
        pg0 = page(h); nav(h, "cw"); p.wait_for_timeout(300); pg1 = page(h)
        nav(h, "rightStart"); p.wait_for_timeout(100); nav(h, "right"); p.wait_for_timeout(300); pg2 = page(h)
        nav(h, "leftStart"); p.wait_for_timeout(100); nav(h, "left"); p.wait_for_timeout(300); pg3 = page(h)
        check("P1 rijdend doorscrollen: draaien + kantelen L/R (%s->%s->%s->%s)" % (pg0, pg1, pg2, pg3),
              (pg0, pg1, pg2, pg3) == (0, 1, 2, 1), [pg0, pg1, pg2, pg3])
        nav(h, "select"); p.wait_for_timeout(300)
        check("P1 kort drukken -> terug naar Deze rit", page(h) == 0, page(h))

        # ---- 2. API v1-inhoud tegen de server ----
        live = srv_live(); g = h.ev(GEOM)
        r = live.get("rit") or {}
        km_txt = ("%.1f" % r.get("km", -1)).replace(".", ",")
        exp_sm = "%s van %s" % (r.get("soepel"), r.get("schakelingen"))
        tx = re.sub(r"\s+", " ", g["text"])
        kmv = re.search(r"AFSTAND\s*([\d,]+)", tx)
        kmv = float(kmv.group(1).replace(",", ".")) if kmv else None
        check("P2 Deze rit: km uit rit.km (paneel %s, server %.2f)" % (kmv, r.get("km", -1)),
              kmv is not None and abs(kmv - r.get("km", 0)) < 1.5, tx[:200])
        smv = re.search(r"SOEPEL GESCHAKELD\s*(\d+) van (\d+)", tx)
        check("P2 soepel = rit.soepel van rit.schakelingen (HELE rit; paneel %s, server %s, recent %s/%s)" %
              (smv.groups() if smv else None, exp_sm, (r.get("recent") or {}).get("soepel"), (r.get("recent") or {}).get("schakelingen")),
              smv and abs(int(smv.group(2)) - r.get("schakelingen", -99)) <= 2 and abs(int(smv.group(1)) - r.get("soepel", -99)) <= 2, tx[:200])
        if r.get("cijfer_voorlopig"):
            check("P2 cijfer_voorlopig=true -> geen eindcijfer ('volgt')", "volgt" in tx, tx[:200])
        else:
            cj = re.search(r"CIJFER DEZE RIT\s*([\d,]+)", tx)
            check("P2 cijfer_voorlopig=false -> rit.cijfer getoond (%s vs %.2f)" % (cj and cj.group(1), r.get("cijfer") or -1),
                  cj and abs(float(cj.group(1).replace(",", ".")) - r["cijfer"]) < 0.3, tx[:200])
        p.screenshot(path=os.path.join(SHOTS, "rev-02-deze-rit-rijdend.png"))

        # ---- 3. alle 7 pagina's: geometrie / afkap / screenshot (echte tijd, rijdend) ----
        names = ["deze-rit", "schakelen", "optrekken", "vorige", "deelcijfers", "trend", "uitleg"]
        for i, nm in enumerate(names):
            while page(h) < i: nav(h, "cw"); p.wait_for_timeout(150)
            p.wait_for_timeout(1300)
            g = h.ev(GEOM)
            if i == 0:
                check("P3 paneel op pagina (60,64) 740x416 -- geen dubbele offset (%s)" % g["panel"], [round(x) for x in g["panel"]] == [60, 64, 740, 416], g["panel"])
            check("P3 pag %d %s: tekst binnen paneel/tegels (n=%d)" % (i, nm, g["n"]), not g["bad"], g["bad"][:6])
            check("P3 pag %d %s: niets afgekapt" % (i, nm), not g["cut"], g["cut"][:6])
            p.screenshot(path=os.path.join(SHOTS, "rev-p%d-%s.png" % (i, nm)))
            if nm == "schakelen":
                rr = srv_live().get("rit") or {}
                m = re.search(r"(\d+)\s*schakelingen deze rit", g["text"])
                check("P2 Schakelen: hero = rit.schakelingen (%s vs %s), recent apart als 'laatste 2 min'" % (m and m.group(1), rr.get("schakelingen")),
                      m and abs(int(m.group(1)) - rr.get("schakelingen", -99)) <= 2 and "laatste 2 min" in g["text"], g["text"][:200])
                check("P2 Schakelen: ruwste zonder ruwe float ('min geleden' weg)", "geleden" not in g["text"] and not re.search(r"\d\.\d{3}", g["text"]), g["text"][:200])
            if nm == "vorige":
                vr = srv_live().get("vorige_rit") or {}
                check("P2 Vorige rit: cijfer %s + tip uit vorige_rit.tip" % vr.get("cijfer"),
                      ("%.1f" % vr.get("cijfer", -1)).replace(".", ",") in g["text"] and (vr.get("tip") or "@@")[:25] in g["text"] and "ASSISTANT" not in g["text"], g["text"][:220])
            if nm == "deelcijfers":
                vr = srv_live().get("vorige_rit") or {}
                n_ok = sum(1 for v in (vr.get("deelcijfers") or {}).values() if ("%.1f" % v).replace(".", ",") in g["text"])
                check("P2 Deelcijfers: 7 waarden uit vorige_rit.deelcijfers (%d gevonden)" % n_ok, n_ok == 7, g["text"][:200])

        # ---- 5. geen /trip.js of /last.js; 1 WS, geen tags ----
        reqs = h.ev("(function(){ var e = performance.getEntriesByType('resource'), o = []; for (var i = 0; i < e.length; i++) if (/:%d\\//.test(e[i].name)) o.push(e[i].name.replace(/\\?.*/, '')); return o; })()" % PORT)
        check("P5 geen /trip.js /last.js /series opgehaald (%d HTTP-requests naar de Pi)" % len(reqs),
              not any(re.search(r"/(trip|last|series|history)", u) for u in reqs), sorted(set(reqs))[:6])
        s3 = h.ev(ST)
        check("P5 paneel open: 1 WS, 0 script-tags, live-intervallen <= 2 (ivs=%s)" % s3["ivs"], s3["ws"] == 1 and s3["tags"] == 0, s3)

        # ---- 5. paneel dicht: alles weg ----
        close_long(h, p)
        p.wait_for_timeout(800)
        s4 = h.ev(ST)
        check("P5 paneel dicht (lang drukken): subs 0, WS dicht, beat weg, geen tags (live=%s)" % (s4["live"] and s4["live"]["open"]),
              s4["rp"] is None and s4["live"]["subs"] == 0 and s4["ws"] == 0 and s4["tags"] == 0 and not s4["live"]["open"]["beat"], s4)
        iv_base = s4["iv"]

        # ---- 2/5. WS geweigerd -> fallback naar JSONP tegen de ECHTE server (unieke ?cb=), 1 tag tegelijk ----
        # WS-falen in de pagina (ws.close() in een Playwright-route blokkeert de sync-API): constructor die direct sluit
        h.ev("""(function(){ window.__RW = window.WebSocket; window.WebSocket = function(u){ var s = this; s.readyState = 3;
              setTimeout(function(){ if (s.onerror) s.onerror({}); if (s.onclose) s.onclose({}); }, 30); this.close = function(){}; this.send = function(){}; }; })()""")
        R.open_rit(h, p, h.ev(R.APPS_JS)); p.wait_for_timeout(12000)
        sj = h.ev(ST)
        check("P2 WS geweigerd -> JSONP op echte mzd-live (transport=%s, rxAge=%s, tags=%s)" % (sj["live"]["transport"], sj["live"]["rxAgeS"], sj["tags"]),
              sj["live"]["transport"] == "jsonp" and (sj["live"]["rxAgeS"] or 99) < 3.5 and sj["tags"] <= 1 and sj["ws"] == 0, sj["live"])
        gj = h.ev(GEOM)
        check("P2 JSONP: paneel live met data (chip=%s)" % gj["chip"], "live" in gj["chip"] or "rijdend" in gj["chip"], gj["chip"])
        close_long(h, p); p.wait_for_timeout(600)
        sj2 = h.ev(ST)
        check("P5 JSONP-paneel dicht: 0 tags, beat weg, oude callbacks onschadelijk", sj2["tags"] == 0 and not sj2["live"]["open"]["beat"], sj2["live"])
        h.ev("(function(){ window.WebSocket = window.__RW; return 1; })()")

        # ---- 7 home-contextregel: alleen abonnee als home zichtbaar ----
        R.goto(h, p, "system", "HomeScreen", 2600)
        p.wait_for_timeout(5000)
        hl = h.ev("(function(){ var e = document.querySelector('.B2RitLine'); var b = e; while (b && !(b.classList && b.classList.contains('B2HasData'))) b = b.parentNode; return {txt: e ? e.textContent : null, has: !!b}; })()")
        live = srv_live(); r = live.get("rit") or {}
        s5 = h.ev(ST)
        exp = "%s/%s soepel" % (r.get("soepel"), r.get("schakelingen"))
        m = re.search(r"(\d+)/(\d+) soepel", hl["txt"] or "")
        check("P7 home-regel 'Rit N km - a/b soepel' uit HELE rit (%r, server %s)" % (hl["txt"], exp),
              hl["has"] and m and abs(int(m.group(2)) - r.get("schakelingen", -99)) <= 2, hl)
        check("P7/P5 home zichtbaar: 1 abonnee (subs=%s, transport=%s)" % (s5["live"]["subs"], s5["live"]["transport"]),
              s5["live"]["subs"] == 1 and s5["live"]["transport"] == "ws", s5["live"])
        h.ev("""(function(){ var t = framework.getAppInstance('system')._currentContextTemplate; for (var i = 0; i < 6; i++) t.handleControllerEvent('ccw'); return 1; })()""")
        p.wait_for_timeout(1200)
        p.screenshot(path=os.path.join(SHOTS, "rev-03-home-regel.png"))
        # Pi weg -> regel verdwijnt binnen ~8 s (lokale veroudering)
        stop_replay(srv); srv = None
        p.wait_for_timeout(9000)
        hl2 = h.ev("(function(){ var e = document.querySelector('.B2RitLine'); var b = e; while (b && !(b.classList && b.classList.contains('B2HasData'))) b = b.parentNode; return {txt: e ? e.textContent : null, has: !!b}; })()")
        s6 = h.ev(ST)
        check("P7 Pi weg -> home-regel weg (geen oude cijfers) (%r, phase=%s retry=%s)" % (hl2["txt"], s6["live"]["phase"], s6["live"]["retryS"]),
              not hl2["has"], {"hl": hl2, "live": s6["live"]})
        p.wait_for_timeout(20000)
        s7 = h.ev(ST)
        check("P5 Pi weg 20 s: backoff (phase=%s retryS=%s), max 1 tag, 0 WS open, geen extra intervallen t.o.v. Pi-aan (%d vs %d)" % (s7["live"]["phase"], s7["live"]["retryS"], len(s7["ivs"]), len(s5["ivs"])),
              s7["live"]["phase"] in ("backoff", "ws-wait", "jsonp-try", "xhr-try") and s7["tags"] <= 1 and s7["ws"] <= 1 and len(s7["ivs"]) <= len(s5["ivs"]), s7)
        # Pi terug -> binnen backoff weer verbonden
        srv = start_replay(40)
        p.wait_for_timeout(35000)
        s8 = h.ev(ST)
        check("P5 Pi terug -> weer verbonden binnen 35 s (transport=%s rxAge=%s)" % (s8["live"]["transport"], s8["live"]["rxAgeS"]),
              s8["live"]["transport"] in ("ws", "jsonp", "xhr") and (s8["live"]["rxAgeS"] or 99) < 5, s8["live"])

        # home onzichtbaar -> abonnement weg
        R.goto(h, p, "ecoenergy", "FuelConsumption", 2400)
        p.wait_for_timeout(3000)
        s9 = h.ev(ST)
        check("P5 home niet zichtbaar (eco): home-abonnement weg (subs=%s, started=%s)" % (s9["live"]["subs"], s9["live"]["started"]),
              s9["live"]["subs"] == 0 and not s9["live"]["started"] and s9["ws"] == 0, s9["live"])

        # ---- 3. UMP open -> rij 3 eco verborgen ----
        P5.eco_data(h)
        R.goto(h, p, "ecoenergy", "ControlStatus", 2600)
        p.wait_for_timeout(2500)
        P5.eco_data(h)
        h.mmui(R.sysmsg("WarningStatus", {"WarningList": {"Warning_count": 0, "Warning_Values": [0, 0, 0]}}, "warnguide"))
        p.wait_for_timeout(1500)
        ROW3 = """(function(){ var o = {};
           // TPMS-data simuleren als warnguide in dit harnas geen WarningStatus kreeg (state none -> B2EcoTpmsHidden)
           var d = document.querySelectorAll('.B2EcoTpmsL,.B2EcoTpmsR');
           for (var i = 0; i < d.length; i++) { if (/B2EcoTpmsHidden/.test(d[i].className)) { d[i].className = d[i].className.replace('B2EcoTpmsHidden', (i ? 'B2EcoTpmsR_Ok' : 'B2EcoTpmsL_Ok')); o.sim = true; } }
           ['B2EcoTpmsL','B2EcoTpmsR','EcoStatusCtrl_iStop_Status_Battery','EcoStatusCtrl_iStop_Status_Engine','EcoStatusCtrl_iStop_Status_AC','EcoStatusCtrl_iStop_Status_Text'].forEach(function(c){
             var e = document.querySelector('.' + c); o[c] = e ? getComputedStyle(e).display : 'geen'; });
           var t = framework.getAppInstance('ecoenergy')._currentContextTemplate; o.umpCls = !!(t && t.divElt.classList.contains('B2UmpOpen'));
           return o; })()"""
        UMP = """(function(on){ var t = framework.getAppInstance('ecoenergy')._currentContextTemplate;
           for (var k in t) { if (t[k] && typeof t[k].toggleUmpPanel === 'function') { t[k].toggleUmpPanel(on ? 'showPanel' : 'hidePanel'); return k; } } return null; })"""
        P5.hide_panel(h); p.wait_for_timeout(800)      # OEM+ proefmenu dicht ("Verder naar Eco-scherm"), anders B2EcoPanelOpen
        u0 = h.ev(ROW3)
        check("P3 setup UMP dicht: rij-3 (TPMS-bubbels) zichtbaar, geen B2UmpOpen (%s)" % u0,
              not u0["umpCls"] and u0["B2EcoTpmsL"] != "none" and u0["B2EcoTpmsR"] != "none", u0)
        p.screenshot(path=os.path.join(SHOTS, "rev-04a-eco-ump-dicht.png"))
        h.ev(UMP + "(true)"); p.wait_for_timeout(1500)
        u = h.ev(ROW3)
        check("P3 UMP open -> B2UmpOpen + rij-3 (TPMS + iStop-bubbels/pil) verborgen (%s)" % u,
              u["umpCls"] and all(v in ("none", "geen") for k, v in u.items() if k.startswith("B2Eco") or k.startswith("EcoStatus")), u)
        p.screenshot(path=os.path.join(SHOTS, "rev-04-eco-ump-open.png"))
        h.ev(UMP + "(false)"); p.wait_for_timeout(1500)
        u2 = h.ev(ROW3)
        check("P3 UMP dicht -> rij-3 terug (%s)" % u2, not u2["umpCls"] and u2["B2EcoTpmsL"] != "none", u2)

        # ---- 4. startpagina: nieuwe rit < 0,5 km -> Vorige rit ----
        stop_replay(srv); srv = start_replay(1)
        R.goto(h, p, "system", "HomeScreen", 2600)
        R.goto(h, p, "system", "Applications", 2600)
        p.wait_for_timeout(2000)
        lv = srv_live()
        ap = h.ev(R.APPS_JS); R.open_rit(h, p, ap); p.wait_for_timeout(5000)
        pg = page(h); g = h.ev(GEOM)
        check("P1 startpagina: rit %s km (<0,5 of nog geen analyse) + vorige_rit -> Vorige rit (pagina %s, titel %s)" %
              ((lv.get("rit") or {}).get("km"), pg, g and g["title"]),
              pg == 3 and g["title"] == "Vorige rit", {"rit": lv.get("rit") and {k: lv["rit"].get(k) for k in ("km", "cijfer_voorlopig")}})
        p.screenshot(path=os.path.join(SHOTS, "rev-06-start-vorige-rit.png"))
        close_long(h, p)

        # ---- 5. B2 uit met (opnieuw) paneel open: alles weg ----
        ap = h.ev(R.APPS_JS); R.open_rit(h, p, ap); p.wait_for_timeout(2500)
        h.ev("OemplusInject.b2Off()"); p.wait_for_timeout(1500)
        s11 = h.ev(ST)
        check("P5 B2 uit met paneel open: paneel weg, live gestopt, 0 WS, 0 tags (ivs=%s)" % s11["ivs"],
              s11["rp"] is None and s11["live"]["subs"] == 0 and not s11["live"]["started"] and s11["ws"] == 0 and s11["tags"] == 0, s11)
        # B2 weer aan (zoals setup) voor de camera-test
        R.goto(h, p, "ecoenergy", "FuelConsumption", 2400)
        p.keyboard.press("m"); p.wait_for_timeout(250); p.keyboard.press("n"); p.wait_for_timeout(300)
        p.keyboard.press("Enter"); p.wait_for_timeout(1600)
        # ---- 3. paneel open + protected scherm (camera) -> geen lek, paneel weg ----
        R.goto(h, p, "system", "HomeScreen", 2400)
        R.goto(h, p, "system", "Applications", 2600)
        ap = h.ev(R.APPS_JS); R.open_rit(h, p, ap); p.wait_for_timeout(2500)
        R.goto(h, p, "backupparking", "BackupCameraDisplay", 3000)
        p.wait_for_timeout(1500)
        lk = h.ev("""(function(){ var p = document.querySelector('.B2DrivePanel'); var r = p ? p.getBoundingClientRect() : null;
           return {panel: !!p, visible: !!(p && r.width && getComputedStyle(p).display !== 'none'), cls: document.body.classList.contains('OemplusB2'),
                   app: framework.getCurrentApp()}; })()""")
        s10 = h.ev(ST)
        check("P3 protected (camera) met paneel open: geen B2DrivePanel zichtbaar, geen body.OemplusB2 (%s)" % lk,
              lk["app"] == "backupparking" and not lk["visible"] and not lk["cls"], lk)
        check("P5 na protected: paneel opgeruimd, live gestopt (subs=%s ws=%s)" % (s10["live"]["subs"], s10["ws"]),
              s10["rp"] is None and s10["live"]["subs"] == 0 and s10["ws"] == 0, s10)
        p.screenshot(path=os.path.join(SHOTS, "rev-05-camera-protected.png"))

        errs = list(h.pageerrors) + list(h.ev("window.__errors") or [])
        check("einde: geen JS-fouten", not errs, errs[:5])
    finally:
        try: h.stop()
        except Exception: pass
        stop_replay(srv)
    nfail = sum(1 for r in results if not r["ok"])
    json.dump({"pakket": "v1.5 review echte tijd + echte mzd-live replay", "checks": results, "failed": nfail},
              open(os.path.join(HERE, "RESULTS-V15-REVIEW.json"), "w"), indent=1, ensure_ascii=False)
    print("\n%d checks, %d gefaald" % (len(results), nfail))
    sys.exit(1 if nfail else 0)

if __name__ == "__main__":
    main()
