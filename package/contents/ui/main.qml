import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.core as PlasmaCore
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami
import org.kde.plasma.plasma5support as P5Support

PlasmoidItem {
    id: root

    readonly property string iconaFile: Qt.resolvedUrl("../images/claude-assistente.svg")
    readonly property string ponte: decodeURIComponent(Qt.resolvedUrl("../code/ponte.py").toString().replace("file://", ""))

    // Stato condiviso (arriva da ponte.py, uguale per tutti i widget/schermi)
    readonly property string iconaTema: "claude-assistente"
    property var stato: ({ sessione: "", messaggi: [], inCorso: false, ultimoUrl: "", micAttivo: false, modelloVoce: false })
    property bool statoCaricato: false
    property string errore: ""

    // Cosa usare (impostazioni): tutti e due, solo Claude Code (CLI), solo claude.ai (va anche col piano
    // gratuito) oppure Claude Desktop (l'app di Anthropic, mostrata a tendina sotto l'icona)
    property bool desktopInstallato: true   // lo controlla ponte.py; se l'app non c'e' piu' si torna alle schede
    readonly property string uso: {
        const u = Plasmoid.configuration.uso
        if (u === "desktop")
            return desktopInstallato ? "desktop" : "entrambi"
        return ["codice", "sito"].indexOf(u) !== -1 ? u : "entrambi"
    }
    readonly property bool conDesktop: uso === "desktop"
    readonly property bool conCodice: uso === "entrambi" || uso === "codice"
    readonly property bool conSito: uso === "entrambi" || uso === "sito"
    // scheda mostrata: 0 = Claude Code, 1 = claude.ai
    readonly property int schedaVisibile: uso === "codice" ? 0 : uso === "sito" ? 1
                                        : (Plasmoid.configuration.modalita === "sito" ? 1 : 0)

    Plasmoid.icon: iconaFile
    Plasmoid.title: "Claude"
    toolTipMainText: "Claude Assistente"
    toolTipSubText: conDesktop ? (errore ? "⚠ " + errore : i18n("Clic per aprire Claude Desktop"))
                  : stato.inCorso ? i18n("Claude sta rispondendo…") : i18n("Clic per parlare con Claude")

    // con Claude Desktop niente popup: il clic e la scorciatoia aprono la tendina (vedi alternaDesktop)
    activationTogglesExpanded: !conDesktop
    preferredRepresentation: conDesktop ? compactRepresentation : null

    // Puntina: se fisso, il popup non si chiude cliccando fuori
    hideOnWindowDeactivate: !Plasmoid.configuration.fisso

    Plasmoid.contextualActions: [
        PlasmaCore.Action {
            text: i18n("Nuova conversazione (Claude Code)")
            icon.name: "list-add"
            visible: root.conCodice
            onTriggered: root.nuovaConversazione()
        },
        PlasmaCore.Action {
            text: Plasmoid.configuration.fisso ? i18n("Sblocca finestra") : i18n("Blocca finestra aperta")
            icon.name: "window-pin"
            onTriggered: Plasmoid.configuration.fisso = !Plasmoid.configuration.fisso
        }
    ]

    // ------------------------------------------------------------ ponte.py
    property int contatore: 0
    property var callbacks: ({})

    P5Support.DataSource {
        id: esecutore
        engine: "executable"
        connectedSources: []
        onNewData: function (sorgente, dati) {
            const cb = root.callbacks[sorgente]
            delete root.callbacks[sorgente]
            disconnectSource(sorgente)
            let r = null
            try {
                r = JSON.parse(dati["stdout"])
            } catch (e) {
                r = { ok: false, errore: (dati["stderr"] || dati["stdout"] || "errore sconosciuto").trim() }
            }
            if (cb)
                cb(r)
        }
    }

    function esegui(argomenti, cb) {
        contatore++
        // il commento finale rende ogni comando unico (il motore non ripete sorgenti uguali)
        // ogni argomento sempre tra apici: uno vuoto resta un argomento (non sparisce)
        const arg = argomenti.map(function (a) { return "'" + String(a === undefined || a === null ? "" : a).replace(/'/g, "") + "'" })
        const cmd = "python3 '" + ponte + "' " + arg.join(" ") + " #" + contatore
        callbacks[cmd] = cb
        esecutore.connectSource(cmd)
    }

    // base64 di una stringa UTF-8 (sicuro da passare alla shell)
    function b64(s) {
        const utf8 = unescape(encodeURIComponent(s || ""))
        const c = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        let out = ""
        for (let i = 0; i < utf8.length; i += 3) {
            const a = utf8.charCodeAt(i), b = utf8.charCodeAt(i + 1), d = utf8.charCodeAt(i + 2)
            const n = (a << 16) | ((b || 0) << 8) | (d || 0)
            out += c[(n >> 18) & 63] + c[(n >> 12) & 63]
            out += (i + 1 < utf8.length) ? c[(n >> 6) & 63] : "="
            out += (i + 2 < utf8.length) ? c[n & 63] : "="
        }
        return out
    }

    // aperto = il popup e' appena stato aperto (ricorda quale widget usi, se hai piu' schermi)
    function aggiorna(aperto) {
        esegui(aperto ? ["storia", Plasmoid.id, "aperto"] : ["storia"], function (r) {
            if (r && r.messaggi !== undefined) {
                root.stato = r
                root.statoCaricato = true
            }
        })
    }

    function inviaMessaggio(testo) {
        if (!testo.trim() || stato.inCorso)
            return
        errore = ""
        esegui(["invia", b64(testo), b64(Plasmoid.configuration.cartella),
                Plasmoid.configuration.permessi || "default",
                Plasmoid.configuration.modello || "",
                b64(Plasmoid.configuration.comandoClaude)], function (r) {
            if (!r.ok)
                root.errore = r.errore
            root.aggiorna()
        })
    }

    function fermaRisposta() {
        esegui(["ferma"], function () { root.aggiorna() })
    }

    function nuovaConversazione() {
        esegui(["nuova"], function () { root.aggiorna() })
    }

    // ricorda l'ultima chat di claude.ai (condivisa tra gli schermi)
    function salvaUrl(url) {
        if (url === stato.ultimoUrl)
            return
        stato.ultimoUrl = url
        esegui(["sito", b64(url)], function () {})
    }

    // (non usata dal popup) apre claude.ai in una finestra del browser (Brave/Chrome…): li' Cloudflare e il login funzionano.
    // Se e' gia' aperta la porta davanti, altrimenti riapre l'ultima chat.
    function apriSito(nuova) {
        errore = ""
        esegui(["sito-apri", b64(Plasmoid.configuration.browser), nuova ? "nuova" : "ultima",
                Plasmoid.configuration.profiloSeparato ? "separato" : "principale"], function (r) {
            if (!r.ok)
                root.errore = r.errore
            else if (!Plasmoid.configuration.fisso)
                root.expanded = false
        })
    }

    // Mentre Claude risponde, rilegge lo stato (risposta "in diretta")
    Timer {
        interval: 500
        repeat: true
        running: root.stato.inCorso
        onTriggered: root.aggiorna()
    }
    // Ogni tanto risincronizza (es. messaggio mandato dall'altro schermo)
    Timer {
        interval: 5000
        repeat: true
        running: root.expanded && !root.stato.inCorso && root.conCodice
        onTriggered: root.aggiorna()
    }

    onExpandedChanged: function () {
        if (root.expanded && root.conDesktop) {
            Qt.callLater(function () { root.expanded = false })
            return
        }
        if (root.expanded) {
            root.aggiorna(true)
            const daScorciatoia = root.apertoDaScorciatoia
            root.apertoDaScorciatoia = false
            root.forseAvviaMic(daScorciatoia)
        } else {
            root.apertoDaScorciatoia = false
            if (root.statoMic === "registra")
                root.annullaMic()
        }
    }
    Component.onCompleted: {
        aggiorna()
        registraScorciatoie()
        controllaDesktop()
    }

    // ------------------------------------------------------------ Claude Desktop a tendina
    // Su Wayland la finestra di un altro programma non entra nel widget: uno script di KWin
    // (code/tendina.js, lo carica ponte.py) mette la finestra vera di Claude Desktop sotto
    // l'icona e, quando si chiude, la rimette com'era.
    function controllaDesktop() {
        if (Plasmoid.configuration.uso !== "desktop")
            return
        esegui(["controlla-desktop"], function (r) {
            if (r && r.ok)
                root.desktopInstallato = !!r.installato
        })
    }

    property double ultimoDesktop: 0
    function alternaDesktop() {
        const ora = Date.now()
        if (ora - ultimoDesktop < 350)   // doppio clic: conta come uno
            return
        ultimoDesktop = ora
        errore = ""
        // centro dell'icona sullo schermo: la tendina si apre li' sotto (-1 = la trova KWin col mouse)
        let x = -1, y = -1
        const icona = root.compactRepresentationItem
        if (icona && icona.width > 0) {
            const p = icona.mapToGlobal(icona.width / 2, icona.height / 2)
            x = Math.round(p.x)
            y = Math.round(p.y)
        }
        esegui(["desktop", "alterna", x, y, Plasmoid.configuration.larghezza, Plasmoid.configuration.altezza,
                Plasmoid.configuration.fisso ? 1 : 0], function (r) {
            if (!r || !r.ok)
                root.errore = (r && r.errore) || i18n("Claude Desktop non risponde")
        })
    }

    // rimette a posto la finestra e toglie lo script da KWin (al prossimo clic si ricarica
    // con le impostazioni nuove)
    function spegniDesktop() {
        esegui(["desktop", "spegni"], function () {})
    }
    onConDesktopChanged: {
        if (conDesktop)
            controllaDesktop()
        else
            spegniDesktop()
    }
    Connections {
        target: Plasmoid.configuration
        ignoreUnknownSignals: true
        function onUsoChanged() { root.controllaDesktop() }
        function onFissoChanged() { if (root.conDesktop) Qt.callLater(root.spegniDesktop) }
        function onLarghezzaChanged() { if (root.conDesktop) Qt.callLater(root.spegniDesktop) }
        function onAltezzaChanged() { if (root.conDesktop) Qt.callLater(root.spegniDesktop) }
    }

    // ------------------------------------------------------------ microfono (uno solo per le due schede)
    // La registrazione la fa ponte.py: si ferma da sola quando smetti di parlare
    // (silenzio scelto nelle impostazioni), oppure col tasto del microfono.
    property string statoMic: "fermo"   // fermo | registra | trascrive
    property string micPer: ""          // per quale scheda: "codice" | "sito"
    property string micSessione: ""
    property string micAnteprima: ""    // testo dettato in diretta
    property real micLivello: 0          // volume 0..1
    property bool micParlato: false      // hai gia' detto qualcosa?
    property real micSilenzio: 0         // da quanti secondi c'e' silenzio
    property bool codicePronto: true     // Claude Code installato e col login (lo dice ChatCodice)
    // il testo dettato e' pronto: lo prende la scheda giusta (chat o sito)
    signal testoDettato(string testo, string per)

    function avviaMic(per) {
        if (statoMic !== "fermo")
            return
        statoMic = "registra"
        micPer = per
        micSessione = ""
        micAnteprima = ""
        micLivello = 0
        micParlato = false
        micSilenzio = 0
        errore = ""
        esegui(["mic-inizio", Plasmoid.configuration.lingua || "it", b64(Plasmoid.configuration.modelloVoce),
                Plasmoid.configuration.silenzio || 2], function (r) {
            if (root.statoMic !== "registra" || root.micPer !== per)
                return
            if (!r.ok) {
                root.statoMic = "fermo"
                root.errore = r.errore
            } else {
                root.micSessione = r.sessione || "?"
            }
        })
    }

    // fine della registrazione (a mano, o perche' si e' fermata da sola col silenzio)
    function concludiMic() {
        if (statoMic !== "registra")
            return
        statoMic = "trascrive"
        const per = micPer
        esegui(["mic-fine"], function (r) {
            root.statoMic = "fermo"
            root.micAnteprima = ""
            if (!r.ok) {
                if (!r.annullato)
                    root.errore = r.errore
                return
            }
            root.testoDettato(r.testo, per)
        })
    }

    function annullaMic() {
        if (statoMic !== "registra")
            return
        statoMic = "fermo"
        micAnteprima = ""
        esegui(["mic-annulla"], function () {})
    }

    // tasto del microfono: clic per iniziare, clic per finire
    function premiMic(per) {
        if (statoMic === "fermo")
            avviaMic(per)
        else if (statoMic === "registra")
            concludiMic()
    }

    // mentre registro leggo volume, testo e silenzio; se si e' fermato da solo, concludo
    Timer {
        interval: 200
        repeat: true
        running: root.statoMic === "registra" && root.micSessione !== ""
        property bool occupato: false
        onRunningChanged: occupato = false
        onTriggered: {
            if (occupato)
                return
            occupato = true
            const sessione = root.micSessione
            root.esegui(["mic-stato"], function (r) {
                occupato = false
                if (root.statoMic !== "registra" || !r || root.micSessione !== sessione)
                    return
                if (r.sessione && r.sessione !== sessione)
                    return  // risposta di una registrazione vecchia
                root.micLivello = r.livello || 0
                root.micParlato = !!r.parlato
                root.micSilenzio = r.silenzio || 0
                if (r.testo !== undefined)
                    root.micAnteprima = r.testo
                if (r.stato === "finale" || r.stato === "fatto") {
                    root.concludiMic()      // si e' fermato da solo: hai smesso di parlare
                } else if (r.stato === "nessuna") {
                    root.statoMic = "fermo"
                    root.micAnteprima = ""
                    root.errore = i18n("Non ho sentito nessuna voce: microfono spento")
                } else if (r.stato === "annullato") {
                    root.statoMic = "fermo"
                    root.micAnteprima = ""
                }
            })
        }
    }

    // Avvia il microfono all'apertura, se scelto nelle impostazioni
    // ("scorciatoia" = solo se aperto con la tastiera, "sempre" = anche col clic).
    function forseAvviaMic(daScorciatoia) {
        const quando = Plasmoid.configuration.micAllApertura || "scorciatoia"
        if (!(quando === "sempre" || (quando === "scorciatoia" && daScorciatoia)))
            return
        Qt.callLater(function () {
            if (!root.expanded || root.statoMic !== "fermo")
                return
            const per = root.schedaVisibile === 1 ? "sito" : "codice"
            if (per === "sito" && !Plasmoid.configuration.micSito)
                return
            if (per === "codice" && !root.codicePronto)
                return
            root.avviaMic(per)
        })
    }

    // cambiando scheda, una dettatura iniziata sull'altra si annulla
    onSchedaVisibileChanged: {
        if (statoMic === "registra" && micPer !== (schedaVisibile === 1 ? "sito" : "codice"))
            annullaMic()
    }

    // ------------------------------------------------------------ scorciatoie da tastiera
    // Generale: quella di Plasma (Plasmoid.globalShortcut), apre/chiude come il clic.
    // "Apri claude.ai" e "Apri Claude Code": registrate in KDE da ponte.py; quando le premi
    // KDE lancia "ponte.py apri ..." che sveglia l'attesa qui sotto.
    property bool apertoDaScorciatoia: false

    Connections {
        target: Plasmoid
        function onActivated() {
            if (root.conDesktop) {   // scorciatoia generale con Claude Desktop: apre/chiude la tendina
                root.alternaDesktop()
                return
            }
            // il popup si e' appena aperto/chiuso da solo (scorciatoia generale)
            Qt.callLater(function () {
                if (root.expanded)
                    root.forseAvviaMic(true)
            })
        }
    }

    // scheda: "tutti" | "sito" | "codice"
    property double ultimaApertura: 0
    function richiestaScorciatoia(scheda) {
        if (conDesktop) {
            alternaDesktop()
            return
        }
        const ora = Date.now()
        let voluta = schedaVisibile
        if (scheda === "sito" && conSito)
            voluta = 1
        else if (scheda === "codice" && conCodice)
            voluta = 0
        // stessa scorciatoia col popup gia' aperto su quella scheda: chiude...
        if (expanded && (scheda === "tutti" || voluta === schedaVisibile)) {
            // ...ma non se l'ho appena aperto (doppio colpo)
            if (ora - ultimaApertura > 1200)
                expanded = false
            return
        }
        if (uso === "entrambi" && voluta !== schedaVisibile)
            Plasmoid.configuration.modalita = voluta === 1 ? "sito" : "codice"
        ultimaApertura = ora
        if (expanded) {
            forseAvviaMic(true)   // era aperto sull'altra scheda: ho solo cambiato scheda
            return
        }
        // apro come fa KDE col tasto Meta (cosi' il popup si vede e prende la tastiera);
        // se per qualche motivo non succede niente, lo apro io
        apertoDaScorciatoia = true
        esegui(["attiva", Plasmoid.id], function (r) {
            if (!r || !r.ok)
                riservaApertura.interval = 0
            riservaApertura.restart()
        })
    }
    Timer {
        id: riservaApertura
        interval: 600
        onTriggered: {
            interval = 600
            if (!root.expanded && root.apertoDaScorciatoia)
                root.expanded = true
        }
    }

    readonly property bool usaScorciatoie: Plasmoid.configuration.scorciatoiaSito > 0 || Plasmoid.configuration.scorciatoiaCodice > 0
    readonly property bool haScorciatoiaGenerale: String(Plasmoid.globalShortcut) !== ""
    property string sorgenteAttesa: ""

    function registraScorciatoie() {
        esegui(["scorciatoie", Plasmoid.configuration.scorciatoiaSito || 0, Plasmoid.configuration.scorciatoiaCodice || 0],
               function (r) {
            if (r && !r.ok)
                root.errore = r.errore
        })
        riavviaAttesa()
    }
    Connections {
        target: Plasmoid.configuration
        ignoreUnknownSignals: true
        function onScorciatoiaSitoChanged() { root.registraScorciatoie() }
        function onScorciatoiaCodiceChanged() { root.registraScorciatoie() }
    }
    onHaScorciatoiaGeneraleChanged: riavviaAttesa()

    // "ponte.py aspetta" resta fermo (senza consumare) finche' non premi una scorciatoia
    P5Support.DataSource {
        id: attesa
        engine: "executable"
        connectedSources: []
        onNewData: function (sorgente, dati) {
            disconnectSource(sorgente)
            if (sorgente !== root.sorgenteAttesa)
                return
            root.sorgenteAttesa = ""
            let r = null
            try {
                r = JSON.parse(dati["stdout"])
            } catch (e) {}
            if (r && r.ok) {
                if (r.scheda)
                    root.richiestaScorciatoia(r.scheda)
                rilancioAttesa.interval = 50
            } else {
                rilancioAttesa.interval = 10000   // qualcosa non va: riprovo con calma
            }
            rilancioAttesa.restart()
        }
    }
    Timer {
        id: rilancioAttesa
        interval: 50
        onTriggered: root.attendi()
    }
    function attendi() {
        if (sorgenteAttesa !== "" || !usaScorciatoie)
            return
        contatore++
        sorgenteAttesa = "python3 '" + ponte + "' aspetta '" + Plasmoid.id + "' '" + (haScorciatoiaGenerale ? 1 : 0) + "' #" + contatore
        attesa.connectSource(sorgenteAttesa)
    }
    function riavviaAttesa() {
        if (sorgenteAttesa !== "") {
            const s = sorgenteAttesa
            sorgenteAttesa = ""
            attesa.disconnectSource(s)   // chiude il processo
        }
        rilancioAttesa.interval = 50
        rilancioAttesa.restart()
    }

    // ------------------------------------------------------------ icona nel pannello
    compactRepresentation: MouseArea {
        id: compatta
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
        property bool eraAperto: false
        onPressed: eraAperto = root.expanded
        onClicked: function (mouse) {
            if (root.conDesktop) {
                root.alternaDesktop()
            } else if (mouse.button === Qt.MiddleButton) {
                // clic centrale: apre direttamente claude.ai (se e' in uso)
                if (root.uso === "entrambi")
                    Plasmoid.configuration.modalita = "sito"
                root.expanded = true
            } else {
                root.expanded = !eraAperto
            }
        }

        Kirigami.Icon {
            anchors.fill: parent
            source: root.iconaFile
            active: compatta.containsMouse
        }
        // pallino quando Claude sta lavorando
        Rectangle {
            visible: root.stato.inCorso
            width: Math.max(6, parent.width / 4)
            height: width
            radius: width / 2
            color: Kirigami.Theme.positiveTextColor
            anchors.right: parent.right
            anchors.bottom: parent.bottom
            SequentialAnimation on opacity {
                running: root.stato.inCorso
                loops: Animation.Infinite
                NumberAnimation { to: 0.2; duration: 600 }
                NumberAnimation { to: 1; duration: 600 }
            }
        }
    }

    // ------------------------------------------------------------ popup
    fullRepresentation: Item {
        id: popup
        Layout.preferredWidth: Plasmoid.configuration.larghezza
        Layout.preferredHeight: Plasmoid.configuration.altezza
        Layout.minimumWidth: Kirigami.Units.gridUnit * 18
        Layout.minimumHeight: Kirigami.Units.gridUnit * 20

        // Il sito si crea la prima volta che serve e poi NON si distrugge piu':
        // ricrearlo faceva nascere un secondo profilo Chromium sulla stessa cartella
        // mentre il vecchio era ancora vivo (cosa che Chromium non regge).
        // Quando non si vede, SitoWeb lo mette a riposo da solo.
        property bool sitoCaricato: false
        function forseCaricaSito() {
            if (root.schedaVisibile === 1)
                sitoCaricato = true
        }
        Component.onCompleted: forseCaricaSito()
        Connections {
            target: root
            function onSchedaVisibileChanged() { popup.forseCaricaSito() }
        }


        ColumnLayout {
            anchors.fill: parent
            spacing: Kirigami.Units.smallSpacing

            // Barra in alto: modalità, nuova chat, puntina
            RowLayout {
                Layout.fillWidth: true
                PlasmaComponents3.TabBar {
                    id: schede
                    Layout.fillWidth: true
                    // le schede solo se si usano tutti e due
                    visible: root.uso === "entrambi"
                    currentIndex: root.schedaVisibile
                    onCurrentIndexChanged: {
                        if (root.uso === "entrambi")
                            Plasmoid.configuration.modalita = currentIndex === 1 ? "sito" : "codice"
                    }
                    // il clic su una scheda rompe il legame con schedaVisibile:
                    // quando cambia da fuori (scorciatoia, clic centrale) la riallineo
                    Connections {
                        target: root
                        function onSchedaVisibileChanged() { schede.currentIndex = root.schedaVisibile }
                    }
                    PlasmaComponents3.TabButton {
                        text: i18n("Claude Code")
                        icon.name: "utilities-terminal"
                    }
                    PlasmaComponents3.TabButton {
                        text: i18n("claude.ai")
                        icon.source: root.iconaFile
                    }
                }
                // con una sola scheda: solo il titolo
                RowLayout {
                    Layout.fillWidth: true
                    visible: root.uso !== "entrambi"
                    Kirigami.Icon {
                        source: root.uso === "codice" ? "utilities-terminal" : root.iconaFile
                        Layout.preferredWidth: Kirigami.Units.iconSizes.small
                        Layout.preferredHeight: Kirigami.Units.iconSizes.small
                    }
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        text: root.uso === "codice" ? "Claude Code" : "claude.ai"
                        font.bold: true
                    }
                }
                PlasmaComponents3.ToolButton {
                    visible: root.schedaVisibile === 0
                    icon.name: "list-add"
                    onClicked: root.nuovaConversazione()
                    PlasmaComponents3.ToolTip { text: i18n("Nuova conversazione") }
                }
                PlasmaComponents3.ToolButton {
                    id: puntina
                    icon.name: "window-pin"
                    checkable: true
                    checked: Plasmoid.configuration.fisso
                    onToggled: Plasmoid.configuration.fisso = puntina.checked
                    PlasmaComponents3.ToolTip {
                        text: puntina.checked ? i18n("Sblocca: si chiude cliccando fuori") : i18n("Blocca: resta aperto")
                    }
                }
            }

            StackLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                currentIndex: root.schedaVisibile

                ChatCodice {
                    principale: root
                }

                Loader {
                    // il sito si carica solo la prima volta che serve (risparmia RAM)
                    active: popup.sitoCaricato
                    source: "SitoWeb.qml"
                    onLoaded: item.principale = root
                }
            }
        }
    }
}
