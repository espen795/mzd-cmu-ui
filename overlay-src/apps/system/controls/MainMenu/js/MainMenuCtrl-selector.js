/* OEMPLUS-B2 STATISCH MET VANGNET (Fable variant B, 2026-12-03; zie
 * docs/designs/FABLE-B2-AANPAK-HOLISTISCH-2026-12-03.md, "B. Statisch met vangnet").
 * Fixronde o@m 2026-12-03 (REVIEW-B2-STATISCH-o@m.md): B2 CSS-link-wissel per tak in de
 * keuzefunctie, B3 methode-fout zet alleen de vlag, B4 herstel van eigen body.addEventListener,
 * B6 B2-IIFE in try/catch (generator), B5 commentaar bij _b2Start.
 *
 * Dit bestand is het MIDDENSTUK van het gegenereerde apps/system/controls/MainMenu/js/MainMenuCtrl.js
 * in de uib2-kopie (guard-v2 module uib2): make_overlay.py plakt het tussen
 *   1. het originele v74 MainMenuCtrl.js ZONDER de laatste regel, verpakt in
 *      var MainMenuCtrlOrig = (function () { ... return MainMenuCtrl; })();
 *   2. het B2-bestand (MainMenuCtrl-oemplusb2.js) ZONDER de laatste regel, verpakt in
 *      var MainMenuCtrlB2   = (function () { try { ... return MainMenuCtrl; } catch (e) { return null; } })();
 * De framework laadt daarmee DIT ENE bestand zelf, op het moment dat hij het nodig heeft; B2 staat
 * damit altijd aan, ongeacht het startscherm, zonder race (geen aparte script-load, geen
 * registerCtrlLoaded-haak). Bij ELKE B2-fout (constructor of bewaakte methode) valt de keuzefunctie
 * terug op het origineel: bij een constructor-fout de halve DOM weg + body-luisteraars opgeruimd +
 * vlag gezet + CSS-link gewisseld, daarna het originele Home op dezelfde plek gebouwd; bij een
 * methode-fout ALLEEN de vlag + log (B3: de levende B2-instantie houdt zijn B2-CSS en body-klassen
 * tot cleanUp; de volgende Home wisselt de CSS pas als de soort Home wisselt).
 *
 * De vlag window.OemplusB2Off wordt gelezen bij elke Home-opbouw: "B2 uit" in het eco-paneel zet
 * hem (OemplusInject.b2Off/revert), "B2 aan" wist hem (OemplusInject.b2On; ALLEEN daar, zie B7).
 * OemplusInject (runtime) doet alleen nog submenu's/SBN/Terminal/Rit/TPMS/eco-paneel; de home-CSS
 * staat statisch in de kopie (MainMenuCtrl.css = B2-CSS, MainMenuCtrl-orig.css = origineel).
 *
 * ES5 only (Opera 12.10 / Presto 2.12): geen let/const/arrow/template strings/forEach-op-NodeList.
 * Alles in try/catch: een fout hier mag de framework-transitie NOOIT laten hangen. */

/* OEMPLUS-B2 */
function OemplusB2SelectLog(msg)
{
    try { log.info("OEMPLUS-B2-SELECT " + msg); } catch (eL) { }
}

/* OEMPLUS-B2: de B2-methoden die van buiten (MainMenuTmplt, framework, systemApp) worden aangeroepen
 * (zelfde lijst als OemplusInject GUARD_METHODS). Elk zit in try/catch; bij een fout: B2 uit (vlag +
 * log, zie OemplusB2FlagOff), de volgende Home is origineel, en de exceptie gaat NOOIT naar de
 * framework. */
var OEMPLUS_B2_GUARD_METHODS = ["handleControllerEvent", "startTransitionFrom", "endTransitionTo", "getContextCapture", "restoreContext",
                                "finishPartialActivity", "cleanUp", "setText", "getRemoteUiButtonStatus", "oemplusB2Update"];

/* OEMPLUS-B2: CSS-link wisselen tussen B2 (MainMenuCtrl.css, geladen door de framework) en het
 * origineel (MainMenuCtrl-orig.css, alleen in de uib2-kopie aanwezig). Wordt ALLEEN aangeroepen
 * vanuit de keuzefunctie, bij een wisseling van soort Home (B2 <-> origineel); NOOIT bij een
 * methode-fout in een levende instantie (B3). Idempotent: als de link al de gevraagde href heeft,
 * gebeurt er niets. */
function OemplusB2SwapCss(toOrig)
{
    try
    {
        var links = document.querySelectorAll("link");
        for (var i = 0; i < links.length; i++)
        {
            var h = links[i].getAttribute("href") || "";
            if (toOrig && h.indexOf("MainMenu/css/MainMenuCtrl.css") !== -1 && h.indexOf("MainMenuCtrl-orig.css") === -1)
            {
                links[i].setAttribute("href", "apps/system/controls/MainMenu/css/MainMenuCtrl-orig.css");
                OemplusB2SelectLog("CSS -> origineel (MainMenuCtrl-orig.css)");
            }
            else if (!toOrig && h.indexOf("MainMenu/css/MainMenuCtrl-orig.css") !== -1)
            {
                links[i].setAttribute("href", "apps/system/controls/MainMenu/css/MainMenuCtrl.css");
                OemplusB2SelectLog("CSS -> B2 (MainMenuCtrl.css)");
            }
        }
    }
    catch (eC) { }
}

/* OEMPLUS-B2: body-klassen van een B2-home weghalen (alleen bij de origineel-tak van de
 * keuzefunctie; bij een methode-fout in een levende B2-instantie blijven ze staan, B3). */
function OemplusB2DropBodyClasses()
{
    try { document.body.classList.remove("OemplusB2Home"); } catch (e4) { }
    try { document.body.classList.remove("B2SbnWatch"); } catch (e5) { }
}

/* OEMPLUS-B2: methode-fout in een levende B2-instantie -> B2 uit (B3: ALLEEN vlag + log; geen
 * CSS-wissel en geen body-klasse-wijziging terwijl de B2-home nog in beeld is -- de levende
 * instantie ruimt zichzelf op via cleanUp/_b2Stop, en de volgende Home wisselt de CSS in de
 * keuzefunctie). */
function OemplusB2FlagOff(where, e)
{
    try { log.warn("OEMPLUS-B2 fout in " + where + ": " + (e && e.message ? e.message : e)); } catch (eL) { }
    window.OemplusB2Off = true;
    OemplusB2SelectLog("B2 uit na fout in " + where + " -> volgende Home origineel");
}

/* OEMPLUS-B2: constructor-fout -> alles opruimen: halve DOM uit parentDiv, body-luisteraars van de
 * half gebouwde instantie verwijderen, vlag zetten, CSS naar origineel. */
function OemplusB2Fallback(parentDiv, before, bodyAdds, where, e)
{
    OemplusB2FlagOff(where, e);
    OemplusB2SwapCss(true);
    try
    {
        while (parentDiv && parentDiv.childNodes.length > before)
        {
            parentDiv.removeChild(parentDiv.lastChild);
        }
    }
    catch (e2) { }
    for (var i = 0; i < bodyAdds.length; i++)
    {
        try { document.body.removeEventListener(bodyAdds[i][0], bodyAdds[i][1], bodyAdds[i][2]); } catch (e3) { }
    }
}

/* OEMPLUS-B2: bewaak de GUARD_METHODS van een gebouwde B2-instantie. Retourneert de bewaakte
 * instantie. */
function OemplusB2GuardMethods(o)
{
    for (var i = 0; i < OEMPLUS_B2_GUARD_METHODS.length; i++)
    {
        (function (name)
        {
            var fn = o[name];
            if (typeof fn !== "function")
            {
                return;
            }
            o[name] = function ()
            {
                var r;
                try
                {
                    r = fn.apply(o, arguments);
                }
                catch (e)
                {
                    OemplusB2FlagOff(name, e);
                    r = (name === "getContextCapture") ? {} : ((name === "handleControllerEvent") ? "ignored" : undefined);
                }
                return r;
            };
        })(OEMPLUS_B2_GUARD_METHODS[i]);
    }
    return o;
}

/* OEMPLUS-B2: de keuzefunctie. window.MainMenuCtrl wijst hierheen; de framework doet
 * new window["MainMenuCtrl"](...) en krijgt B2, of -- bij vlag/fout -- het origineel.
 * De CSS-link wisselt ALLEEN hier, bij een wisseling van soort Home (B2 <-> origineel):
 * B2-tak -> MainMenuCtrl.css voor de opbouw; origineel-tak -> MainMenuCtrl-orig.css + B2-body-
 * klassen weg voor de opbouw. Bij een methode-fout in een levende instantie gebeurt er niets
 * met de CSS (B3), zodat een levende B2-home nooit onder de originele CSS wordt getekend. */
function MainMenuCtrl(uiaId, parentDiv, controlId, properties)
{
    if (MainMenuCtrlB2 && !window.OemplusB2Off)
    {
        var before = 0;
        var bodyAdds = [];
        var body = document.body;
        /* B4: bewaar de ORIGINELE addEventListener (eigen property of prototype) en herstel hem in
         * BEIDE takken (try/finally): als hadOwnAdd waar is, zet de eigen property terug; anders
         * delete de wrapper, zodat addEventListener weer via het prototype loopt. Zonder dit bleef
         * de wrapper staan en stapelde elke Home-opbouw een laag. */
        var hadOwnAdd = false;
        var ownAdd = null;
        try { before = parentDiv ? parentDiv.childNodes.length : 0; } catch (e0) { }
        try
        {
            hadOwnAdd = body.hasOwnProperty("addEventListener");
            ownAdd = body.addEventListener;
            var protoAdd = ownAdd;
            body.addEventListener = function (t, f, c)
            {
                bodyAdds.push([t, f, c]);
                return protoAdd.call(body, t, f, c);
            };
            try
            {
                OemplusB2SwapCss(false);   /* B2-tak: CSS naar B2 voor de opbouw */
                var o = new MainMenuCtrlB2(uiaId, parentDiv, controlId, properties);
                OemplusB2GuardMethods(o);
                window.OemplusB2LastHome = "B2";
                return o;
            }
            finally
            {
                if (hadOwnAdd) { try { body.addEventListener = ownAdd; } catch (eF) { } }
                else { try { delete body.addEventListener; } catch (eD) { } }
            }
        }
        catch (e)
        {
            if (hadOwnAdd) { try { body.addEventListener = ownAdd; } catch (eF2) { } }
            else { try { delete body.addEventListener; } catch (eD2) { } }
            OemplusB2Fallback(parentDiv, before, bodyAdds, "constructor", e);
        }
    }
    else
    {
        OemplusB2SelectLog((MainMenuCtrlB2 ? "vlag OemplusB2Off gezet" : "B2-IIFE laadde met fout") + " -> origineel");
    }
    OemplusB2SwapCss(true);              /* origineel-tak: CSS naar origineel voor de opbouw */
    OemplusB2DropBodyClasses();          /* B2-body-klassen weg bij een origineel Home */
    window.OemplusB2LastHome = "origineel";
    return new MainMenuCtrlOrig(uiaId, parentDiv, controlId, properties);
}
MainMenuCtrl.prototype = (MainMenuCtrlB2 || MainMenuCtrlOrig).prototype;

framework.registerCtrlLoaded("MainMenuCtrl");
