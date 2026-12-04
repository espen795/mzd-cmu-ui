#!/usr/bin/env python3
"""probe_p5v2.py -- diagnose (reviewronde 2) Time/Effect/Fuel DOM in de draaiende v74-GUI. Alleen lezen."""
import os, sys, json
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import run_p5_eco as R
out = {}
DUMP = """(sel) => { var o = [], els = document.querySelectorAll(sel);
  for (var i = 0; i < els.length; i++) { var e = els[i], r = e.getBoundingClientRect(), cs = getComputedStyle(e);
    o.push({cls: (typeof e.className === 'string' ? e.className : e.id), id: e.id, tag: e.tagName, rect: [Math.round(r.left), Math.round(r.top), Math.round(r.width), Math.round(r.height)],
      disp: cs.display, vis: cs.visibility, pos: cs.position, ov: cs.overflow, bg: cs.backgroundImage.replace(/^.*\\//,''), bgc: cs.backgroundColor, color: cs.color, fs: cs.fontSize,
      txt: (e.childNodes.length && e.childNodes[0].nodeType === 3 ? e.childNodes[0].nodeValue : (e.textContent||'')).slice(0, 40)}); }
  return o; }"""
def main():
    h = R.MountHarness(); p = h.start(); p.wait_for_timeout(2500)
    h.ev("framework.localize.setLanguage('nl_NL', false)"); p.wait_for_timeout(700)
    h.mmui(R.sysmsg("FuelType", {"FuelType": 0}), R.sysmsg("StatusMenu", {"statusMenu": {"appName": "ecoenergy", "appStatus": "Available"}}, "system"),
           R.sysmsg("WarningStatus", {"WarningList": {"Warning_count": 0, "Warning_Values": [0, 0, 0]}}, "warnguide"))
    p.wait_for_timeout(1200)
    R.goto(h, "system", "HomeScreen", 2200); h.mount(); R.goto(h, "ecoenergy", "FuelConsumption", 2400)
    p.keyboard.press("m"); p.wait_for_timeout(300); p.keyboard.press("n"); p.wait_for_timeout(400); p.keyboard.press("Enter"); p.wait_for_timeout(1600)
    R.eco_data(h); p.wait_for_timeout(900)
    R.goto(h, "ecoenergy", "ControlStatus", 2600)
    out["panel_parent"] = h.ev("""() => { var p = document.querySelector('.OemplusInjPanel'); var c = document.querySelector('.EcoStatusCtrl');
       return {pp: p && p.parentNode.className, ctrlInTmpl: !!(p && c && p.parentNode.contains(c)), ctrlParent: c && c.parentNode.className, z: p && getComputedStyle(p).zIndex}; }""")
    out["panel_open"] = h.ev(DUMP, ".EcoStatusCtrl_FuelEfficiency_Container, [class*=iStop_Status_], .B2EcoTpmsL")
    R.hide_panel(h)
    R.set_mode(h, "TIME"); R.set_time(h, 42, 931); p.wait_for_timeout(1200)
    out["time"] = h.ev(DUMP, ".EcoStatusCtrl_iStop_Container, .EcoStatusCtrl_iStop_Container *")
    p.screenshot(path=os.path.join(R.SHOTS, "probe2-time.png"))
    R.goto(h, "ecoenergy", "Effectiveness", 2600); R.hide_panel(h); R.set_tree(h, 3); p.wait_for_timeout(900)
    out["effect"] = h.ev(DUMP, ".EcoEffectCtrl, .EcoEffectCtrl *")
    R.goto(h, "ecoenergy", "FuelConsumption", 2600); R.hide_panel(h); R.eco_data(h); p.wait_for_timeout(1200)
    out["fuel"] = h.ev(DUMP, ".FuelConsumptionCtrl, .FuelConsumptionCtrl *")
    out["missing"] = sorted(set(h.missing))
    json.dump(out, open(os.path.join(HERE, "probe_p5v2.json"), "w"), indent=1)
    h.stop()
if __name__ == "__main__":
    main()
