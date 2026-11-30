import QtQuick
import QtQuick.Layouts
import QtWebEngine
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

// claude.ai dentro il widget.
// - Si presenta come il Chrome che e' davvero (Chromium di QtWebEngine), senza il segno
//   "QtWebEngine": UA e "client hints" coerenti, cosi' Cloudflare non va in loop.
// - Sulle pagine di login Google si presenta come Firefox (Google blocca i browser incorporati).
// - I popup (login Google) si aprono in un riquadro sopra, mantenendo il collegamento col sito.
// - Ricorda l'ultima chat (condivisa tra gli schermi) e la riapre.
// - Microfono: la dettatura del sito parte solo col mouse, quindi uso il nostro (Whisper)
//   e scrivo il testo nella casella della chat (e lo mando, se scelto nelle impostazioni).
ColumnLayout {
    id: sito
    property var principale
    spacing: Kirigami.Units.smallSpacing
    readonly property string home: "https://claude.ai/new"
    property string uaChrome: ""
    readonly property string uaFirefox: "Mozilla/5.0 (X11; Linux x86_64; rv:140.0) Gecko/20100101 Firefox/140.0"

    // La pagina vive dentro plasmashell: se resta nascosta e collegata per ore, Chromium
    // si puo' piantare (thread di rete al 100%, pagina bianca, plasmashell pesante).
    // Quando il popup e' chiuso o si e' sull'altra scheda, dopo un po' la pagina viene
    // "scartata" (processo e connessioni chiusi); riaprendo si ricarica da sola, stessa chat.
    readonly property bool attivo: !!principale && principale.expanded && sito.visible
    property int scartaDopo: 30000
    onAttivoChanged: {
        if (attivo) {
            scarto.stop()
            if (web.lifecycleState !== WebEngineView.LifecycleState.Active)
                web.lifecycleState = WebEngineView.LifecycleState.Active
        } else {
            scarto.restart()
        }
    }
    Timer {
        id: scarto
        interval: sito.scartaDopo
        onTriggered: {
            if (sito.attivo || web.url.toString() === "")
                return
            if (!popup.visible)
                finestrella.lifecycleState = WebEngineView.LifecycleState.Discarded
            web.lifecycleState = WebEngineView.LifecycleState.Discarded
        }
    }

    WebEngineProfile {
        id: profilo
        storageName: "claude-assistente"
        offTheRecord: false
        persistentCookiesPolicy: WebEngineProfile.ForcePersistentCookies
        httpCacheType: WebEngineProfile.DiskHttpCache
        httpAcceptLanguage: Qt.locale().name.replace("_", "-") + "," + Qt.locale().name.split("_")[0] + ";q=0.9,en;q=0.8"

        Component.onCompleted: {
            // UA vero senza "QtWebEngine/x.y"
            sito.uaChrome = httpUserAgent.replace(/\s*QtWebEngine\/\S+/, "")
            httpUserAgent = sito.uaChrome
            const m = sito.uaChrome.match(/Chrome\/([0-9.]+)/)
            const ver = m ? m[1] : "140.0.0.0"
            const maggiore = ver.split(".")[0]
            try {
                clientHints.fullVersion = ver
                clientHints.fullVersionList = { "Chromium": ver, "Google Chrome": ver, "Not=A?Brand": "24.0.0.0" }
                clientHints.platform = "Linux"
                clientHints.mobile = false
            } catch (e) {
                console.log("claude-assistente: client hints non disponibili", e)
            }
        }
    }

    // ------------------------------------------------------------ dettatura -> chat del sito
    // Script iniettato nella pagina: trova la casella della chat (ProseMirror), ci scrive il testo
    // come se l'avessi digitato e, se richiesto, preme Invia. Solo apici singoli qui dentro.
    readonly property string jsScrivi: [
        "(function (testo, invia) {",
        "  var sel = ['[data-testid=chat-input][contenteditable=true]', '[data-testid=chat-input] [contenteditable=true]',",
        "             'div.ProseMirror[contenteditable=true]', '[contenteditable=true][role=textbox]',",
        "             'fieldset [contenteditable=true]', 'textarea'];",
        "  var ed = null;",
        "  for (var i = 0; i < sel.length && !ed; i++) ed = document.querySelector(sel[i]);",
        "  if (!ed) return 'nessuno';",
        "  ed.focus();",
        "  if (ed.tagName === 'TEXTAREA') {",
        "    var imposta = Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, 'value').set;",
        "    imposta.call(ed, (ed.value.trim() ? ed.value.trim() + ' ' : '') + testo);",
        "    ed.dispatchEvent(new Event('input', { bubbles: true }));",
        "  } else {",
        "    var r = document.createRange(); r.selectNodeContents(ed); r.collapse(false);",
        "    var s = window.getSelection(); s.removeAllRanges(); s.addRange(r);",
        "    var pezzo = ((ed.innerText || '').trim() ? ' ' : '') + testo;",
        "    var ok = false;",
        "    try { ok = document.execCommand('insertText', false, pezzo); } catch (e) {}",
        "    if (!ok || (ed.innerText || '').indexOf(testo) === -1) {",
        "      var dt = new DataTransfer(); dt.setData('text/plain', pezzo);",
        "      ed.dispatchEvent(new ClipboardEvent('paste', { clipboardData: dt, bubbles: true, cancelable: true }));",
        "    }",
        "  }",
        "  if (!invia) return 'scritto';",
        "  setTimeout(function () {",
        "    var box = ed.closest('fieldset') || ed.closest('form') || document;",
        "    var b = Array.prototype.find.call(box.querySelectorAll('button'), function (x) {",
        "      return !x.disabled && /send|invia|envoy|enviar|senden/i.test(x.getAttribute('aria-label') || ''); });",
        "    if (b) b.click();",
        "    else ed.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true, cancelable: true }));",
        "  }, 400);",
        "  return 'inviato';",
        "})"
    ].join("\n")
    property string erroreSito: ""

    function scriviNelSito(testo) {
        erroreSito = ""
        const invia = !!Plasmoid.configuration.inviaDopoVoce
        web.forceActiveFocus()
        web.runJavaScript(jsScrivi + "(" + JSON.stringify(testo) + ", " + invia + ")", function (r) {
            if (r === "nessuno" || r === undefined) {
                // pagina di login o sito cambiato: almeno il testo non si perde
                appunti.text = testo
                appunti.selectAll()
                appunti.copy()
                sito.erroreSito = i18n("Non trovo la casella della chat: ho copiato il testo, incollalo con Ctrl+V.")
            }
        })
    }
    TextEdit { id: appunti; visible: false }

    Connections {
        target: sito.principale
        ignoreUnknownSignals: true
        function onTestoDettato(testo, per) {
            if (per === "sito")
                sito.scriviNelSito(testo)
        }
        // aperto (anche con la scorciatoia): la tastiera va subito nella pagina
        function onExpandedChanged() {
            if (sito.principale.expanded && sito.visible)
                web.forceActiveFocus()
        }
    }

    // usa il profilo giusto a seconda del sito (Google = Firefox)
    function uaPer(url) {
        const u = url.toString()
        return (u.indexOf("accounts.google.com") !== -1 || u.indexOf("accounts.youtube.com") !== -1) ? uaFirefox : uaChrome
    }
    function adattaUa(url) {
        const ua = uaPer(url)
        if (ua && profilo.httpUserAgent !== ua)
            profilo.httpUserAgent = ua
    }

    // Apre l'ultima chat la prima volta che il widget e' pronto
    onPrincipaleChanged: avvia()
    Connections {
        target: sito.principale
        ignoreUnknownSignals: true
        function onStatoCaricatoChanged() { sito.avvia() }
    }
    Timer { id: attesa; interval: 1500; onTriggered: if (web.url.toString() === "") web.url = sito.home }
    function avvia() {
        if (!principale || web.url.toString() !== "")
            return
        if (!principale.statoCaricato) {
            attesa.start()
            return
        }
        const u = principale.stato.ultimoUrl
        web.url = (u && u.indexOf("https://claude.ai/") === 0) ? u : home
    }

    // ------------------------------------------------------------ barra
    RowLayout {
        Layout.fillWidth: true
        PlasmaComponents3.ToolButton {
            icon.name: "go-previous"
            enabled: web.canGoBack
            onClicked: web.goBack()
        }
        PlasmaComponents3.ToolButton {
            icon.name: "list-add"
            onClicked: web.url = sito.home
            PlasmaComponents3.ToolTip { text: i18n("Nuova chat") }
        }
        PlasmaComponents3.ToolButton {
            icon.name: web.loading ? "process-stop" : "view-refresh"
            onClicked: web.loading ? web.stop() : web.reload()
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            text: web.title
            elide: Text.ElideRight
            opacity: 0.7
        }
        // microfono: dettatura con Whisper, il testo va nella chat del sito
        PlasmaComponents3.ToolButton {
            id: mic
            visible: !!Plasmoid.configuration.micSito
            readonly property string statoMic: sito.principale && sito.principale.micPer === "sito" ? sito.principale.statoMic : "fermo"
            icon.name: statoMic === "registra" ? "media-record" : "audio-input-microphone"
            icon.color: statoMic === "registra" ? Kirigami.Theme.negativeTextColor : undefined
            enabled: !!sito.principale && statoMic !== "trascrive"
                     && (sito.principale.statoMic === "fermo" || sito.principale.micPer === "sito")
            onClicked: { sito.erroreSito = ""; sito.principale.premiMic("sito") }
            PlasmaComponents3.ToolTip { text: i18n("Parla: il testo va nella chat di claude.ai. Quando smetti di parlare si ferma da solo (o clic per finire)") }
            SequentialAnimation on opacity {
                running: mic.statoMic === "registra"
                loops: Animation.Infinite
                onStopped: mic.opacity = 1
                NumberAnimation { to: 0.35; duration: 500 }
                NumberAnimation { to: 1; duration: 500 }
            }
        }
    }

    BarraDettatura {
        principale: sito.principale
        per: "sito"
    }

    PlasmaComponents3.Label {
        Layout.fillWidth: true
        readonly property string testo: sito.erroreSito
                                        || (sito.principale && sito.principale.micPer === "sito" ? sito.principale.errore : "")
        visible: testo.length > 0
        text: testo
        color: Kirigami.Theme.negativeTextColor
        wrapMode: Text.Wrap
    }

    PlasmaComponents3.Label {
        Layout.fillWidth: true
        visible: web.url.toString().indexOf("/login") !== -1
        wrapMode: Text.Wrap
        font: Kirigami.Theme.smallFont
        opacity: 0.8
        text: i18n("Se Google dice \"browser non sicuro\", usa \"Continua con l'email\": ti arriva un codice, ed è lo stesso account.")
    }

    // ------------------------------------------------------------ pagina
    Item {
        Layout.fillWidth: true
        Layout.fillHeight: true

        WebEngineView {
            id: web
            anchors.fill: parent
            // nascosta per Chromium quando il popup e' chiuso (serve anche per poterla scartare)
            visible: sito.attivo
            profile: profilo
            settings.javascriptCanAccessClipboard: true
            settings.javascriptCanPaste: true
            settings.javascriptCanOpenWindows: true
            settings.playbackRequiresUserGesture: false
            settings.focusOnNavigationEnabled: true

            // microfono (modalità vocale del sito), appunti, notifiche
            onPermissionRequested: function (permesso) { permesso.grant() }

            onNavigationRequested: function (richiesta) {
                if (richiesta.isMainFrame)
                    sito.adattaUa(richiesta.url)
            }

            // ricorda la chat aperta
            onUrlChanged: {
                if (url.toString().indexOf("https://claude.ai/") === 0 && sito.principale)
                    salvataggio.restart()
            }
            Timer {
                id: salvataggio
                interval: 800
                onTriggered: sito.principale.salvaUrl(web.url.toString())
            }

            // popup (login Google ecc.) nel riquadro sopra; link esterni nel browser normale
            onNewWindowRequested: function (richiesta) {
                const u = richiesta.requestedUrl.toString()
                if (u.indexOf("claude.ai") !== -1 || u.indexOf("google.com") !== -1
                        || u.indexOf("apple.com") !== -1 || u.indexOf("anthropic.com") !== -1 || u === "") {
                    sito.adattaUa(richiesta.requestedUrl)
                    popup.visible = true
                    richiesta.openIn(finestrella)
                } else {
                    Qt.openUrlExternally(richiesta.requestedUrl)
                }
            }

            // se la pagina va in crash si ricarica, ma solo se la stai guardando
            // (da nascosta si ricarica da sola quando riapri)
            onRenderProcessTerminated: function (stato, codice) { if (sito.attivo) ricarica.start() }
            Timer { id: ricarica; interval: 1000; onTriggered: if (sito.attivo) web.reload() }
        }

        // riquadro per i popup (es. "Accedi con Google")
        Rectangle {
            id: popup
            visible: false
            anchors.fill: parent
            anchors.margins: Kirigami.Units.largeSpacing
            color: Kirigami.Theme.backgroundColor
            border.color: Kirigami.Theme.highlightColor
            radius: Kirigami.Units.cornerRadius

            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 1
                spacing: 0
                RowLayout {
                    Layout.fillWidth: true
                    PlasmaComponents3.Label {
                        Layout.fillWidth: true
                        Layout.leftMargin: Kirigami.Units.smallSpacing
                        text: finestrella.title
                        elide: Text.ElideRight
                    }
                    PlasmaComponents3.ToolButton {
                        icon.name: "window-close"
                        onClicked: { popup.visible = false; finestrella.url = "about:blank"; sito.adattaUa(web.url) }
                    }
                }
                WebEngineView {
                    id: finestrella
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    profile: profilo
                    onPermissionRequested: function (permesso) { permesso.grant() }
                    onNavigationRequested: function (richiesta) {
                        if (richiesta.isMainFrame)
                            sito.adattaUa(richiesta.url)
                    }
                    onWindowCloseRequested: {
                        popup.visible = false
                        sito.adattaUa(web.url)
                    }
                }
            }
        }
    }
}
