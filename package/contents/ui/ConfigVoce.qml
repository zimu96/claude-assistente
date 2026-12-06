import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.kquickcontrols as KQuickControls
import org.kde.plasma.plasmoid
import org.kde.plasma.plasma5support as P5Support

// Impostazioni: scorciatoie da tastiera, microfono e modelli vocali (Whisper)
KCM.SimpleKCM {
    id: pagina
    property string cfg_uso
    readonly property string usoScelto: ["codice", "sito", "desktop"].indexOf(cfg_uso) !== -1 ? cfg_uso : "entrambi"
    // con Claude Desktop microfono e voce del widget non servono (l'app ha la sua dettatura)
    readonly property bool conVoce: usoScelto !== "desktop"

    property int cfg_scorciatoiaSito
    property int cfg_scorciatoiaCodice
    property string cfg_micAllApertura
    property alias cfg_silenzio: silenzio.value
    property bool cfg_inviaDopoVoce
    property alias cfg_micSito: micSito.checked
    property alias cfg_lingua: lingua.text
    property string cfg_modelloVoce

    // La scorciatoia generale e' quella di Plasma per il widget (la stessa della
    // scheda "Scorciatoie da tastiera"): non sta nella configurazione, la salvo a mano.
    property bool unsavedChanges: false
    function saveConfig() {
        Plasmoid.globalShortcut = generale.keySequence
        unsavedChanges = false
    }

    // sequenza di tasti -> numero (tasto | modificatori), quello che vuole KDE
    property list<int> codici
    function codiceTasti(sequenza) {
        codici = sequenza
        return codici.length > 0 ? codici[0] : 0
    }
    // tasto "morto" (accenti della tastiera internazionale, es. ` ' ~ ^): aspetta la lettera
    // dopo, quindi come scorciatoia non scatta mai
    function tastoMorto(n) {
        const tasto = n & 0x01FFFFFF
        return tasto >= 0x01001250 && tasto <= 0x010012FF
    }
    // solo Maiusc + un tasto che scrive (es. Maiusc+Spazio): scatta anche mentre scrivi
    function soloMaiusc(n) {
        return n !== 0 && ((n & 0xFE000000) >>> 0) === 0x02000000 && (n & 0x01FFFFFF) < 0x01000000
    }
    property string avvisoTasti: ""
    function aggiornaAvvisi(bloccato) {
        const tasti = [codiceTasti(generale.keySequence), cfg_scorciatoiaSito, cfg_scorciatoiaCodice]
        let righe = []
        if (bloccato)
            righe.push(bloccato)
        if (tastoMorto(cfg_scorciatoiaSito) || tastoMorto(cfg_scorciatoiaCodice) || tastoMorto(tasti[0]))
            righe.push(i18n("Una scorciatoia usa un tasto «morto» (accento della tastiera internazionale): non funziona, scegline un'altra."))
        if (tasti.some(soloMaiusc))
            righe.push(i18n("Attenzione: una scorciatoia usa solo Maiusc (es. Maiusc+Spazio). Può scattare mentre scrivi in maiuscolo: meglio aggiungere Meta, Ctrl o Alt."))
        avvisoTasti = righe.join("\n")
    }
    // tasto scelto: se e' morto lo rifiuto e rimetto quello di prima
    function tastoScelto(campo, vecchio) {
        const n = codiceTasti(campo.keySequence)
        if (tastoMorto(n)) {
            campo.keySequence = vecchio
            aggiornaAvvisi(i18n("Quel tasto è un accento «morto» della tastiera internazionale (es. il tasto ` vicino all'1): come scorciatoia non scatta. Scegline un altro, per esempio Meta+C."))
            return vecchio
        }
        aggiornaAvvisi("")
        return n
    }

    // ------------------------------------------------------------ modelli vocali (ponte.py)
    readonly property string ponte: decodeURIComponent(Qt.resolvedUrl("../code/ponte.py").toString().replace("file://", ""))
    property var info: ({ modelli: {}, scaricabili: ["small", "base", "large-v3-turbo"], progresso: {}, usato: "" })
    readonly property bool scarica: info.progresso && info.progresso.stato === "scarico"
    property int n: 0

    P5Support.DataSource {
        id: esec
        engine: "executable"
        onNewData: function (s, d) {
            disconnectSource(s)
            try {
                const r = JSON.parse(d.stdout)
                if (r.modelli !== undefined)
                    pagina.info = r
            } catch (e) {}
            if (s.indexOf("modello-scarica") !== -1)
                pagina.leggi()
        }
    }
    function leggi() { esec.connectSource("python3 '" + ponte + "' modello-stato #" + (++n)) }
    Component.onCompleted: {
        leggi()
        Qt.callLater(aggiornaAvvisi, "")   // mostra subito se una scorciatoia salvata non va
    }
    Timer { interval: 1000; repeat: true; running: pagina.scarica; onTriggered: pagina.leggi() }

    Kirigami.FormLayout {
        // ------------------------------------------------------------ scorciatoie
        Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: i18n("Scorciatoie da tastiera") }

        KQuickControls.KeySequenceItem {
            id: generale
            Kirigami.FormData.label: pagina.usoScelto === "entrambi" ? i18n("Apri (ultima scheda usata):") : i18n("Apri:")
            multiKeyShortcutsAllowed: false
            keySequence: Plasmoid.globalShortcut
            onKeySequenceModified: {
                if (pagina.tastoMorto(pagina.codiceTasti(keySequence)))
                    pagina.tastoScelto(generale, Plasmoid.globalShortcut)
                else
                    pagina.aggiornaAvvisi("")
                pagina.unsavedChanges = String(keySequence) !== String(Plasmoid.globalShortcut)
            }
        }
        KQuickControls.KeySequenceItem {
            id: tastoSito
            Kirigami.FormData.label: i18n("Apri claude.ai:")
            visible: pagina.usoScelto === "entrambi"
            multiKeyShortcutsAllowed: false
            Component.onCompleted: keySequence = pagina.cfg_scorciatoiaSito
            onKeySequenceModified: pagina.cfg_scorciatoiaSito = pagina.tastoScelto(tastoSito, pagina.cfg_scorciatoiaSito)
        }
        KQuickControls.KeySequenceItem {
            id: tastoCodice
            Kirigami.FormData.label: i18n("Apri Claude Code:")
            visible: pagina.usoScelto === "entrambi"
            multiKeyShortcutsAllowed: false
            Component.onCompleted: keySequence = pagina.cfg_scorciatoiaCodice
            onKeySequenceModified: pagina.cfg_scorciatoiaCodice = pagina.tastoScelto(tastoCodice, pagina.cfg_scorciatoiaCodice)
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            visible: text.length > 0
            wrapMode: Text.Wrap
            text: pagina.avvisoTasti
            color: Kirigami.Theme.negativeTextColor
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: pagina.usoScelto === "desktop"
                  ? i18n("Apre e chiude Claude Desktop a tendina, come il clic sull'icona.")
                  : i18n("Premi di nuovo la stessa scorciatoia per chiudere. Se il popup è aperto sull'altra scheda, la scorciatoia cambia scheda. Le scorciatoie compaiono anche in Impostazioni di sistema → Scorciatoie → «Claude Assistente».")
        }

        // ------------------------------------------------------------ microfono
        Kirigami.Separator { visible: pagina.conVoce; Kirigami.FormData.isSection: true; Kirigami.FormData.label: i18n("Microfono") }

        QQC2.ComboBox {
            visible: pagina.conVoce
            id: avvioMic
            Kirigami.FormData.label: i18n("Avvia il microfono:")
            textRole: "testo"
            valueRole: "valore"
            model: [
                { testo: i18n("Solo quando apro con la scorciatoia"), valore: "scorciatoia" },
                { testo: i18n("Sempre, anche quando apro col clic"), valore: "sempre" },
                { testo: i18n("Mai: lo avvio io col tasto del microfono"), valore: "mai" }
            ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(pagina.cfg_micAllApertura))
            onActivated: pagina.cfg_micAllApertura = currentValue
        }

        RowLayout {
            visible: pagina.conVoce
            Kirigami.FormData.label: i18n("Si ferma da solo dopo:")
            QQC2.SpinBox {
                id: silenzio
                from: 1
                to: 10
            }
            QQC2.Label { text: i18np("secondo di silenzio", "secondi di silenzio", silenzio.value) }
        }

        QQC2.ButtonGroup { id: gruppoInvio }
        QQC2.RadioButton {
            visible: pagina.conVoce
            Kirigami.FormData.label: i18n("Quando si ferma:")
            QQC2.ButtonGroup.group: gruppoInvio
            text: i18n("Manda subito il messaggio a Claude")
            checked: pagina.cfg_inviaDopoVoce
            onToggled: if (checked) pagina.cfg_inviaDopoVoce = true
        }
        QQC2.RadioButton {
            visible: pagina.conVoce
            QQC2.ButtonGroup.group: gruppoInvio
            text: i18n("Scrive il testo e aspetta: lo mandi tu (clic su Invia)")
            checked: !pagina.cfg_inviaDopoVoce
            onToggled: if (checked) pagina.cfg_inviaDopoVoce = false
        }

        QQC2.CheckBox {
            id: micSito
            visible: pagina.conVoce && pagina.usoScelto !== "codice"
            text: i18n("Microfono anche su claude.ai")
        }
        QQC2.Label {
            visible: pagina.conVoce
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: pagina.usoScelto === "codice"
                  ? i18n("Il microfono si può sempre fermare anche a mano, col suo tasto. Se non parli per 15 secondi si spegne da solo.")
                  : i18n("Su claude.ai il testo dettato viene scritto nella casella della chat del sito (la dettatura del sito si avvia solo col mouse). Il microfono si può sempre fermare anche a mano, col suo tasto. Se non parli per 15 secondi si spegne da solo.")
        }

        // ------------------------------------------------------------ Whisper
        Kirigami.Separator { visible: pagina.conVoce; Kirigami.FormData.isSection: true; Kirigami.FormData.label: i18n("Voce (Whisper)") }

        QQC2.TextField {
            visible: pagina.conVoce
            id: lingua
            Kirigami.FormData.label: i18n("Lingua:")
            placeholderText: "it"
        }

        QQC2.ComboBox {
            visible: pagina.conVoce
            id: sceltaVoce
            Kirigami.FormData.label: i18n("Modello vocale:")
            Layout.minimumWidth: Kirigami.Units.gridUnit * 14
            readonly property var nomi: Object.keys(pagina.info.modelli || {})
            model: [i18n("Automatico")].concat(nomi)
            currentIndex: Math.max(0, nomi.indexOf(pagina.cfg_modelloVoce) + 1)
            onActivated: pagina.cfg_modelloVoce = currentIndex === 0 ? "" : nomi[currentIndex - 1]
        }
        QQC2.Label {
            visible: pagina.conVoce
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: Object.keys(pagina.info.modelli || {}).length === 0
                  ? i18n("Nessun modello trovato: scaricane uno qui sotto (\"small\" va bene per l'italiano).")
                  : i18n("In uso: %1", pagina.info.usato)
        }

        RowLayout {
            visible: pagina.conVoce
            Kirigami.FormData.label: i18n("Scarica modello:")
            QQC2.ComboBox {
                id: daScaricare
                model: pagina.info.scaricabili
                enabled: !pagina.scarica
            }
            QQC2.Button {
                icon.name: "download"
                text: i18n("Scarica")
                enabled: !pagina.scarica
                onClicked: esec.connectSource("python3 '" + pagina.ponte + "' modello-scarica " + daScaricare.currentText + " #" + (++pagina.n))
            }
        }
        QQC2.ProgressBar {
            Layout.fillWidth: true
            visible: pagina.conVoce && pagina.scarica
            from: 0
            to: (pagina.info.progresso && pagina.info.progresso.totale) || 1
            value: (pagina.info.progresso && pagina.info.progresso.fatto) || 0
        }
        QQC2.Label {
            readonly property var p: pagina.info.progresso || {}
            visible: pagina.conVoce && !!p.stato
            text: p.stato === "scarico" ? i18n("Scarico %1: %2 / %3 MB", p.nome, Math.round(p.fatto / 1e6), Math.round(p.totale / 1e6))
                : p.stato === "fatto" ? i18n("✔ %1 scaricato", p.nome)
                : p.stato === "errore" ? i18n("Errore: %1", p.errore) : ""
            color: p.stato === "errore" ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
        }
    }
}
