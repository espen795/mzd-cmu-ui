/* OEMPLUS-B2 v1 (2026-11-25), statisch in de uib2-kopie (Fable-B, 2026-12-03): bewaart de laatste payload
 * van de v1-berichten en geeft die door aan het home-scherm (MainMenuCtrl.oemplusB2Update) als HomeScreen
 * getoond wordt. Volledig in try/catch: een fout hier mag de originele handler nooit verstoren.
 * In de uib2-kopie staat dit prototype EN de vier aanroepen statisch in systemApp.js (zoals in
 * so the home screen no longer depends on OemplusInject at runtime. */
systemApp.prototype._oemplusB2Note = function(name, msg)
{
    try
    {
        var payload = (msg && msg.params) ? msg.params.payload : null;
        if (!this._oemplusB2Data)
        {
            this._oemplusB2Data = {};
        }
        this._oemplusB2Data[name] = payload;
        /* v2.1 (2026-12-04) analyse-info-panelen: _currentContextTemplate is pas gezet in
         * BaseApp._templateReadyToDisplay (BaseApp.js r.264), MAAR _currentContext al in handleContext
         * (r.137) -- op het moment dat de 4 statusberichten binnenkomen is de HomeScreen vaak al de
         * actieve context maar de template nog niet gebouwd (of de berichten kwamen voor Home). De oude
         * check eiste ALLE DRIE (context + template + mainMenuControl) -> de panelen bleven leeg tot het
         * volgende bericht. v2.1: de cache (_oemplusB2Data) wordt hoe dan ook bijgehouden; MainMenuCtrl
         * _b2Start replayt de cache bij elke Home-opbouw, dus het doorstuur-gedeelte hieronder blijft
         * onaangeroerd (alleen de levende Home krijgt direct updates). */
        if (this._currentContext && this._currentContext.ctxtId === "HomeScreen" && this._currentContextTemplate &&
            this._currentContextTemplate.mainMenuControl && typeof this._currentContextTemplate.mainMenuControl.oemplusB2Update === "function")
        {
            this._currentContextTemplate.mainMenuControl.oemplusB2Update(name, payload);
        }
    }
    catch (e)
    {
        try { log.warn("OEMPLUS-B2 _oemplusB2Note(" + name + "): " + (e && e.message ? e.message : e)); } catch (e2) { }
    }
};
