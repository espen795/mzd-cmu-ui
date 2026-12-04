// Node-test Fable-B statisch met vangnet (2026-12-03, fixronde na o@m-review REVIEW-B2-STATISCH-o@m.md):
// Loads the ACTUALLY generated apps/system/controls/MainMenu/js/MainMenuCtrl.js from
// overlay/ in a vm context with a mock framework/log/DOM, plus the real
// src/OemplusInject.js (B1: export must have runtimeOn) and the autostart block from the uib2 systemApp.js.
//
// Scenario's:
//   a) normaal: B2, registerCtrlLoaded 1x, CSS-link = MainMenuCtrl.css, body.OemplusB2Home
//   b) B2-constructor gooit VROEG (createStructure, vóór body.addEventListener): origineel op dezelfde
//      plek, parentDiv schoon, vlag gezet, CSS -> -orig.css
//   b2) B2-constructor gooit LAAT (_setFocus, ná body.addEventListener) [T3]: body-luisteraars opgeruimd,
//       addEventListener hersteld via prototype-pad (hasOwnProperty false, geen stapeling) [B4]
//   b3) idem maar body heeft addEventListener als EIGEN property: herstel naar de originele eigen functie [B4]
//   c) vlag vooraf gezet: origineel, geen B2-code, CSS -> -orig.css
//   d) bewaakte B2-methode gooit (gesaboteerd VÓÓR newHome, prototype) [T2]: geen exceptie naar buiten,
//      vlag gezet, CSS blijft MainMenuCtrl.css (B3: levende B2-home houdt B2-CSS), body-klasse blijft;
//      volgende Home origineel + CSS -> -orig.css
//   e) vlag gewist ("B2 aan" na terugval): volgende Home B2, CSS terug naar MainMenuCtrl.css
//   f) origineel- en B2-deel byte-gelijk aan bron min laatste regel; B6-structuur (try/catch om B2-IIFE,
//      selector checkt MainMenuCtrlB2 && !OemplusB2Off)
//   g) autostart-blok met ECHT OemplusInject.js geladen via mock loadScript [T1]: runtimeOn aangeroepen
//   h) B1/B7: OemplusInject exporteert runtimeOn; apply() raakt window.OemplusB2Off NIET aan (bron-scan),
//      alleen b2On wist de vlag; runtime: runtimeOn() wist een gezette vlag niet
//   i) stapeling: 3x B2-opbouw achter elkaar -> addEventListener nooit een wrapper (hasOwnProperty false)
//
// Gebruik: timeout 120 node guard-v2/tests/b2-static-node-test.js   (exit 0 = OK)
"use strict";
const fs = require("fs");
const path = require("path");
const vm = require("vm");
const crypto = require("crypto");

const REPO = path.resolve(__dirname, "..", "..");
const OVL = path.join(REPO, "overlay");
const SRC = path.join(REPO, "src");
const MERGED = path.join(OVL, "apps/system/controls/MainMenu/js/MainMenuCtrl.js");
const ORIG = path.join(REPO, "stock/v74/jci/gui/apps/system/controls/MainMenu/js/MainMenuCtrl.js");
const B2SRC = path.join(REPO, "overlay-src/apps/system/controls/MainMenu/js/MainMenuCtrl-oemplusb2.js");
const SYSAPP = path.join(OVL, "apps/system/js/systemApp.js");
const INJECT = path.join(SRC, "OemplusInject.js");

let pass = 0, fail = 0;
function ok(name, cond, detail) {
  if (cond) { pass++; console.log("PASS " + name + (detail ? "  -- " + detail : "")); }
  else { fail++; console.log("FAIL " + name + (detail ? "  -- " + detail : "")); }
}
const md5 = (p) => crypto.createHash("md5").update(fs.readFileSync(p)).digest("hex");
const href = (ctx) => ctx.mmLink.getAttribute("href") || "";
const isB2Css = (ctx) => /MainMenu\/css\/MainMenuCtrl\.css$/.test(href(ctx)) && !/-orig\.css$/.test(href(ctx));
const isOrigCss = (ctx) => /-orig\.css$/.test(href(ctx));

// ---------- minimale DOM-mock (Presto-achtig: addEventListener zit op het PROTOTYPE van body) ----------
function makeEl(tag) {
  const el = {
    tagName: tag, children: [], childNodes: [], parentNode: null, style: {},
    _cls: new Set(), _attrs: {}, _listeners: [], id: "", className: "",
    appendChild(c) { c.parentNode = el; el.children.push(c); el.childNodes.push(c); return c; },
    removeChild(c) { const i = el.children.indexOf(c); if (i >= 0) { el.children.splice(i, 1); el.childNodes.splice(el.childNodes.indexOf(c), 1); } c.parentNode = null; return c; },
    insertBefore(c, ref) { c.parentNode = el; const i = el.childNodes.indexOf(ref); if (i >= 0) el.childNodes.splice(i, 0, c); else el.childNodes.push(c); el.children = el.childNodes.slice(); return c; },
    get lastChild() { return el.childNodes[el.childNodes.length - 1] || null; },
    get nextSibling() { if (!el.parentNode) return null; const s = el.parentNode.childNodes; const i = s.indexOf(el); return s[i + 1] || null; },
    addEventListener(t, f, c) { el._listeners.push([t, f, c]); },
    removeEventListener(t, f, c) { el._listeners = el._listeners.filter((l) => !(l[0] === t && l[1] === f)); },
    setAttribute(k, v) { el._attrs[k] = v; if (k === "href") el.href = v; if (k === "class") { el._cls = new Set(String(v).split(/\s+/).filter(Boolean)); el.className = v; } },
    getAttribute(k) { return (k in el._attrs) ? el._attrs[k] : (k === "href" ? (el.href || null) : (k === "class" ? (el.className || null) : null)); },
    get classList() {
      return {
        add(c) { el._cls.add(c); el.className = Array.from(el._cls).join(" "); },
        remove(c) { el._cls.delete(c); el.className = Array.from(el._cls).join(" "); },
        contains(c) { return el._cls.has(c); }
      };
    },
    querySelector() { return null; },
    getBoundingClientRect() { return { left: 0, top: 0, width: 100, height: 20, right: 100, bottom: 20 }; },
    set innerHTML(v) { el._html = v; }, get innerHTML() { return el._html || ""; },
    set textContent(v) { el._text = v; }, get textContent() { return el._text || ""; },
    bind(o) { return o; }
  };
  Object.defineProperty(el, "offsetTop", { get() { return 0; } });
  Object.defineProperty(el, "offsetWidth", { get() { return 100; } });
  Object.defineProperty(el, "offsetHeight", { get() { return 20; } });
  return el;
}

// body met addEventListener op het PROTOTYPE (zoals Presto); evt. als eigen property (voor het B4-pad)
function makeBody(ownAdd) {
  const proto = {
    _ls: [],
    addEventListener(t, f, c) { proto._ls.push([t, f, c]); },
    removeEventListener(t, f, c) { proto._ls = proto._ls.filter((l) => !(l[0] === t && l[1] === f)); }
  };
  const body = Object.create(proto);
  const el = makeEl("body");
  // kopieer de element-methoden/props naar body, maar laat add/removeEventListener via het prototype gaan
  for (const k of Object.keys(el)) {
    if (k === "addEventListener" || k === "removeEventListener") continue;
    try { body[k] = el[k]; } catch (e) { }
  }
  Object.defineProperty(body, "classList", { get: el.classList ? Object.getOwnPropertyDescriptor(el, "classList").get.bind(el) : undefined });
  // classList getter gebruikt el intern; definieren als own getter op body die el's set gebruikt
  Object.defineProperty(body, "classList", {
    get() {
      return {
        add(c) { el._cls.add(c); el.className = Array.from(el._cls).join(" "); },
        remove(c) { el._cls.delete(c); el.className = Array.from(el._cls).join(" "); },
        contains(c) { return el._cls.has(c); }
      };
    }
  });
  Object.defineProperty(body, "_cls", { get() { return el._cls; } });
  if (ownAdd) {
    body.addEventListener = function (t, f, c) { proto._ls.push([t, f, c]); };
    body.removeEventListener = function (t, f, c) { proto._ls = proto._ls.filter((l) => !(l[0] === t && l[1] === f)); };
  }
  body.__protoLs = proto._ls;
  body.__proto = proto;   // test-hulpmiddel (echte Presto heeft dit ook)
  return body;
}

function makeContext(opts) {
  opts = opts || {};
  const head = makeEl("head");
  const body = makeBody(opts.ownBodyAdd);
  const mmLink = makeEl("link");
  mmLink.setAttribute("href", "apps/system/controls/MainMenu/css/MainMenuCtrl.css");
  head.appendChild(mmLink);
  const logs = [];
  const regCalls = [];
  const framework = {
    registerCtrlLoaded(name) { regCalls.push(name); },
    getAppInstance() { return opts.systemApp || null; },
    getCurrentApp() { return "system"; },
    getCurrCtxtId() { return "HomeScreen"; },
    getCurrUiaId() { return "system"; },
    _callHandleContext: function () { },
    _transitionChange: function () { },
    _appInstances: opts.sysApp ? { system: {} } : {},
    common: {
      getCurrentTime() { return 1700000000000; },
      statusBar: {},
      startTimedSbn: function () { }, showStateSbn: function () { }, endStateSbn: function () { }, cancelTimedSbn: function () { }
    }
  };
  const log = {
    addSrcFile() {}, info(m) { logs.push("INFO " + m); }, warn(m) { logs.push("WARN " + m); },
    debug(m) { logs.push("DEBUG " + m); }, error(m) { logs.push("ERROR " + m); }
  };
  const document = {
    body,
    createElement(tag) { return makeEl(tag); },
    querySelector(sel) { return sel === "head" ? head : null; },
    querySelectorAll(sel) { return sel === "link" ? head.childNodes.filter((c) => c.tagName === "link") : []; }
  };
  const sandbox = {
    document, framework, log,
    setTimeout, clearTimeout, setInterval: () => 0, clearInterval: () => {},
    console: { log() {} }, Date, Math, JSON, Object, Array, String, Number, Boolean, Error, RegExp, isNaN
  };
  sandbox.window = sandbox;            // window === global, zoals in Opera
  sandbox.globalThis = sandbox;
  vm.createContext(sandbox);
  return { sandbox, framework, log, logs, regCalls, body, head, mmLink };
}

function loadMerged(ctx) {
  const src = fs.readFileSync(MERGED, "utf8");
  vm.runInContext(src, ctx.sandbox, { filename: "MainMenuCtrl.js" });
}

function newHome(ctx) {
  const parentDiv = makeEl("div");
  ctx.sandbox.arguments0 = parentDiv;
  const inst = vm.runInContext("new MainMenuCtrl('system', arguments0, 'ctrl', {})", ctx.sandbox);
  return { parentDiv, inst };
}

// ---------- f) statische byte-gelijkheid + B6-structuur ----------
{
  const orig = fs.readFileSync(ORIG, "utf8");
  const b2 = fs.readFileSync(B2SRC, "utf8");
  const merged = fs.readFileSync(MERGED, "utf8");
  const stripLast = (s) => {
    const t = s.replace(/\r\n/g, "\n").replace(/\s+$/, "");
    const i = t.lastIndexOf('framework.registerCtrlLoaded("MainMenuCtrl");');
    return t.slice(0, i).replace(/\s+$/, "") + "\n";
  };
  ok("f origineel-deel byte-gelijk aan v74-dump min laatste regel", stripLast(orig) !== "" && merged.indexOf(stripLast(orig)) !== -1);
  ok("f B2-deel byte-gelijk aan MainMenuCtrl-oemplusb2.js min laatste regel", merged.indexOf(stripLast(b2)) !== -1);
  // B6: B2-IIFE in try/catch met terugval null; selector controleert MainMenuCtrlB2
  ok("f B6: B2-IIFE in try/catch (generator)", /var MainMenuCtrlB2 = \(function \(\)\s*\{\s*try\s*\{/.test(merged.replace(/\r\n/g, "\n")));
  ok("f B6: selector checkt MainMenuCtrlB2 && !window.OemplusB2Off", /if \(MainMenuCtrlB2 && !window\.OemplusB2Off\)/.test(merged.replace(/\r\n/g, "\n")));
  ok("f B6: prototype = (MainMenuCtrlB2 || MainMenuCtrlOrig).prototype", /MainMenuCtrl\.prototype = \(MainMenuCtrlB2 \|\| MainMenuCtrlOrig\)\.prototype;/.test(merged.replace(/\r\n/g, "\n")));
}

// ---------- a) normaal ----------
{
  const ctx = makeContext();
  loadMerged(ctx);
  ok("a registerCtrlLoaded precies 1x aangeroepen bij laden", ctx.regCalls.length === 1 && ctx.regCalls[0] === "MainMenuCtrl", JSON.stringify(ctx.regCalls));
  const { parentDiv, inst } = newHome(ctx);
  ok("a instantie is B2", !!(inst && inst._b2));
  ok("a prototype wijst naar B2 (heeft _b2Start)", typeof ctx.sandbox.MainMenuCtrl.prototype._b2Start === "function");
  ok("a body.OemplusB2Home gezet door B2", ctx.body.classList.contains("OemplusB2Home"));
  ok("a CSS-link = B2 (MainMenuCtrl.css)", isB2Css(ctx), href(ctx));
  ok("a parentDiv bevat precies 1 control-div", parentDiv.childNodes.length === 1, "children=" + parentDiv.childNodes.length);
  ok("a addEventListener NIET als eigen property na B2-opbouw (geen stapeling)", ctx.body.hasOwnProperty("addEventListener") === false);
  ok("a addEventListener is de prototype-methode", ctx.body.addEventListener === ctx.body.__proto.addEventListener);
}

// ---------- b) B2-constructor gooit VROEG (createStructure, vóór body.addEventListener) ----------
{
  const ctx = makeContext();
  loadMerged(ctx);
  vm.runInContext("MainMenuCtrlB2.prototype.createStructure = function () { throw new Error('test: B2-ctor faalt vroeg'); };", ctx.sandbox);
  const { parentDiv, inst } = newHome(ctx);
  ok("b terugval: instantie is origineel (geen _b2)", !!(inst && !inst._b2));
  ok("b parentDiv schoon (geen halve B2-DOM)", parentDiv.childNodes.length === 1 && parentDiv.childNodes[0] === inst.divElt, "children=" + parentDiv.childNodes.length);
  ok("b vlag OemplusB2Off gezet", ctx.sandbox.OemplusB2Off === true);
  ok("b CSS-link gewisseld naar origineel", isOrigCss(ctx), href(ctx));
  ok("b addEventListener hersteld (prototype-pad, hasOwnProperty false)", ctx.body.hasOwnProperty("addEventListener") === false && ctx.body.addEventListener === ctx.body.__proto.addEventListener);
  ok("b geen exceptie naar de framework (new slaagde)", true);
  ok("b logregel over terugval", ctx.logs.some((l) => l.indexOf("fallback") !== -1 || l.indexOf("B2 uit") !== -1), ctx.logs.slice(-3).join(" | "));
  vm.runInContext("delete MainMenuCtrlB2.prototype.createStructure;", ctx.sandbox);
  const h2 = newHome(ctx);
  ok("b volgende Home (vlag gezet) is origineel", !(h2.inst && h2.inst._b2));
  ok("b volgende Home houdt -orig.css", isOrigCss(ctx), href(ctx));
}

// ---------- b2) B2-constructor gooit LAAT (_setFocus, ná body.addEventListener) [T3+B4 prototype-pad] ----------
{
  // referentie: hoeveel body-luisteraars voegt een SCHONE originele Home toe?
  const ref = makeContext();
  ref.sandbox.OemplusB2Off = true;
  loadMerged(ref);
  newHome(ref);
  const origAdds = ref.body.__proto._ls.length;
  const ctx = makeContext();   // body.addEventListener op prototype
  loadMerged(ctx);
  vm.runInContext("MainMenuCtrlB2.prototype._setFocus = function () { throw new Error('test: B2-ctor faalt laat'); };", ctx.sandbox);
  const { inst } = newHome(ctx);
  ok("b2 laat-fout: terugval naar origineel", !!(inst && !inst._b2));
  ok("b2 vlag gezet", ctx.sandbox.OemplusB2Off === true);
  ok("b2 CSS -> origineel", isOrigCss(ctx), href(ctx));
  ok("b2 body-luisteraars van halve B2 opgeruimd (alleen die van het origineel blijven)", ctx.body.__proto._ls.length === origAdds,
     "ls=" + ctx.body.__proto._ls.length + " (origineel voegt " + origAdds + " toe)");
  ok("b2 addEventListener hersteld: hasOwnProperty false", ctx.body.hasOwnProperty("addEventListener") === false);
  ok("b2 addEventListener === originele prototype-methode (geen wrapper/stapeling)", ctx.body.addEventListener === ctx.body.__proto.addEventListener);
}

// ---------- b3) idem, maar body.addEventListener is een EIGEN property [B4 eigen-property-pad] ----------
{
  const ref = makeContext({ ownBodyAdd: true });
  ref.sandbox.OemplusB2Off = true;
  loadMerged(ref);
  newHome(ref);
  const origAdds = ref.body.__proto._ls.length;
  const ctx = makeContext({ ownBodyAdd: true });
  loadMerged(ctx);
  const ownFn = ctx.body.addEventListener;
  ok("b3 setup: addEventListener is eigen property", ctx.body.hasOwnProperty("addEventListener") === true);
  vm.runInContext("MainMenuCtrlB2.prototype._setFocus = function () { throw new Error('test: B2-ctor faalt laat (own)'); };", ctx.sandbox);
  const { inst } = newHome(ctx);
  ok("b3 laat-fout: terugval naar origineel", !!(inst && !inst._b2));
  ok("b3 eigen addEventListener TERUGgezet (hasOwnProperty true)", ctx.body.hasOwnProperty("addEventListener") === true);
  ok("b3 addEventListener === originele eigen functie (geen wrapper)", ctx.body.addEventListener === ownFn);
  ok("b3 body-luisteraars van halve B2 opgeruimd", ctx.body.__proto._ls.length === origAdds,
     "ls=" + ctx.body.__proto._ls.length + " (origineel voegt " + origAdds + " toe)");
}

// ---------- c) vlag vooraf gezet ----------
{
  const ctx = makeContext();
  ctx.sandbox.OemplusB2Off = true;
  loadMerged(ctx);
  vm.runInContext("var _origB2Start = MainMenuCtrlB2.prototype._b2Start; MainMenuCtrlB2.prototype._b2Start = function () { window.__b2Ran = true; return _origB2Start.apply(this, arguments); };", ctx.sandbox);
  const { inst } = newHome(ctx);
  ok("c vlag gezet: origineel gebouwd", !(inst && inst._b2));
  ok("c geen B2-code uitgevoerd", ctx.sandbox.__b2Ran !== true);
  ok("c lastHome = origineel", ctx.sandbox.OemplusB2LastHome === "origineel");
  ok("c CSS-link -> -orig.css bij origineel Home (B2)", isOrigCss(ctx), href(ctx));
}

// ---------- d) bewaakte B2-methode gooit (gesaboteerd VÓÓR newHome) [T2 + B3] ----------
{
  const ctx = makeContext();
  loadMerged(ctx);
  vm.runInContext("MainMenuCtrlB2.prototype.handleControllerEvent = function () { throw new Error('test: methode gooit'); };", ctx.sandbox);
  const { inst } = newHome(ctx);
  ok("d setup: B2-instantie gebouwd (bewaker wikkelt de gesaboteerde prototype-methode)", !!(inst && inst._b2));
  let threw = false, r;
  try { r = inst.handleControllerEvent("cw"); } catch (e) { threw = true; }
  ok("d bewaakte methode gooit NIET naar buiten", !threw, "ret=" + r);
  ok("d vlag gezet na methode-fout", ctx.sandbox.OemplusB2Off === true);
  ok("d B3: CSS blijft MainMenuCtrl.css (levende B2-home houdt B2-CSS)", isB2Css(ctx), href(ctx));
  ok("d B3: body.OemplusB2Home blijft staan (levende instantie)", ctx.body.classList.contains("OemplusB2Home"));
  const h2 = newHome(ctx);
  ok("d volgende Home is origineel", !(h2.inst && h2.inst._b2));
  ok("d volgende Home wisselt CSS -> -orig.css", isOrigCss(ctx), href(ctx));
  ok("d volgende Home haalt B2-body-klassen weg", !ctx.body.classList.contains("OemplusB2Home"));
}

// ---------- e) vlag gewist -> weer B2 (na terugval) ----------
{
  const ctx = makeContext();
  loadMerged(ctx);
  ctx.sandbox.OemplusB2Off = true;      // "B2 uit"
  const h1 = newHome(ctx);
  ok("e setup: met vlag is Home origineel", !(h1.inst && h1.inst._b2));
  ok("e setup: CSS = -orig.css", isOrigCss(ctx), href(ctx));
  ctx.sandbox.OemplusB2Off = false;     // eco-paneel "B2 aan"
  const h2 = newHome(ctx);
  ok("e vlag gewist: volgende Home is B2", !!(h2.inst && h2.inst._b2));
  ok("e B2: CSS terug naar MainMenuCtrl.css bij B2-home", isB2Css(ctx), href(ctx));
  ok("e lastHome = B2", ctx.sandbox.OemplusB2LastHome === "B2");
}

// ---------- i) stapeling-check: 3x B2-opbouw achter elkaar ----------
{
  const ctx = makeContext();
  loadMerged(ctx);
  let stapel = false;
  for (let i = 0; i < 3; i++) {
    const h = newHome(ctx);
    if (!(h.inst && h.inst._b2)) { stapel = true; break; }
    if (ctx.body.hasOwnProperty("addEventListener") || ctx.body.addEventListener !== ctx.body.__proto.addEventListener) { stapel = true; }
  }
  ok("i 3x B2-opbouw: addEventListener nooit gestapeld/hersteld", !stapel);
}

// ---------- h) B1/B7: echt OemplusInject.js geladen; export + bron-scans ----------
{
  const injectSrc = fs.readFileSync(INJECT, "utf8");
  // B1: export bevat runtimeOn (en apply als interne alias is toegestaan, maar runtimeOn moet er zijn)
  ok("h B1: export bevat runtimeOn", /window\.OemplusInject = \{[^}]*runtimeOn\s*:\s*apply/s.test(injectSrc.replace(/\r\n/g, "\n")));
  // B7: apply() mag OemplusB2Off niet wissen; alleen b2On wist de vlag
  const norm = injectSrc.replace(/\r\n/g, "\n");
  const iApply = norm.indexOf("function apply()");
  const iRevert = norm.indexOf("function revert(");
  const iB2On = norm.indexOf("function b2On(");
  const iB2Off = norm.indexOf("function b2Off(");
  // alleen toewijzingen tellen (commentaar mag het woord bevatten)
  const applyBody = iApply >= 0 && iRevert > iApply ? norm.slice(iApply, iRevert) : "";
  ok("h B7: apply() bevat geen OemplusB2Off-toewijzing", iApply >= 0 && iRevert > iApply && !/OemplusB2Off\s*=/.test(applyBody),
     applyBody.split("\n").filter((l) => l.indexOf("OemplusB2Off") !== -1).join(" | "));
  ok("h B7: b2On() wist de vlag (enige plaats)", iB2On >= 0 && iB2Off > iB2On && /OemplusB2Off\s*=\s*false/.test(norm.slice(iB2On, iB2Off)));

  // runtime: laad het echte bestand in een mock-context
  const ctx = makeContext({ sysApp: true });
  const utility = {
    loadCss() { }, loadScript() { }
  };
  ctx.sandbox.utility = utility;
  vm.runInContext(injectSrc, ctx.sandbox, { filename: "OemplusInject.js" });
  const OI = ctx.sandbox.OemplusInject;
  ok("h runtime: window.OemplusInject aanwezig na laden", !!OI);
  ok("h B1 runtime: typeof OemplusInject.runtimeOn === 'function'", OI && typeof OI.runtimeOn === "function");
  ok("h runtime: export = {version, attach, b2On, b2Off, runtimeOn, status, _liveLog} (apply niet direct)",
     OI && ["version", "attach", "b2On", "b2Off", "runtimeOn", "status", "_liveLog"].every((k) => k in OI) && !("apply" in OI));
  // B7 runtime: een gezette vlag moet door runtimeOn() NIET gewist worden
  ctx.sandbox.OemplusB2Off = true;
  let rtErr = null;
  try { OI.runtimeOn(); } catch (e) { rtErr = e; }
  ok("h B7 runtime: runtimeOn() wist de gezette vlag NIET", ctx.sandbox.OemplusB2Off === true, "err=" + rtErr);
  // R1: runtime staat al aan (autostart na terugval), vlag gezet -> eco "B2 aan" moet de vlag toch wissen
  let r1cb = null, r1Err = null;
  try { OI.b2On(function (ok2) { r1cb = ok2; }); } catch (e) { r1Err = e; }
  ok("h R1: b2On() bij runtime al aan wist de vlag (volgende Home B2)", ctx.sandbox.OemplusB2Off === false && r1cb === true, "vlag=" + ctx.sandbox.OemplusB2Off + " cb=" + r1cb + " err=" + r1Err);
}

// ---------- g) autostart-blok uit de uib2-systemApp.js, met ECHT OemplusInject via loadScript [T1] ----------
{
  const full = fs.readFileSync(SYSAPP, "utf8");
  const i = full.indexOf("/* OEMPLUS-B2-AUTOSTART");
  ok("g autostart-blok aanwezig in uib2-systemApp.js", i >= 0);
  const src = full.slice(i);
  const nsrc = src.replace(/\r\n/g, "\n");
  ok("g blok roept runtimeOn aan (B1)", /window\.OemplusInject\.runtimeOn\s*\(\s*\)/.test(nsrc));
  ok("g blok checkt typeof runtimeOn === 'function'", /typeof window\.OemplusInject\.runtimeOn === "function"/.test(nsrc));

  function runAuto(opts) {
    return new Promise((res) => {
      const logs = [];
      let loads = 0, rtCalls = 0;
      const timers = [];
      const ctx = makeContext({ sysApp: false });
      const sandbox = ctx.sandbox;
      sandbox.utility = {
        loadCss() { loads++; },
        loadScript() {
          loads++;
          if (!opts.noInject) {
            vm.runInContext(fs.readFileSync(INJECT, "utf8"), sandbox, { filename: "OemplusInject.js" });
            const o = sandbox.OemplusInject;
            if (o && typeof o.runtimeOn === "function") {
              const rt = o.runtimeOn;
              o.runtimeOn = function () { rtCalls++; try { return rt.apply(this, arguments); } catch (e) { } };
            }
          }
        }
      };
      sandbox.setTimeout = (f) => { timers.push(f); };
      sandbox.clearTimeout = () => { };
      vm.runInContext(src, sandbox, { filename: "autostart-blok" });
      let n = 0;
      const step = () => {
        n++;
        if (opts.sysAt !== undefined && n >= opts.sysAt) { sandbox.framework._appInstances = { system: {} }; }
        const t = timers.splice(0);
        t.forEach((f) => { try { f(); } catch (e) { } });
        if (n > 12 || rtCalls > 0) { res({ logs, loads, rtCalls, n }); return; }
        step();
      };
      step();
    });
  }

  (async () => {
    const r1 = await runAuto({ sysAt: 3 });
    ok("g T1: system-app laat (t=3): echt OemplusInject geladen + runtimeOn() aangeroepen", r1.loads >= 2 && r1.rtCalls === 1, JSON.stringify({ loads: r1.loads, rtCalls: r1.rtCalls }));
    const r2 = await runAuto({ sysAt: 999 });
    ok("g zonder system-app: runtimeOn NIET aangeroepen", r2.rtCalls === 0, JSON.stringify({ loads: r2.loads, rtCalls: r2.rtCalls }));
    const r3 = await runAuto({ sysAt: 2, noInject: true });
    ok("g inject laadt niet: runtimeOn NIET aangeroepen, geen crash", r3.rtCalls === 0);

    // ---------- j) v2.1 punt 9: "Wissel UI"-item (swapHook/swapUnhook/swapDeinit + toggelen) ----------
    {
      // mock systemApp-instantie zoals termHook/swapHook die expects
      function makeSysApp() {
        const items = [
          { appData: { appName: "ecoenergy", mmuiEvent: "SelectEcoEnergy" }, text1: "Brandstofverbruik" },
          { appData: { appName: "warnguide", mmuiEvent: "SelectWarnGuide" }, text1: "Waarschuwingshandleiding" }
        ];
        return {
          _masterApplicationDataList: { items, itemCount: items.length },
          _applicationsCtxtWiseAppNames: { Applications: ["ecoenergy", "warnguide"] },
          _contextTable: { Applications: { controlProperties: { List2Ctrl: { selectCallback: function () { return "orig"; } } } } },
          _currentContextTemplate: null
        };
      }
      const ctx = makeContext({ sysApp: true });
      const sys = makeSysApp();
      ctx.framework.getAppInstance = () => sys;
      ctx.framework._appInstances = { system: sys };
      ctx.sandbox.utility = { loadCss() {}, loadScript() {} };
      ctx.sandbox.WebSocket = function () { this.close = () => {}; };
      let homeEvents = [];
      ctx.framework.sendEventToMmui = (uia, ev) => { homeEvents.push(uia + "/" + ev); };
      vm.runInContext(fs.readFileSync(INJECT, "utf8"), ctx.sandbox, { filename: "OemplusInject.js" });
      const OI = ctx.sandbox.OemplusInject;
      OI.runtimeOn();   // zet o.a. swapHook aan

      const swapItems = () => sys._masterApplicationDataList.items.filter((it) => it.appData && it.appData.appName === "oemplusuiswap");
      ok("j swapHook: item toegevoegd aan _masterApplicationDataList", swapItems().length === 1, "items=" + sys._masterApplicationDataList.items.map((i) => i.appData.appName).join(","));
      ok("j swapHook: appName in _applicationsCtxtWiseAppNames.Applications", sys._applicationsCtxtWiseAppNames.Applications.indexOf("oemplusuiswap") !== -1);
      // v2.2 fixronde B2: apply() draait swapHook() VÓÓR termHook()/ritHook(); swapHook wrappt zich over een
      // evt. bestaande oemplus-laag heen (swapMakeWrapper), termHook slaat over als er al een swap-wrapper
      // zit, ritHook wrappt zich boven swap/term. Keten in deze mock: orig <- swap <- rit.
      // De BUITENSTE laag is de rit-wrapper; een swap-select moet DAARDOOR naar de swap-laag eronder. */
      const cb0 = sys._contextTable.Applications.controlProperties.List2Ctrl.selectCallback;
      // v2.3: keten-volgorde is niet meer de fix (live bereikte de tik de STOCK _menuItemSelectCallback); zie scenario k.
      ok("j swapHook: idempotent (2e runtimeOn voegt geen 2e item toe)", (OI.runtimeOn(), swapItems().length === 1));
      ok("j swapLabel bij B2 aan = 'naar OEM'", swapItems()[0].text1 === "Wissel UI: naar OEM", swapItems()[0].text1);

      // toggle: B2 aan -> b2Off (vlag gezet) + IntentHome naar MMUI
      const cb = sys._contextTable.Applications.controlProperties.List2Ctrl.selectCallback;
      const rSwap = cb(null, { appName: "oemplusuiswap" }, {});
      ok("j toggle B2 aan: selectCallback geeft true (afgehandeld, niets naar MMUI behalve IntentHome)", rSwap === true, "r=" + rSwap);
      ok("j toggle B2 aan: vlag OemplusB2Off gezet (b2Off)", ctx.sandbox.OemplusB2Off === true);
      ok("j toggle: Global.IntentHome naar MMUI gestuurd (direct naar Home)", homeEvents.indexOf("common/Global.IntentHome") !== -1, JSON.stringify(homeEvents));
      ok("j toggle: label gewisseld naar 'naar B2'", swapItems()[0].text1 === "Wissel UI: naar B2", swapItems()[0].text1);

      // na b2Off/revert (F1, fixronde B2 v2.1): GEEN swapUnhook meer -- de swap-wrapper BLIJFT staan (reageert
      // alleen op SWAP_APP); item + appName blijven ook staan. W3-check v2.2: na revert heeft de
      // contextTable-callback ALLEEN nog de swap-marker (rit/term zijn LIFO weg; ritUnhook ziet de rit-wrapper
      // erboven en haalt hem weg, termUnhook ziet dan de swap-wrapper en laat term zitten... nee: in v2.2
      // zit term NIET in de keten (termHook slaat over bij swap-wrapper), dus na revert is alleen swap over).
      OI.b2Off();
      const cbA = sys._contextTable.Applications.controlProperties.List2Ctrl.selectCallback;
      ok("j F1 na b2Off: contextTable selectCallback swap-wrapper BLIJFT staan", cbA.oemplusSwapWrapper === true, "swap=" + (cbA.oemplusSwapWrapper === true) + " term=" + (cbA.oemplusTermWrapper === true) + " rit=" + (cbA.oemplusRitWrapper === true));
      ok("j W3 v2.2 na b2Off: rit-wrapper LIFO weg, alleen swap-marker over (term zat niet in de keten)", cbA.oemplusTermWrapper !== true && cbA.oemplusRitWrapper !== true, "term=" + (cbA.oemplusTermWrapper === true) + " rit=" + (cbA.oemplusRitWrapper === true));
      ok("j na b2Off: item BLIJFT in _masterApplicationDataList (bereikbaar na revert)", swapItems().length === 1, "items=" + sys._masterApplicationDataList.items.length);
      ok("j na b2Off: appName BLIJFT in _applicationsCtxtWiseAppNames", sys._applicationsCtxtWiseAppNames.Applications.indexOf("oemplusuiswap") !== -1);
      ok("j W2 na b2Off: label mee gewisseld naar 'naar B2' (revert zet swapLabel)", swapItems()[0].text1 === "Wissel UI: naar B2", swapItems()[0].text1);

      // F1.3 (o@m): tik na b2Off ZONDER runtimeOn (het echte pad in de OEM-stand, autostart draait 1x per boot):
      // de swap-wrapper moet de vlag wissen, true teruggeven en IntentHome sturen
      homeEvents = [];
      const cb2 = sys._contextTable.Applications.controlProperties.List2Ctrl.selectCallback;
      ok("j F1 re-hook NIET nodig: callback is nog de swap-wrapper", cb2.oemplusSwapWrapper === true);
      const rSwap2 = cb2(null, { appName: "oemplusuiswap" }, {});
      ok("j F1 toggle B2 uit (zonder runtimeOn): vlag gewist (b2On)", ctx.sandbox.OemplusB2Off === false, "vlag=" + ctx.sandbox.OemplusB2Off + " r=" + rSwap2);
      ok("j F1 toggle B2 uit (zonder runtimeOn): selectCallback geeft true (afgehandeld)", rSwap2 === true, "r=" + rSwap2);
      ok("j F1 toggle B2 uit: IntentHome gestuurd", homeEvents.indexOf("common/Global.IntentHome") !== -1, JSON.stringify(homeEvents));
      ok("j W2 na b2On: label mee gewisseld naar 'naar OEM'", swapItems()[0].text1 === "Wissel UI: naar OEM", swapItems()[0].text1);
      // andere appName in de OEM-stand moet ongewijzigd naar het origineel (orig geeft "orig" terug)
      const rOther = cb2(null, { appName: "ecoenergy" }, {});
      ok("j F1 tik ander appName in OEM-stand -> orig aangeroepen (ongewijzigd)", rOther === "orig", "r=" + rOther);

      // v2.2 live-pad nabootsen zoals List2Ctrl het echt aanroept: _itemSelect -> properties.selectCallback
      // (List2Ctrl.js r.5567). Bouw een levende List2Ctrl-achtige instantie: dataList uit
      // _buildApplicationsDataList (master + appNames), properties.selectCallback = de ctxtTable-callback
      // (zoals List2Tmplt dat doorgeeft aan de constructor, die hem in this.properties merge-t). Tik = _itemSelect.
      // LET OP: dit block staat VÓÓR de swapDeinit-simulatie (die item+appName weghaalt); de live-pad checks
      // gebruiken de nog-intacte lijsten. De "na b2Off"-check herstelt item+appName nadrukkelijk (echt pad).
      {
        const mkList2Ctrl = () => {
          const dataList = { itemCountKnown: true, itemCount: 0, items: [], vuiSupport: true };
          // _buildApplicationsDataList-equivalent: master items filteren op appNames (v74 systemApp.js r.2002)
          const names = sys._applicationsCtxtWiseAppNames.Applications;
          for (const it of sys._masterApplicationDataList.items) {
            if (it.appData.isVisible && names.indexOf(it.appData.appName) !== -1) { dataList.items.push(it); }
          }
          dataList.itemCount = dataList.items.length;
          const props = sys._contextTable.Applications.controlProperties.List2Ctrl;
          return {
            dataList,
            properties: { selectCallback: props.selectCallback, selectDisabledCallback: null },
            _itemSelect(itemIndex) {
              const appData = this.dataList.items[itemIndex].appData;
              if (this.dataList.items[itemIndex].disabled) { return false; }
              let result = this.properties.selectCallback(this, appData, { itemIndex, fromVui: false });
              if (undefined == result) { result = true; }
              return result;
            }
          };
        };
        // scenario: B2 aan, Applications open, tik op het Wissel UI-item via het LIVE pad
        let l2 = mkList2Ctrl();
        const idxSwap = l2.dataList.items.findIndex((it) => it.appData.appName === "oemplusuiswap");
        ok("j v2.2 live-pad: Wissel UI-item in de levende dataList (idx=" + idxSwap + ")", idxSwap >= 0, l2.dataList.items.map((i) => i.appData.appName).join(","));
        homeEvents = [];
        const logsBefore = ctx.logs.length;
        const rLive = l2._itemSelect(idxSwap);
        ok("j v2.2 live-pad: tik op Wissel UI via _itemSelect -> true (afgehandeld)", rLive === true, "r=" + rLive);
        ok("j v2.2 live-pad: vlag gezet (b2Off)", ctx.sandbox.OemplusB2Off === true, "vlag=" + ctx.sandbox.OemplusB2Off);
        ok("j v2.2 live-pad: IntentHome gestuurd", homeEvents.indexOf("common/Global.IntentHome") !== -1, JSON.stringify(homeEvents));
        ok("j v2.2 live-pad: handler logt 'OEMPLUS swap' (log.info, live te volgen)", ctx.logs.slice(logsBefore).some((l) => /OEMPLUS swap/.test(l)), JSON.stringify(ctx.logs.slice(logsBefore)));
        // ander item via hetzelfde live pad -> orig (stock _menuItemSelectCallback -> "orig" in deze mock).
        // Na de eerdere toggles is alleen het swap-item nog in de lijst; voeg een stock-item toe aan master
        // + appNames (zoals de echte OEM-lijst) en tik daarop via het live pad.
        sys._masterApplicationDataList.items.unshift({ appData: { appName: "warnguide", isVisible: true, mmuiEvent: "SelectWarnGuide" }, text1: "Waarschuwingshandleiding", disabled: false, itemStyle: "style01" });
        if (sys._applicationsCtxtWiseAppNames.Applications.indexOf("warnguide") === -1) {
          sys._applicationsCtxtWiseAppNames.Applications.unshift("warnguide");
        }
        {
          const l3 = mkList2Ctrl();
          const idxW = l3.dataList.items.findIndex((it) => it.appData.appName === "warnguide");
          const rW = idxW >= 0 ? l3._itemSelect(idxW) : "no-idx";
          ok("j v2.2 live-pad: tik op Waarschuwingshandleiding via _itemSelect -> orig (ongewijzigd)", idxW >= 0 && rW === "orig", "idx=" + idxW + " r=" + rW + " items=" + l3.dataList.items.map((i) => i.appData.appName).join(","));
        }
        // na b2Off (het echte pad in de OEM-stand, ZONDER re-hook en ZONDER deinit): lijst herbouwd zoals
        // _readyApplications dat doet -> swap-item moet nog steeds klikbaar zijn via het live pad
        OI.b2Off();
        l2 = mkList2Ctrl();
        const idxSwap2 = l2.dataList.items.findIndex((it) => it.appData.appName === "oemplusuiswap");
        homeEvents = [];
        const rLive2 = idxSwap2 >= 0 ? l2._itemSelect(idxSwap2) : "no-idx";
        ok("j v2.2 live-pad na b2Off: Wissel UI nog tikbaar via _itemSelect -> true", idxSwap2 >= 0 && rLive2 === true, "idx=" + idxSwap2 + " r=" + rLive2 + " items=" + l2.dataList.items.map((i) => i.appData.appName).join(","));
        ok("j v2.2 live-pad na b2Off: vlag gewist (b2On) + IntentHome", ctx.sandbox.OemplusB2Off === false && homeEvents.indexOf("common/Global.IntentHome") !== -1, "vlag=" + ctx.sandbox.OemplusB2Off + " events=" + JSON.stringify(homeEvents));
      }


      // swapDeinit (volledige deinit): item + appName weg
      vm.runInContext("(function(){ var s = framework.getAppInstance('system'); if (s && s._masterApplicationDataList) { var it = s._masterApplicationDataList.items; for (var i = it.length-1; i>=0; i--) { if (it[i] && it[i].appData && it[i].appData.appName === 'oemplusuiswap') { it.splice(i,1); } } s._masterApplicationDataList.itemCount = it.length; var c = s._applicationsCtxtWiseAppNames.Applications; for (var k=c.length-1;k>=0;k--) { if (c[k]==='oemplusuiswap') c.splice(k,1); } } })();", ctx.sandbox);
      ok("j deinit-pad gesimuleerd: item en appName uit lijsten verwijderd (swapDeinit-equivalent)", swapItems().length === 0 && sys._applicationsCtxtWiseAppNames.Applications.indexOf("oemplusuiswap") === -1);

      // protected-lijst v2.1: warnguide uit PROTECTED_APPS, HighPriorityAlert erin
      const src = fs.readFileSync(INJECT, "utf8").replace(/\r\n/g, "\n");
      const mApps = src.slice(src.indexOf("var PROTECTED_APPS"), src.indexOf("var PROTECTED_CTXT"));
      ok("j v2.1 protected: warnguide NIET meer in PROTECTED_APPS", !/"warnguide"\s*:\s*true/.test(mApps));
      ok("j v2.1 protected: backupparking/mobile911/androidauto/carplay/emnavi nog steeds protected", ["backupparking", "mobile911", "androidauto", "carplay", "emnavi"].every((a) => mApps.indexOf('"' + a + '"') !== -1));
      const mCtxt = src.slice(src.indexOf("var PROTECTED_CTXT"), src.indexOf("/* Fable-B: NOTE_MSGS"));
      ok("j v2.1 protected: warnguide/HighPriorityAlert in PROTECTED_CTXT", /"warnguide\/HighPriorityAlert"\s*:\s*true/.test(mCtxt));
      ok("j v2.1: B2Sub-80-warnguide.css in PATHS.subCss", /B2Sub-80-warnguide\.css/.test(src));
    }


    // ---------- k) v2.3: STOCK _menuItemSelectCallback van de echte uib2-systemApp.js (live-pad, GEEN wrapper) ----------
    {
      const full = fs.readFileSync(SYSAPP, "utf8").replace(/\r\n/g, "\n");
      const a = full.indexOf("systemApp.prototype._menuItemSelectCallback = function");
      const b = full.indexOf("\n};", a);
      ok("k stock _menuItemSelectCallback gevonden in uib2-systemApp.js", a >= 0 && b > a);
      const fnSrc = full.slice(a, b + 3);
      ok("k stock-callback handelt oemplusuiswap/oemplusrit zelf af", /oemplusuiswap/.test(fnSrc) && /oemplusrit/.test(fnSrc) && /onStockSelect/.test(fnSrc));
      const ctx = makeContext({ sysApp: true });
      const items = [{ appData: { appName: "ecoenergy", mmuiEvent: "SelectEcoEnergy" }, text1: "Brandstofverbruik" }];
      const sys = { uiaId: "system", _masterApplicationDataList: { items, itemCount: 1 }, _applicationsCtxtWiseAppNames: { Applications: ["ecoenergy"] },
                    _contextTable: { Applications: { controlProperties: { List2Ctrl: { selectCallback: function () { return "orig"; } } } } }, _currentContextTemplate: null };
      ctx.framework.getAppInstance = () => sys;
      ctx.framework._appInstances = { system: sys };
      ctx.framework.common = { getAtSpeedValue: () => false };
      ctx.sandbox.utility = { loadCss() {}, loadScript() {} };
      ctx.sandbox.WebSocket = function () { this.close = () => {}; };
      const mmui = [];
      ctx.framework.sendEventToMmui = (uia, ev) => { mmui.push(uia + "/" + ev); };
      vm.runInContext("var systemApp = function(){};", ctx.sandbox);
      vm.runInContext(fnSrc, ctx.sandbox, { filename: "systemApp-_menuItemSelectCallback.js" });
      const stock = ctx.sandbox.systemApp.prototype._menuItemSelectCallback;
      // zonder OemplusInject: niets naar MMUI
      stock.call(sys, null, { appName: "oemplusuiswap", mmuiEvent: "OemplusUiSwap" }, { fromVui: false });
      ok("k zonder OemplusInject: GEEN OemplusUiSwap naar MMUI", mmui.length === 0, JSON.stringify(mmui));
      vm.runInContext(fs.readFileSync(INJECT, "utf8"), ctx.sandbox, { filename: "OemplusInject.js" });
      ctx.sandbox.OemplusInject.runtimeOn();
      mmui.length = 0;
      const lb = ctx.logs.length;
      stock.call(sys, null, { appName: "oemplusuiswap", mmuiEvent: "OemplusUiSwap" }, { fromVui: false });
      ok("k stock-pad tik 1: vlag gezet (b2Off)", ctx.sandbox.OemplusB2Off === true, "vlag=" + ctx.sandbox.OemplusB2Off);
      ok("k stock-pad: alleen Global.IntentHome naar MMUI, nooit OemplusUiSwap", mmui.indexOf("common/Global.IntentHome") !== -1 && !mmui.some((e) => /OemplusUiSwap/.test(e)), JSON.stringify(mmui));
      ok("k stock-pad: logregel OEMPLUS select + OEMPLUS swap", ctx.logs.slice(lb).some((l) => /OEMPLUS select stock-pad/.test(l)) && ctx.logs.slice(lb).some((l) => /OEMPLUS swap/.test(l)), JSON.stringify(ctx.logs.slice(lb)));
      mmui.length = 0;
      stock.call(sys, null, { appName: "oemplusuiswap", mmuiEvent: "OemplusUiSwap" }, { fromVui: false });
      ok("k stock-pad tik 2 (OEM-stand): vlag gewist (b2On)", ctx.sandbox.OemplusB2Off === false, "vlag=" + ctx.sandbox.OemplusB2Off);
      mmui.length = 0;
      stock.call(sys, null, { appName: "ecoenergy", mmuiEvent: "SelectEcoEnergy" }, { fromVui: false });
      ok("k ander item: ongewijzigd naar MMUI (SelectEcoEnergy)", mmui.length === 1 && mmui[0] === "system/SelectEcoEnergy", JSON.stringify(mmui));
      ok("k eco-paneel: knoppen B2 aan/uit terug (terugweg)", /B2 aan \(home \+ submenu's\)/.test(fs.readFileSync(INJECT, "utf8")) && /B2 uit \(tot herstart\)/.test(fs.readFileSync(INJECT, "utf8")));
    }
    console.log("== b2-static-node-test: PASS=" + pass + " FAIL=" + fail);
    process.exit(fail === 0 ? 0 : 1);
  })();
}
