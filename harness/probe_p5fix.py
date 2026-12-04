#!/usr/bin/env python3
"""probe_p5fix.py -- diagnose van de 6 visuele defecten in de LOPENDE v74-GUI (headless Chromium).
Meet per scherm: rect + display/visibility + computed bg van de relevante elementen, in Time/Error,
FuelConsumption en Effectiviteit. Alleen lezen; schrijft probe_p5fix.json + p5fix-*.png.
Gebruik: python3 harness/probe_p5fix.py
"""
import os, sys, json, re
HERE = os.path.dirname(os.path.abspath(__file__))
B2H = os.path.join(os.path.dirname(os.path.abspath(__file__)), "lib")
sys.path.insert(0, B2H)
import hlib
hlib.SHIM += ("\nObject.defineProperty(Element.prototype, 'currentStyle', { configurable: true,"
              " get: function(){ return getComputedStyle(this); } });\n")
from hlib import Harness

SHOTS = os.path.join(HERE, "shots")
SRC_OEM = os.path.normpath(os.path.join(HERE, "..", "overlay-src"))
out = {}

class MountHarness(Harness):
    def __init__(self):
        Harness.__init__(self, "stock")
        self.root = os.path.join(HERE, "root-stock")
    def mount(self):
        self.root = os.path.join(HERE, "root-inject")
    def _serve(self, route):
        path = re.sub(r"^https?://[^/]+/", "", route.request.url).split("?")[0]
        fp = os.path.normpath(os.path.join(self.root, path))
        if not os.path.isfile(fp) and path.startswith("common/oemplusb2/"):
            fp2 = os.path.normpath(os.path.join(SRC_OEM, path))
            if os.path.isfile(fp2):
                fp = fp2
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

def sysmsg(msgId, payload, uiaId="ecoenergy"):
    return {"msgType": "msg", "uiaId": uiaId, "msgId": msgId, "params": {"payload": payload}}

def goto(h, uia, ctxt, wait=2600):
    if not h.ev("!!framework.getAppInstance('%s')" % uia):
        h.mmui({"msgType": "ctxtChg", "ctxtId": ctxt, "uiaId": uia, "params": None})
        for _ in range(25):
            h.page.wait_for_timeout(400)
            if h.ev("!!framework.getAppInstance('%s')" % uia):
                break
        h.page.wait_for_timeout(800)
    st0 = h.ev("({app: framework.getCurrentApp(), ctxt: framework.getCurrCtxtId()})")
    if isinstance(st0, dict) and st0.get("app") == uia and st0.get("ctxt") == ctxt:
        h.ev("framework.debug.fakeCtxtChgMsgs('system','HomeScreen')")
        h.page.wait_for_timeout(2000)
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

RECT_JS = """(sel) => { var o = [], els = document.querySelectorAll(sel);
  for (var i = 0; i < els.length; i++) { var e = els[i], r = e.getBoundingClientRect(), cs = getComputedStyle(e);
    o.push({cls: (typeof e.className === 'string' ? e.className : e.id), rect: [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)],
            disp: cs.display, vis: cs.visibility, bg: cs.backgroundImage.replace(/^.*\\//,''), color: cs.color, fs: cs.fontSize,
            txt: (e.textContent || '').slice(0, 40), scrollH: e.scrollHeight, clientH: e.clientHeight}); }
  return o; }"""

def eco_data(h, feat="ISTOP"):
    E = "ecoenergy"
    cur = [{"Drv1AvlFuelE": v} for v in (142, 168, 151, 189, 174, 126, 198, 213, 182, 164, 201)]
    cum = [{"cumlAvgEfficiency": v} for v in (151, 163, 158, 171, 166, 174)]
    h.mmui(sysmsg("CurrEquippedFeature", {"CurrFeature": feat}, E),
           sysmsg("CurrDrvEcoPerInstBarGraph", {"CurrDrvFuelEco_BarGraph": {"EEM_CurDrvAvgFuelEco": cur}}, E),
           sysmsg("CumFuelResetEcoGraphData", {"CumFuelResetEcoGraph": {"EEM_cumAvgFuelEffAfterReset": cum}}, E),
           sysmsg("CurrAvgDriveFuelEco", {"CurrentAvgFuelEco": {"CurdrvAvlFuel": {"Drv1AvlFuelE": 178},
                                                                "CurdrvAvlFuel_unit": "FuelEffUnit_km_L"}}, E),
           sysmsg("iStopModeCntrlStatus", {"iStop_ModeStatus": "STATUS"}, E),
           sysmsg("iStopStatCntrlStatus", {"iStop_StatCntrlStatus": {"gasolinedieselStandby": {"enginetypeStandy": "TRUE"},
                                                                      "batterystandby": {"batteryStandby": "TRUE"},
                                                                      "heaterstandby": {"heaterControlStandby": "TRUE"},
                                                                      "istopStatus": {"istpStatus": "TRUE"}}}, E),
           sysmsg("iStopEffectiveRate", {"iStop_EffectiveRate": {"iStop_effective_rate": 23}}, E),
           sysmsg("iStopEffectiveTimeData", {"iStop_EffectiveTime": {"effectiveness_iStop_time": {"iStop_timeIG": 214, "iStopTotalTime": 931},
                                                                     "effectiveness_TotStpTime": {"tot_time_veh_stopped": 412}}}, E),
           sysmsg("TreeData", {"LeavesIcon_growth": 2, "TreeGrowth": {"TreeIcon_growth": 3}}, E))

def main():
    h = MountHarness()
    p = h.start()
    p.wait_for_timeout(2500)
    h.ev("framework.localize.setLanguage('nl_NL', false)")
    p.wait_for_timeout(700)
    h.ev("framework.common.updateSbClock(new Date(2026, 10, 27, 10, 9, 0).getTime())")
    h.mmui(sysmsg("FuelType", {"FuelType": 0}, "ecoenergy"),
           sysmsg("StatusMenu", {"statusMenu": {"appName": "ecoenergy", "appStatus": "Available"}}, "system"),
           sysmsg("WarningStatus", {"WarningList": {"Warning_count": 0, "Warning_Values": [0, 0, 0]}}, "warnguide"))
    p.wait_for_timeout(1200)
    goto(h, "system", "HomeScreen", 2200)
    h.mount()
    goto(h, "ecoenergy", "FuelConsumption", 2400)
    p.keyboard.press("m"); p.wait_for_timeout(300); p.keyboard.press("n"); p.wait_for_timeout(400)
    p.keyboard.press("Enter"); p.wait_for_timeout(1600)
    inj = h.ev("OemplusInject.status()")
    out["b2"] = inj["on"] and inj["subOn"]

    # ---------- ControlStatus: Time-modus ----------
    eco_data(h, "ISTOP")
    p.wait_for_timeout(900)
    goto(h, "ecoenergy", "ControlStatus", 2600)
    hide_panel(h)
    h.mmui(sysmsg("iStopModeCntrlStatus", {"iStop_ModeStatus": "TIME"}, "ecoenergy"))
    h.mmui(sysmsg("iStop_TimeStatus", {"iStop_TimeStatus": {"iStop_timeIG": 42, "iStopTotalTime": 931}}, "ecoenergy"))
    p.wait_for_timeout(1200)
    out["time"] = {
        "frame": h.ev(RECT_JS, ".EcoStatusCtrl_iStop_Time_Frame"),
        "value": h.ev(RECT_JS, ".EcoStatusCtrl_iStop_Time_Value"),
        "total": h.ev(RECT_JS, ".EcoStatusCtrl_iStop_Time_TotalValue"),
        "title": h.ev(RECT_JS, ".EcoStatusCtrl_iStop_Time_Title"),
        "totaltitle": h.ev(RECT_JS, ".EcoStatusCtrl_iStop_Time_TotalTitle"),
        "kpi": h.ev(RECT_JS, ".EcoStatusCtrl_FuelEfficiency_Container, .EcoStatusCtrl_WithCylinder_Value"),
        "engine": h.ev(RECT_JS, "[class*='iEloop_Engine']"),
    }
    p.screenshot(path=os.path.join(SHOTS, "p5fix-time.png"))
    # ---------- Error-modus ----------
    h.mmui(sysmsg("iStopModeCntrlStatus", {"iStop_ModeStatus": "ERROR"}, "ecoenergy"))
    h.mmui(sysmsg("iStopErrorCntrlStatus", {"iStop_ErrorCntrlStatus": {
        "istop_denied_condition": "POWER_STEERING", "istopActivated": "FALSE", "istopStandbyNOtFullfilled": "TRUE"}}, "ecoenergy"))
    p.wait_for_timeout(1200)
    out["error"] = {
        "err": h.ev(RECT_JS, ".EcoStatusCtrl_iStop_Error_Text"),
        "l1": h.ev(RECT_JS, "[class*='iStop_Error_Text_Line1'], [class*='iStop_Error_Text_LineCenter']"),
        "l2": h.ev(RECT_JS, "[class*='iStop_Error_Text_Line2']"),
        "kpi": h.ev(RECT_JS, ".EcoStatusCtrl_FuelEfficiency_Container"),
    }
    p.screenshot(path=os.path.join(SHOTS, "p5fix-error.png"))
    # ---------- KPI per scherm ----------
    out["kpi_per_scherm"] = {}
    for ctxt in ("ControlStatus", "FuelConsumption", "Effectiveness", "EnergyFlow"):
        eco_data(h, "ISTOP_IELOOP" if ctxt == "EnergyFlow" else "ISTOP")
        p.wait_for_timeout(600)
        goto(h, "ecoenergy", ctxt, 2600)
        hide_panel(h)
        k = h.ev(RECT_JS, ".EcoStatusCtrl_FuelEfficiency_Container, .FuelConsumptionCtrlFuelEfficiencyArea, .FuelConsumptionCtrlFuelEfficiencyValue, [class*='FuelEfficiencyContainer']")
        out["kpi_per_scherm"][ctxt] = k
        # UMP open variant
        h.ev("""(function(){ var t = framework.getAppInstance('ecoenergy')._currentContextTemplate;
          var sw = null; for (var k2 in t) { if (t[k2] && t[k2].divElt && /SwitchView|ShowUmp|switchElementBtn/.test(t[k2].divElt.className)) { sw = t[k2]; break; } }
          if (sw) { try { sw.handleControllerEvent('select'); } catch(e){} } })()""")
        p.wait_for_timeout(900)
        out["kpi_per_scherm"][ctxt + "_ump"] = h.ev(RECT_JS, ".EcoStatusCtrl_FuelEfficiency_Container, .FuelConsumptionCtrlFuelEfficiencyArea, [class*='FuelEfficiencyContainer']")
        p.screenshot(path=os.path.join(SHOTS, "p5fix-%s.png" % ctxt.lower()))
        h.ev("""(function(){ var t = framework.getAppInstance('ecoenergy')._currentContextTemplate;
          var sw = null; for (var k2 in t) { if (t[k2] && t[k2].divElt && /SwitchView|ShowUmp|switchElementBtn/.test(t[k2].divElt.className)) { sw = t[k2]; break; } }
          if (sw) { try { sw.handleControllerEvent('select'); } catch(e){} } })()""")
        p.wait_for_timeout(600)
    # ---------- FuelConsumption staven + KPI ----------
    goto(h, "ecoenergy", "FuelConsumption", 2600)
    hide_panel(h)
    eco_data(h, "ISTOP")
    p.wait_for_timeout(1200)
    out["fuel"] = {
        "bars": h.ev(RECT_JS, ".FuelConsumptionCtrlCDFEBarGraphCore, .FuelConsumptionCtrlCDFEBarGraphCoreCurrent, .FuelConsumptionCtrlCDFEBarGraphCoreCurrentGreen, .FuelConsumptionCtrlCDFEBarGraphCoreRight, .FuelConsumptionCtrlCDFEBarGraphCoreGreenRight, .FuelConsumptionCtrlCFERBarGraphCore, .FuelConsumptionCtrlCFERBarGraphCoreCurrent, .FuelConsumptionCtrlCDFEBarGraphCap, .FuelConsumptionCtrlCDFEBarGraphCapRight, .FuelConsumptionCtrlCFERBarGraphCap"),
        "effarea": h.ev(RECT_JS, ".FuelConsumptionCtrlFuelEfficiencyArea, h2.FuelConsumptionCtrlFuelEfficiencyTitle, .FuelConsumptionCtrlFuelEfficiencyThisDrive, .FuelConsumptionCtrlFuelEfficiencyValue, .FuelConsumptionCtrlFuelEfficiencyUnit"),
        "kpi": h.ev(RECT_JS, "[class*='FuelEfficiencyContainer']"),
        "clock": h.ev(RECT_JS, "[class*='SbClock'], [class*='StatusBar'] [class*='Clock']"),
    }
    p.screenshot(path=os.path.join(SHOTS, "p5fix-fuel.png"))
    # ---------- Effectiviteit ----------
    goto(h, "ecoenergy", "Effectiveness", 2600)
    hide_panel(h)
    h.mmui(sysmsg("TreeData", {"LeavesIcon_growth": 3, "TreeGrowth": {"TreeIcon_growth": 3}}, "ecoenergy"))
    p.wait_for_timeout(1000)
    out["effect"] = {
        "ctrl": h.ev(RECT_JS, ".EcoEffectCtrl"),
        "trees": h.ev(RECT_JS, ".EcoEffectCtrl .treeWithTwoLeaves, .EcoEffectCtrl .treeWithThreeLeaves, .EcoEffectCtrl .fullBlownTree, .EcoEffectCtrl .tree, .treeBackground, .treeValue"),
        "percent": h.ev(RECT_JS, ".percentDiv, .EcoEffectCtrl canvas, [class*='percent']"),
        "times": h.ev(RECT_JS, ".iStopValues, .timeValues, .totalTime, [class*='iStopTime'], [class*='totTime'], [class*='TimeValue']"),
    }
    p.screenshot(path=os.path.join(SHOTS, "p5fix-effect.png"))
    # ---------- TPMS bubbel tekst ----------
    goto(h, "ecoenergy", "ControlStatus", 2600)
    hide_panel(h)
    h.mmui(sysmsg("iStopModeCntrlStatus", {"iStop_ModeStatus": "STATUS"}, "ecoenergy"))
    h.mmui(sysmsg("WarningStatus", {"WarningList": {"Warning_count": 1, "Warning_Values": [21]}}, "warnguide"))
    p.wait_for_timeout(1000)
    out["tpms"] = h.ev(RECT_JS, ".B2EcoTpmsL, .B2EcoTpmsR")
    p.screenshot(path=os.path.join(SHOTS, "p5fix-tpms.png"))
    out["missing"] = sorted(set(h.missing))
    out["pageerrors"] = list(h.pageerrors)
    json.dump(out, open(os.path.join(HERE, "probe_p5fix.json"), "w"), indent=1)
    print(json.dumps(out, indent=1)[:6000])
    h.stop()

if __name__ == "__main__":
    main()
