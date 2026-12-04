/* OEMPLUS-B2-AUTOSTART (guard-v2 module uib2, 2026-12-03; Fable-B statisch met vangnet, fixronde
 * o@m 2026-12-03: roept OemplusInject.runtimeOn() aan i.p.v. apply()). Het Home-scherm is al
 * statisch B2: apps/system/controls/MainMenu/js/MainMenuCtrl.js in deze kopie is het samengevoegde
 * bestand (origineel v74 + B2 + keuzefunctie met vangnet, zie MainMenuCtrl-selector.js), geladen
 * door de framework zelf. Dit blok doet daarom alleen nog het runtime-deel: wachten tot de
 * system-app er is (framework._appInstances.system), dan OemplusInject.js laden (submenu's/SBN/
 * Terminal/Rit/TPMS + eco-keuzepaneel) en OemplusInject.runtimeOn() aanroepen. runtimeOn = apply
 * ZONDER vlag-wissen (o@m B7): alleen het eco-paneel "B2 aan" (b2On) wist window.OemplusB2Off, dus
 * wist een late autostart na een vroege B2-terugval de vlag niet stilletjes. Er is geen tijdsdruk
 * meer, want Home wacht hier niet op. Uit = guard (UI-OFF-stick / disarm / crash-teller) of
 * eco-paneel "B2 uit" (zet window.OemplusB2Off; de keuzefunctie bouwt dan het origineel).
 * Zonder uib2-mount bestaat dit blok niet. ES5, alles in try/catch, max 120 s pollen, faalt stil
 * (submenu's blijven uit; Home is dan nog steeds het statische B2-bestand). */
(function ()
{
    var n = 0, MAX = 240, done = false;
    function lg(m) { try { log.info("OEMPLUS-B2-AUTO " + m); } catch (e) { } }
    function sysReady()
    {
        try
        {
            return typeof framework !== "undefined" && framework._appInstances && !!framework._appInstances.system;
        }
        catch (eS) { return false; }
    }
    function tick()
    {
        try
        {
            if (done) { return; }
            n++;
            if (n > MAX) { done = true; lg("opgegeven na 120 s (system-app niet beschikbaar) -> alleen statisch B2-home"); return; }
            if (n % 20 === 1)
            {
                lg("wacht t=" + (n * 0.5) + "s system-app=" + (sysReady() ? "ja" : "nee") + " inject=" + (typeof window.OemplusInject));
            }
            if (!sysReady()) { setTimeout(tick, 500); return; }
            if (window.OemplusInject && typeof window.OemplusInject.runtimeOn === "function")
            {
                done = true;
                lg("system-app er na " + (n * 0.5) + " s -> OemplusInject.runtimeOn (submenu's/SBN/Terminal/Rit/TPMS aan; vlag ongemoeid)");
                window.OemplusInject.runtimeOn();
                return;
            }
            if (!window.OemplusInjectLoading)
            {
                window.OemplusInjectLoading = true;
                utility.loadCss("apps/ecoenergy/oemplus/OemplusInject.css");
                utility.loadScript("apps/ecoenergy/oemplus/OemplusInject.js");
                lg("OemplusInject.js laden");
            }
            setTimeout(tick, 500);
        }
        catch (e)
        {
            done = true;
            lg("fout " + e + " -> alleen statisch B2-home");
        }
    }
    setTimeout(tick, 500);
})();
