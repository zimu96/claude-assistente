import QtQuick
import QtQuick.Layouts
import QtQuick.Controls as QQC2
import QtQuick.Dialogs as Dialogs
import org.kde.kirigami as Kirigami
import org.kde.kcmutils as KCM
import org.kde.plasma.plasma5support as P5Support

KCM.SimpleKCM {
    id: pagina
    property alias cfg_comandoClaude: comando.text
    property alias cfg_cartella: cartella.text
    property string cfg_permessi
    property alias cfg_modello: modello.text
    property alias cfg_larghezza: larghezza.value
    property alias cfg_altezza: altezza.value
    property string cfg_uso
    readonly property string usoScelto: ["codice", "sito"].indexOf(cfg_uso) !== -1 ? cfg_uso : "entrambi"

    readonly property string ponte: decodeURIComponent(Qt.resolvedUrl("../code/ponte.py").toString().replace("file://", ""))
    property var info: ({ claude: "" })
    property int n: 0
    property var claudeInfo: null

    // base64 di una stringa UTF-8 (come in main.qml)
    function b64(t) {
        const utf8 = unescape(encodeURIComponent(t || ""))
        const c = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
        let out = ""
        for (let i = 0; i < utf8.length; i += 3) {
            const a = utf8.charCodeAt(i), b = utf8.charCodeAt(i + 1), d = utf8.charCodeAt(i + 2)
            const v = (a << 16) | ((b || 0) << 8) | (d || 0)
            out += c[(v >> 18) & 63] + c[(v >> 12) & 63]
            out += (i + 1 < utf8.length) ? c[(v >> 6) & 63] : "="
            out += (i + 2 < utf8.length) ? c[v & 63] : "="
        }
        return out
    }
    function controllaClaude() {
        if (!comando)
            return  // pagina non ancora pronta: ci pensa Component.onCompleted
        claudeInfo = null
        esec.connectSource("python3 '" + ponte + "' controlla-claude '" + b64(comando.text) + "' #" + (++n))
    }

    P5Support.DataSource {
        id: esec
        engine: "executable"
        onNewData: function (s, d) {
            disconnectSource(s)
            try {
                const r = JSON.parse(d.stdout)
                if (r.modelli !== undefined)
                    pagina.info = r
                if (r.installato !== undefined)
                    pagina.claudeInfo = r
            } catch (e) {}
        }
    }
    function leggi() { esec.connectSource("python3 '" + ponte + "' modello-stato #" + (++n)) }
    Component.onCompleted: {
        leggi()
        if (usoScelto !== "sito")
            controllaClaude()
    }
    onUsoSceltoChanged: if (usoScelto !== "sito" && !claudeInfo) controllaClaude()

    Kirigami.FormLayout {
        Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: i18n("Cosa usare") }

        QQC2.ButtonGroup { id: gruppoUso }
        QQC2.RadioButton {
            Kirigami.FormData.label: i18n("Schede:")
            QQC2.ButtonGroup.group: gruppoUso
            text: i18n("Claude Code e claude.ai (tutti e due)")
            checked: pagina.usoScelto === "entrambi"
            onToggled: if (checked) pagina.cfg_uso = "entrambi"
        }
        QQC2.RadioButton {
            QQC2.ButtonGroup.group: gruppoUso
            text: i18n("Solo Claude Code (programma sul computer)")
            checked: pagina.usoScelto === "codice"
            onToggled: if (checked) pagina.cfg_uso = "codice"
        }
        QQC2.RadioButton {
            QQC2.ButtonGroup.group: gruppoUso
            text: i18n("Solo claude.ai (il sito, va bene anche col piano gratuito)")
            checked: pagina.usoScelto === "sito"
            onToggled: if (checked) pagina.cfg_uso = "sito"
        }
        QQC2.Label {
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: i18n("Claude Code va installato sul computer, col login fatto, e serve un piano Pro, Max, Team, Enterprise o un account Console. Con il piano gratuito di claude.ai scegli «Solo claude.ai».")
        }

        Kirigami.Separator {
            Kirigami.FormData.isSection: true
            Kirigami.FormData.label: i18n("Claude Code")
            visible: pagina.usoScelto !== "sito"
        }

        ComeInstallare {
            Kirigami.FormData.label: i18n("Stato:")
            Layout.maximumWidth: Kirigami.Units.gridUnit * 24
            visible: pagina.usoScelto !== "sito"
            info: pagina.claudeInfo
            onRiprova: pagina.controllaClaude()
        }

        QQC2.TextField {
            id: comando
            visible: pagina.usoScelto !== "sito"
            onEditingFinished: pagina.controllaClaude()
            Kirigami.FormData.label: i18n("Comando claude:")
            Layout.minimumWidth: Kirigami.Units.gridUnit * 16
            placeholderText: i18n("automatico: %1", pagina.info.claude || "claude")
        }
        QQC2.Label {
            visible: pagina.usoScelto !== "sito"
            Layout.maximumWidth: Kirigami.Units.gridUnit * 22
            wrapMode: Text.Wrap
            font: Kirigami.Theme.smallFont
            opacity: 0.7
            text: i18n("Se usi uno script tuo per avviare Claude (es. ~/.local/bin/claude con la sua cartella e le sue impostazioni) viene usato quello, con il login che hai già.")
        }

        RowLayout {
            Kirigami.FormData.label: i18n("Cartella di lavoro:")
            visible: pagina.usoScelto !== "sito"
            QQC2.TextField {
                id: cartella
                Layout.minimumWidth: Kirigami.Units.gridUnit * 14
                placeholderText: i18n("vuoto = quella del comando, o la Home")
            }
            QQC2.Button {
                icon.name: "folder-open"
                onClicked: sceltaCartella.open()
            }
            Dialogs.FolderDialog {
                id: sceltaCartella
                onAccepted: cartella.text = decodeURIComponent(selectedFolder.toString().replace("file://", ""))
            }
        }

        QQC2.ComboBox {
            id: permessi
            visible: pagina.usoScelto !== "sito"
            Kirigami.FormData.label: i18n("Permessi:")
            textRole: "testo"
            valueRole: "valore"
            model: [
                { testo: i18n("Normali (chiede = nega)"), valore: "default" },
                { testo: i18n("Può modificare file"), valore: "acceptEdits" },
                { testo: i18n("Solo pianificazione"), valore: "plan" },
                { testo: i18n("Tutto permesso (attenzione)"), valore: "bypassPermissions" }
            ]
            Component.onCompleted: currentIndex = Math.max(0, indexOfValue(pagina.cfg_permessi))
            onActivated: pagina.cfg_permessi = currentValue
        }

        QQC2.TextField {
            id: modello
            visible: pagina.usoScelto !== "sito"
            Kirigami.FormData.label: i18n("Modello:")
            placeholderText: i18n("vuoto = predefinito (es. opus, sonnet)")
        }

        Kirigami.Separator { Kirigami.FormData.isSection: true; Kirigami.FormData.label: i18n("Finestra") }

        QQC2.SpinBox { id: larghezza; Kirigami.FormData.label: i18n("Larghezza:"); from: 300; to: 1600; stepSize: 20 }
        QQC2.SpinBox { id: altezza; Kirigami.FormData.label: i18n("Altezza:"); from: 300; to: 1400; stepSize: 20 }
        QQC2.Label {
            text: i18n("Scorciatoie da tastiera e microfono: pagina \"Scorciatoie e microfono\" qui a sinistra.")
            font: Kirigami.Theme.smallFont
            opacity: 0.7
        }
    }
}
