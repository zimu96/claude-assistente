import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.kirigami as Kirigami

// Stato di Claude Code (la CLI) su questo computer e, se manca qualcosa,
// come installarlo e fare il login. Usato nella scheda Claude Code e nelle impostazioni.
ColumnLayout {
    id: guida
    property var info: null          // risposta di "ponte.py controlla-claude"
    signal riprova()
    spacing: Kirigami.Units.smallSpacing

    readonly property bool caricato: !!info
    readonly property bool installato: caricato && !!info.installato
    // login sconosciuto (versione vecchia di claude) = non blocco
    readonly property bool pronto: installato && info.login !== false
    readonly property string percorsoBreve: installato ? String(info.percorso).replace(/^\/home\/[^\/]+/, "~") : "~/.local/bin/claude"

    Kirigami.Heading {
        Layout.fillWidth: true
        level: 4
        wrapMode: Text.Wrap
        text: !guida.caricato ? i18n("Controllo Claude Code…")
            : !guida.installato ? i18n("Claude Code non è installato su questo computer")
            : !guida.pronto ? i18n("Claude Code è installato, ma manca il login")
            : i18n("✔ Claude Code è pronto")
        color: guida.caricato && !guida.pronto ? Kirigami.Theme.negativeTextColor : Kirigami.Theme.textColor
    }

    QQC2.Label {
        Layout.fillWidth: true
        visible: guida.pronto
        wrapMode: Text.Wrap
        opacity: 0.8
        text: [guida.info ? guida.info.versione : "",
               guida.info && guida.info.piano ? i18n("piano %1", guida.info.piano) : "",
               guida.percorsoBreve].filter(function (x) { return !!x }).join("  ·  ")
    }

    QQC2.Label {
        Layout.fillWidth: true
        visible: guida.caricato && !guida.pronto
        wrapMode: Text.Wrap
        text: i18n("La scheda Claude Code usa il programma Claude Code (la CLI) installato su questo computer, con il login già fatto: senza, qui non funziona.")
    }
    QQC2.Label {
        Layout.fillWidth: true
        visible: guida.caricato && !guida.pronto
        wrapMode: Text.Wrap
        opacity: 0.8
        text: i18n("Serve un piano Pro, Max, Team o Enterprise (oppure un account Console). Il piano gratuito di claude.ai non comprende Claude Code: in quel caso nelle impostazioni del widget scegli «Solo claude.ai».")
    }

    // 1. installare
    QQC2.Label {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
        visible: guida.caricato && !guida.installato
        wrapMode: Text.Wrap
        font.bold: true
        text: i18n("1. Installa: apri il terminale e incolla questo comando (per %1):", guida.info ? guida.info.distro : "Linux")
    }
    RigaComando {
        visible: guida.caricato && !guida.installato
        comando: guida.info ? guida.info.comandoInstalla : ""
    }

    // 2. login
    QQC2.Label {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
        visible: guida.caricato && !guida.pronto
        wrapMode: Text.Wrap
        font.bold: true
        text: (guida.installato ? "" : "2. ") + i18n("Fai il login: nel terminale scrivi questo comando, si apre il browser per entrare col tuo account Claude.")
    }
    RigaComando {
        visible: guida.caricato && !guida.pronto
        comando: guida.percorsoBreve + " auth login"
    }

    QQC2.Label {
        Layout.fillWidth: true
        Layout.topMargin: Kirigami.Units.smallSpacing
        visible: guida.caricato && !guida.pronto
        wrapMode: Text.Wrap
        font.bold: true
        text: (guida.installato ? "" : "3. ") + i18n("Poi torna qui e premi «Controlla di nuovo».")
    }

    RowLayout {
        Layout.fillWidth: true
        QQC2.Button {
            icon.name: "view-refresh"
            text: i18n("Controlla di nuovo")
            onClicked: guida.riprova()
        }
        QQC2.Label {
            Layout.fillWidth: true
            visible: guida.caricato && !guida.pronto
            wrapMode: Text.Wrap
            textFormat: Text.StyledText
            text: "<a href=\"" + (guida.info ? guida.info.guida : "") + "\">" + i18n("Guida ufficiale all'installazione") + "</a>"
            onLinkActivated: function (link) { Qt.openUrlExternally(link) }
            HoverHandler { cursorShape: Qt.PointingHandCursor }
        }
    }

    // un comando da copiare: campo di sola lettura + tasto Copia
    component RigaComando: RowLayout {
        id: riga
        property string comando
        property bool copiato: false
        Layout.fillWidth: true
        // su piu' righe: il comando si vede tutto, anche se e' lungo
        QQC2.TextArea {
            id: campoComando
            Layout.fillWidth: true
            readOnly: true
            selectByMouse: true
            wrapMode: TextEdit.WrapAnywhere
            text: riga.comando
            font.family: "monospace"
        }
        QQC2.Button {
            icon.name: riga.copiato ? "dialog-ok-apply" : "edit-copy"
            text: riga.copiato ? i18n("Copiato") : i18n("Copia")
            onClicked: {
                campoComando.selectAll()
                campoComando.copy()
                campoComando.deselect()
                riga.copiato = true
                rimetti.restart()
            }
            Timer { id: rimetti; interval: 2000; onTriggered: riga.copiato = false }
        }
    }
}
