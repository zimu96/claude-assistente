import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.plasma.extras as PlasmaExtras
import org.kde.kirigami as Kirigami

ColumnLayout {
    id: chat
    property var principale
    readonly property var stato: principale ? principale.stato : ({ messaggi: [] })
    // il microfono e' in main.qml (uno solo per le due schede): qui solo se e' "mio"
    readonly property string statoMic: principale && principale.micPer === "codice" ? principale.statoMic : "fermo"
    spacing: Kirigami.Units.smallSpacing

    // ------------------------------------------------------------ Claude Code c'e'?
    // Se manca la CLI o il login, al posto della chat mostro come installarla.
    property var verificaClaude: null
    readonly property bool mostraGuida: !!verificaClaude && !guidaClaude.pronto
    // senza Claude Code il microfono non parte da solo all'apertura
    Binding {
        target: chat.principale
        property: "codicePronto"
        value: !chat.mostraGuida
        when: !!chat.principale
    }
    function controllaClaude() {
        if (!principale || !principale.conCodice)
            return
        principale.esegui(["controlla-claude", principale.b64(Plasmoid.configuration.comandoClaude)], function (r) {
            if (r && r.ok)
                chat.verificaClaude = r
        })
    }
    Connections {
        target: Plasmoid.configuration
        ignoreUnknownSignals: true
        function onComandoClaudeChanged() { chat.controllaClaude() }
    }
    Connections {
        target: chat.principale
        ignoreUnknownSignals: true
        function onConCodiceChanged() { chat.controllaClaude() }
    }

    PlasmaComponents3.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: chat.mostraGuida
        contentWidth: availableWidth
        ComeInstallare {
            id: guidaClaude
            width: parent.width
            info: chat.verificaClaude
            onRiprova: chat.controllaClaude()
        }
    }

    // ------------------------------------------------------------ messaggi
    ListModel { id: modello }

    // aggiorna solo cio' che e' cambiato (niente sfarfallio, la selezione resta)
    function sincronizza() {
        const m = stato.messaggi || []
        while (modello.count > m.length)
            modello.remove(modello.count - 1)
        for (let i = 0; i < m.length; i++) {
            const v = {
                ruolo: m[i].ruolo || "",
                testo: m[i].testo || "",
                strumenti: (m[i].strumenti || []).join("\n"),
                parziale: !!m[i].parziale
            }
            if (i >= modello.count) {
                modello.append(v)
            } else {
                const o = modello.get(i)
                for (const k in v)
                    if (o[k] !== v[k])
                        modello.setProperty(i, k, v[k])
            }
        }
    }
    onStatoChanged: sincronizza()
    Component.onCompleted: {
        sincronizza()
        controllaClaude()
    }

    PlasmaComponents3.ScrollView {
        Layout.fillWidth: true
        Layout.fillHeight: true
        visible: !chat.mostraGuida

        ListView {
            id: lista
            model: modello
            spacing: Kirigami.Units.largeSpacing
            clip: true
            // resta in fondo mentre arrivano parole nuove
            onCountChanged: Qt.callLater(positionViewAtEnd)
            onContentHeightChanged: if (atYEnd || chat.stato.inCorso) Qt.callLater(positionViewAtEnd)

            delegate: Item {
                id: riga
                required property string ruolo
                required property string testo
                required property string strumenti
                required property bool parziale
                readonly property bool mio: ruolo === "utente"
                width: ListView.view.width
                height: fumetto.height

                Rectangle {
                    id: fumetto
                    anchors.right: riga.mio ? parent.right : undefined
                    anchors.left: riga.mio ? undefined : parent.left
                    width: Math.min(riga.width - Kirigami.Units.gridUnit * (riga.mio ? 3 : 0.5),
                                    contenuto.implicitWidth + Kirigami.Units.largeSpacing * 2)
                    height: contenuto.implicitHeight + Kirigami.Units.largeSpacing * 2
                    radius: Kirigami.Units.cornerRadius * 2
                    color: riga.mio ? Qt.alpha(Kirigami.Theme.highlightColor, 0.25)
                                    : Qt.alpha(Kirigami.Theme.textColor, 0.06)

                    ColumnLayout {
                        id: contenuto
                        x: Kirigami.Units.largeSpacing
                        y: Kirigami.Units.largeSpacing
                        width: fumetto.width - Kirigami.Units.largeSpacing * 2
                        spacing: Kirigami.Units.smallSpacing

                        // strumenti usati da Claude (Bash, Read, …)
                        Repeater {
                            model: riga.strumenti ? riga.strumenti.split("\n") : []
                            PlasmaComponents3.Label {
                                required property string modelData
                                Layout.fillWidth: true
                                text: "🔧 " + modelData
                                elide: Text.ElideRight
                                font: Kirigami.Theme.smallFont
                                opacity: 0.65
                            }
                        }

                        TextEdit {
                            id: testo
                            Layout.fillWidth: true
                            Layout.maximumWidth: riga.width - Kirigami.Units.gridUnit * 3
                            visible: text.length > 0
                            text: riga.testo
                            textFormat: riga.mio ? TextEdit.PlainText : TextEdit.MarkdownText
                            wrapMode: TextEdit.Wrap
                            readOnly: true
                            selectByMouse: true
                            color: Kirigami.Theme.textColor
                            selectionColor: Kirigami.Theme.highlightColor
                            selectedTextColor: Kirigami.Theme.highlightedTextColor
                            onLinkActivated: function (link) { Qt.openUrlExternally(link) }
                            HoverHandler {
                                enabled: testo.hoveredLink !== ""
                                cursorShape: Qt.PointingHandCursor
                            }
                        }

                        PlasmaComponents3.BusyIndicator {
                            visible: riga.parziale
                            running: visible
                            Layout.preferredHeight: Kirigami.Units.iconSizes.medium
                            Layout.preferredWidth: Layout.preferredHeight
                        }
                    }

                    // copia il messaggio
                    PlasmaComponents3.ToolButton {
                        visible: !riga.mio && !riga.parziale && sopra.hovered
                        anchors.top: parent.top
                        anchors.right: parent.right
                        icon.name: "edit-copy"
                        display: QQC2.AbstractButton.IconOnly
                        onClicked: {
                            testo.selectAll(); testo.copy(); testo.deselect()
                        }
                    }
                    HoverHandler { id: sopra }
                }
            }

            PlasmaExtras.PlaceholderMessage {
                anchors.centerIn: parent
                width: parent.width - Kirigami.Units.gridUnit * 2
                visible: lista.count === 0
                iconName: "dialog-messages"
                text: i18n("Ciao! Chiedimi qualcosa")
                explanation: i18n("Uso Claude Code sul tuo PC, con il login che hai già fatto nel terminale. La conversazione resta salvata anche se chiudi la finestra.")
            }
        }
    }

    PlasmaComponents3.Label {
        Layout.fillWidth: true
        visible: text.length > 0
        text: principale ? principale.errore : ""
        color: Kirigami.Theme.negativeTextColor
        wrapMode: Text.Wrap
    }

    // ------------------------------------------------------------ dettatura in diretta
    BarraDettatura {
        principale: chat.principale
        per: "codice"
    }

    // ------------------------------------------------------------ scrittura
    RowLayout {
        Layout.fillWidth: true
        visible: !chat.mostraGuida

        PlasmaComponents3.ScrollView {
            Layout.fillWidth: true
            Layout.maximumHeight: Kirigami.Units.gridUnit * 8
            PlasmaComponents3.TextArea {
                id: campo
                placeholderText: chat.statoMic === "registra" ? i18n("Ti ascolto… quando smetti di parlare mi fermo da solo")
                               : chat.statoMic === "trascrive" ? i18n("Trascrivo…")
                               : i18n("Scrivi a Claude… (Invio manda, Maiusc+Invio a capo)")
                wrapMode: TextEdit.Wrap
                Keys.onPressed: function (e) {
                    if (e.key === Qt.Key_Escape && chat.statoMic === "registra") {
                        principale.annullaMic()
                        e.accepted = true
                    } else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && !(e.modifiers & Qt.ShiftModifier)) {
                        chat.manda()
                        e.accepted = true
                    }
                }
                // se cominci a scrivere mentre il microfono ascolta, il microfono si spegne
                onTextChanged: if (activeFocus && chat.statoMic === "registra") principale.annullaMic()
            }
        }

        PlasmaComponents3.ToolButton {
            id: mic
            icon.name: chat.statoMic === "registra" ? "media-record" : "audio-input-microphone"
            icon.color: chat.statoMic === "registra" ? Kirigami.Theme.negativeTextColor : undefined
            enabled: chat.statoMic !== "trascrive" && (principale.statoMic === "fermo" || principale.micPer === "codice")
            onClicked: principale.premiMic("codice")
            PlasmaComponents3.ToolTip { text: i18n("Parla: quando smetti di parlare si ferma da solo (o clic per finire)") }
            SequentialAnimation on opacity {
                running: chat.statoMic === "registra"
                loops: Animation.Infinite
                onStopped: mic.opacity = 1
                NumberAnimation { to: 0.35; duration: 500 }
                NumberAnimation { to: 1; duration: 500 }
            }
        }

        PlasmaComponents3.ToolButton {
            icon.name: chat.stato.inCorso ? "media-playback-stop" : "document-send"
            enabled: chat.stato.inCorso || campo.text.trim().length > 0
            onClicked: chat.stato.inCorso ? principale.fermaRisposta() : chat.manda()
            PlasmaComponents3.ToolTip { text: chat.stato.inCorso ? i18n("Ferma") : i18n("Invia") }
        }
    }

    function manda() {
        if (stato.inCorso || !campo.text.trim())
            return
        principale.inviaMessaggio(campo.text)
        campo.text = ""
    }

    // testo dettato pronto (il microfono si e' fermato col silenzio o col clic)
    Connections {
        target: chat.principale
        function onTestoDettato(testo, per) {
            if (per !== "codice" || chat.mostraGuida)
                return
            campo.text = (campo.text.trim() ? campo.text.trim() + " " : "") + testo
            if (Plasmoid.configuration.inviaDopoVoce && !chat.stato.inCorso) {
                chat.manda()
            } else {
                campo.forceActiveFocus()
                campo.cursorPosition = campo.length
            }
        }
    }

    // riaprendo il popup (se il microfono e' acceso e si chiude il popup, lo annulla main.qml)
    Connections {
        target: principale
        function onExpandedChanged() {
            // se mancava Claude Code, riaprendo ricontrollo (magari l'ha appena installato)
            if (principale.expanded && chat.mostraGuida)
                chat.controllaClaude()
            if (principale.expanded)
                campo.forceActiveFocus()
        }
    }
}
