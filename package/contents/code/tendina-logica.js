.pragma library
// Claude Assistente: la finestra vera di Claude Desktop "a tendina" sotto l'icona del widget.
// Logica dello script QML di KWin (tendina.qml). Su Wayland un programma non si puo' mettere
// dentro un altro, quindi si sposta la finestra di Claude Desktop sotto l'icona (senza bordo,
// sopra le altre) con una barretta sopra (tasto per fissarla), e quando la chiudi torna com'era
// prima (posizione, misura, massimizzata).
//
// crea(env) riceve da tendina.qml (nelle prove: da un KWin finto):
//   workspace, KWin (per KWin.MaximizeArea), conf {x, y, larghezza, altezza, subito}
//   fissa()                     true = non si chiude quando clicchi fuori (tasto della barra)
//   dopo(ms, fn)                timer
//   barra {altezza, mostra(rett), nascondi(), eLei(finestra), cliccataDa()}

var CLASSE = "com.anthropic.Claude";
var ATTESA_MAX = 30000;      // ms: quanto aspetto che Claude Desktop apra la finestra
var CLIC_PANNELLO = 600;     // ms: chiusa da sola (clic fuori) e subito dopo "alterna" = era lo stesso clic
var ASSESTAMENTO = 400;      // ms: appena aperta la barra resta dove l'ho messa (la finestra si sta ridimensionando)

function crea(env) {
    var ws = env.workspace, conf = env.conf, barra = env.barra;
    var H = barra.altezza;

    var finestra = null;         // finestra mostrata a tendina (null = chiusa)
    var salvato = null;          // com'era prima di diventare tendina
    var chiusaAlle = 0;          // quando si e' chiusa da sola perche' hai cliccato fuori
    var attesaDal = 0;           // aspetto che compaia la finestra (app appena avviata o nella barra di sistema)
    var apertaAlle = 0;
    var ultimaNormale = null;    // ultima posizione/misura non massimizzata vista (per rimetterla a posto)

    function elenco() {
        return ws.windows !== undefined ? ws.windows : ws.windowList();
    }

    function eClaude(w) {
        return !!w && w.normalWindow && !w.transient &&
            (String(w.resourceClass) === CLASSE || String(w.desktopFileName) === CLASSE);
    }

    function rett(g) {
        return { x: Math.round(g.x), y: Math.round(g.y), width: Math.round(g.width), height: Math.round(g.height) };
    }

    // la finestra principale: se ce n'e' piu' d'una, la piu' grande
    function trova() {
        var lista = elenco(), migliore = null;
        for (var i = 0; i < lista.length; i++) {
            var w = lista[i];
            if (!eClaude(w))
                continue;
            if (!migliore || w.frameGeometry.width * w.frameGeometry.height > migliore.frameGeometry.width * migliore.frameGeometry.height)
                migliore = w;
        }
        return migliore;
    }

    function schermoDi(px, py) {
        var sc = ws.screens;
        for (var i = 0; i < sc.length; i++) {
            var g = sc[i].geometry;
            if (px >= g.x && px < g.x + g.width && py >= g.y && py < g.y + g.height)
                return sc[i];
        }
        return null;
    }

    // dove va la tendina (barra compresa): attaccata al pannello, centrata sull'icona, dentro lo schermo
    function posto(w) {
        var px = conf.x, py = conf.y;
        var schermo = (px >= 0 && py >= 0) ? schermoDi(px, py) : null;
        if (!schermo) {
            px = ws.cursorPos.x;
            py = ws.cursorPos.y;
            schermo = schermoDi(px, py) || ws.activeScreen;
        }
        var a = ws.clientArea(env.KWin.MaximizeArea, schermo, ws.currentDesktop);
        var min = w.minSize || { width: 0, height: 0 };
        var larg = Math.min(Math.max(conf.larghezza, min.width), a.width);
        var alt = Math.min(Math.max(conf.altezza, min.height + H), a.height);
        var x, y;
        if (py < a.y) {                          // pannello in alto
            y = a.y; x = px - larg / 2;
        } else if (py >= a.y + a.height) {       // pannello in basso
            y = a.y + a.height - alt; x = px - larg / 2;
        } else if (px < a.x) {                   // pannello a sinistra
            x = a.x; y = py - alt / 2;
        } else if (px >= a.x + a.width) {        // pannello a destra
            x = a.x + a.width - larg; y = py - alt / 2;
        } else {                                 // widget sul desktop
            x = px - larg / 2; y = py - alt / 2;
        }
        x = Math.max(a.x, Math.min(Math.round(x), a.x + a.width - larg));
        y = Math.max(a.y, Math.min(Math.round(y), a.y + a.height - alt));
        return { x: x, y: y, width: Math.round(larg), height: Math.round(alt) };
    }

    // se era massimizzata: dove tornare quando la si "smassimizza" (l'ultima misura normale vista,
    // altrimenti una finestra grande centrata sul suo schermo)
    function normalePer(w) {
        if (ultimaNormale)
            return ultimaNormale;
        var a = ws.clientArea(env.KWin.MaximizeArea, w.output || ws.activeScreen, ws.currentDesktop);
        var larg = Math.round(a.width * 0.7), alt = Math.round(a.height * 0.8);
        return { x: Math.round(a.x + (a.width - larg) / 2), y: Math.round(a.y + (a.height - alt) / 2), width: larg, height: alt };
    }

    // la barra segue la finestra (anche se la sposti)
    function seguiBarra() {
        if (!finestra || Date.now() - apertaAlle < ASSESTAMENTO)
            return;
        var g = rett(finestra.frameGeometry);
        barra.mostra({ x: g.x, y: g.y - H, width: g.width, height: H });
    }

    function mostra(w) {
        attesaDal = 0;
        if (finestra === w)
            return;
        if (finestra)
            nascondi(false);
        var max = w.maximizeMode || 0;
        salvato = {
            geo: max ? normalePer(w) : rett(w.frameGeometry),
            max: max,
            noBorder: w.noBorder,
            keepAbove: w.keepAbove,
            desktops: w.onAllDesktops ? null : w.desktops
        };
        finestra = w;
        apertaAlle = Date.now();
        var p = posto(w);
        if (max)
            w.setMaximize(false, false);
        w.keepAbove = true;
        w.noBorder = true;          // KWin lo ignora se la finestra si disegna da sola la cornice
        w.frameGeometry = { x: p.x, y: p.y + H, width: p.width, height: p.height - H };
        if (!w.onAllDesktops)
            w.desktops = [ws.currentDesktop];
        w.minimized = false;
        barra.mostra({ x: p.x, y: p.y, width: p.width, height: H });
        ws.activeWindow = w;
        env.dopo(ASSESTAMENTO + 50, seguiBarra);
    }

    // chiude la tendina e rimette la finestra com'era (minimizza = la toglie anche dallo schermo)
    function nascondi(minimizza) {
        var w = finestra, s = salvato;
        finestra = null;
        salvato = null;
        barra.nascondi();
        if (!w || !s)
            return;
        if (minimizza)
            w.minimized = true;
        w.keepAbove = s.keepAbove;
        w.noBorder = s.noBorder;
        w.frameGeometry = s.geo;
        if (s.desktops && s.desktops.length)
            w.desktops = s.desktops;
        if (s.max)
            w.setMaximize((s.max & 1) !== 0, (s.max & 2) !== 0);
    }

    function aspettando() {
        return attesaDal && Date.now() - attesaDal < ATTESA_MAX;
    }

    function alterna() {
        if (finestra) {
            nascondi(true);
            return;
        }
        // hai cliccato l'icona con la tendina aperta: il clic le ha gia' tolto il fuoco e
        // l'ha chiusa, quindi questo "alterna" non deve riaprirla
        if (Date.now() - chiusaAlle < CLIC_PANNELLO)
            return;
        var w = trova();
        if (w) {
            mostra(w);
            return;
        }
        // niente finestra: ponte.py ha gia' avviato (o richiamato) Claude Desktop, la aspetto.
        // Un secondo clic mentre aspetto annulla.
        attesaDal = aspettando() ? 0 : Date.now();
    }

    function ripristina() {
        attesaDal = 0;
        nascondi(true);
    }

    function segui(w) {
        if (!eClaude(w))
            return;
        var cambiata = function () {
            if (w === finestra)
                seguiBarra();
            else if (!w.maximizeMode && !w.minimized && !w.fullScreen)
                ultimaNormale = rett(w.frameGeometry);
        };
        cambiata();
        w.frameGeometryChanged.connect(cambiata);
    }

    ws.windowAdded.connect(function (w) {
        if (!eClaude(w))
            return;
        segui(w);
        if (aspettando() && !finestra) {
            attesaDal = 0;
            // un attimo a Claude per finire di aprire la finestra (dimensione, stato salvato)
            env.dopo(250, function () {
                if (!finestra && trova() === w)
                    mostra(w);
            });
        }
    });

    ws.windowRemoved.connect(function (w) {
        if (w === finestra) {   // chiusa (o mandata nella barra di sistema) mentre era a tendina
            finestra = null;
            salvato = null;
            barra.nascondi();
        }
    });

    // clic fuori: si chiude come il popup del widget (se non e' fissata)
    ws.windowActivated.connect(function (att) {
        if (!finestra || att === finestra)
            return;
        // clic sulla barra: la tendina resta com'e' (e se aveva perso il fuoco lo riprende)
        if (barra.eLei(att) || barra.cliccataDa() < 500) {
            if (!att || barra.eLei(att))
                ws.activeWindow = finestra;
            return;
        }
        if (env.fissa())
            return;
        // dialoghi di Claude Desktop (scegli file, permessi...) o altre sue finestre: resta aperta
        if (att && (att.transientFor === finestra || att.pid === finestra.pid || String(att.resourceClass) === CLASSE))
            return;
        chiusaAlle = Date.now();
        nascondi(true);
    });

    var lista = elenco();
    for (var i = 0; i < lista.length; i++)
        segui(lista[i]);

    if (conf.subito)
        alterna();

    return { alterna: alterna, ripristina: ripristina };
}
