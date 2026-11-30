import QtQuick
import QtQuick.Layouts
import org.kde.plasma.plasmoid
import org.kde.plasma.components as PlasmaComponents3
import org.kde.kirigami as Kirigami

// Riquadro della dettatura in diretta: volume, testo capito finora, conto alla rovescia
// del silenzio. Lo stato del microfono sta in main.qml (uno solo per tutte e due le schede).
Rectangle {
    id: barra
    property var principale
    property string per   // "codice" | "sito"
    readonly property bool attiva: !!principale && principale.statoMic !== "fermo" && principale.micPer === per
    readonly property bool registra: attiva && principale.statoMic === "registra"
    // secondi che mancano allo stop automatico (quando hai smesso di parlare)
    readonly property real mancano: registra && principale.micParlato
                                    ? Math.max(0, (Plasmoid.configuration.silenzio || 2) - principale.micSilenzio) : -1

    Layout.fillWidth: true
    visible: attiva
    implicitHeight: colonna.implicitHeight + Kirigami.Units.largeSpacing * 2
    radius: Kirigami.Units.cornerRadius * 2
    color: Qt.alpha(Kirigami.Theme.negativeTextColor, 0.10)
    border.color: Qt.alpha(Kirigami.Theme.negativeTextColor, 0.5)

    ColumnLayout {
        id: colonna
        anchors.fill: parent
        anchors.margins: Kirigami.Units.largeSpacing
        RowLayout {
            Layout.fillWidth: true
            Kirigami.Icon {
                source: "audio-input-microphone"
                Layout.preferredWidth: Kirigami.Units.iconSizes.small
                Layout.preferredHeight: Layout.preferredWidth
                color: Kirigami.Theme.negativeTextColor
            }
            PlasmaComponents3.Label {
                font.bold: true
                text: !barra.registra ? i18n("Finisco di trascrivere…")
                    : !barra.principale.micParlato ? i18n("Ti ascolto… parla pure")
                    : barra.principale.micSilenzio < 0.4 ? i18n("Ti ascolto…")
                    : Plasmoid.configuration.inviaDopoVoce ? i18n("Pausa… mando tra %1 s", Math.ceil(barra.mancano))
                    : i18n("Pausa… mi fermo tra %1 s", Math.ceil(barra.mancano))
            }
            // barra del volume: si muove quando parli
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: Kirigami.Units.smallSpacing * 2
                radius: height / 2
                color: Qt.alpha(Kirigami.Theme.textColor, 0.15)
                Rectangle {
                    height: parent.height
                    radius: parent.radius
                    width: parent.width * Math.min(1, (barra.principale ? barra.principale.micLivello : 0) * 1.5)
                    color: Kirigami.Theme.positiveTextColor
                    Behavior on width { NumberAnimation { duration: 120 } }
                }
            }
            // ferma adesso (come il silenzio)
            PlasmaComponents3.ToolButton {
                visible: barra.registra
                icon.name: "dialog-ok-apply"
                onClicked: barra.principale.concludiMic()
                PlasmaComponents3.ToolTip { text: i18n("Ho finito") }
            }
            // butta via quello che ho detto
            PlasmaComponents3.ToolButton {
                visible: barra.registra
                icon.name: "dialog-cancel"
                onClicked: barra.principale.annullaMic()
                PlasmaComponents3.ToolTip { text: i18n("Annulla (Esc)") }
            }
        }
        PlasmaComponents3.Label {
            Layout.fillWidth: true
            wrapMode: Text.Wrap
            readonly property string testo: barra.principale ? barra.principale.micAnteprima : ""
            text: testo || (barra.registra ? i18n("(il testo compare qui mentre parli)") : "")
            opacity: testo ? 1 : 0.6
            font.italic: !testo
        }
    }
}
