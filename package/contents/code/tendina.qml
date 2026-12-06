// Claude Assistente: Claude Desktop "a tendina" sotto l'icona del widget, con una barretta sopra
// (un tasto per fissarla: fissata non si chiude quando clicchi fuori). Script QML di KWin: la
// barretta la disegna KWin, quindi cliccarla non toglie il fuoco a Claude Desktop.
// Lo genera ponte.py (comando "desktop") mettendo al posto di CONF e LOGICA le impostazioni e il
// file della logica (tendina-logica.js), ogni volta in una cartella nuova: KWin tiene in memoria
// i file QML gia' visti e non si accorgerebbe delle modifiche.
// Scorciatoie di KWin (le preme ponte.py con kglobalaccel, invokeShortcut):
//   "ClaudeAssistente Tendina"     apre/chiude
//   "ClaudeAssistente Ripristina"  chiude e rimette a posto (prima di togliere lo script)
import QtQuick
import org.kde.plasma.core as PlasmaCore
import org.kde.kirigami as Kirigami
import org.kde.kwin
import "__LOGICA__" as Logica

Item {
    id: radice

    readonly property var conf: __CONF__
    property bool fissa: !!conf.fisso
    property double clicBarraAlle: 0
    readonly property int altezzaBarra: Math.round(Kirigami.Units.gridUnit * 4 / 3)
    // la barra scende di qualche pixel sopra la finestra: copre il filo scuro e gli angoli tondi
    // in cima a Claude Desktop, cosi' barra e finestra sembrano un pezzo solo
    readonly property int sovrapposizione: 6
    property var tendina: null

    // colori del tema di Claude Desktop (chiaro o scuro, scelto nell'app o preso dal sistema):
    // li legge ponte.py (tema_desktop) e li passa in conf.tema. Il fondo e' quello della parte
    // alta della finestra (#1f1f1f scuro, bianco chiaro). Se ponte non lo sa, seguo Plasma.
    readonly property var tema: conf.tema || ({})
    Kirigami.Theme.colorSet: Kirigami.Theme.Window
    Kirigami.Theme.inherit: false
    readonly property bool scuro: tema.scuro !== undefined ? !!tema.scuro
        : Kirigami.ColorUtils.brightnessForColor(Kirigami.Theme.backgroundColor) === Kirigami.ColorUtils.Dark
    readonly property color coloreFondo: tema.fondo || (scuro ? "#1f1f1f" : "#ffffff")
    readonly property color coloreTesto: scuro ? "#c3c3c3" : "#3d3d3d"
    readonly property color coloreBordo: scuro ? Qt.rgba(1, 1, 1, 0.16) : Qt.rgba(0, 0, 0, 0.16)
    readonly property color coloreSopra: scuro ? Qt.rgba(1, 1, 1, 0.08) : Qt.rgba(0, 0, 0, 0.06)

    // la barretta: una finestra Plasma (come gli avvisi di KWin; una Window semplice KWin non
    // la mostra). Il fondo copre anche il bordo di 8 px che Plasma le mette attorno.
    // niente bordi = niente ombra (l'ombra faceva una riga scura sotto la barra): li tolgo in
    // Component.onCompleted, scritto qui "borders: 0" KWin non lo accetta
    PlasmaCore.Window {
        id: barra
        title: "ClaudeAssistente-barra"
        flags: Qt.X11BypassWindowManagerHint | Qt.FramelessWindowHint
        visible: false
        width: 632
        height: radice.altezzaBarra

        mainItem: Item {
            Rectangle {
                id: fondo
                // un po' piu' grande della finestra in ogni verso: niente righe vuote ai bordi
                x: -barra.leftPadding - 1
                y: -barra.topPadding - 1
                width: barra.width + 2
                height: barra.height + 2
                color: radice.coloreFondo

                // il tasto: puntina + scritta, evidenziato quando e' fissata
                Rectangle {
                    id: tasto
                    anchors.right: parent.right
                    anchors.rightMargin: Kirigami.Units.smallSpacing + 1
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.verticalCenterOffset: -radice.sovrapposizione / 2
                    height: radice.altezzaBarra - 4
                    width: contenuto.implicitWidth + Kirigami.Units.largeSpacing * 2
                    radius: height / 2
                    color: radice.fissa ? Kirigami.Theme.highlightColor
                         : zona.containsMouse ? radice.coloreSopra : "transparent"
                    border.width: radice.fissa ? 0 : 1
                    border.color: radice.coloreBordo

                    Row {
                        id: contenuto
                        anchors.centerIn: parent
                        spacing: Kirigami.Units.smallSpacing
                        Kirigami.Icon {
                            anchors.verticalCenter: parent.verticalCenter
                            width: Kirigami.Units.iconSizes.small - 2
                            height: width
                            source: "window-pin"
                            color: radice.fissa ? Kirigami.Theme.highlightedTextColor : radice.coloreTesto
                            isMask: true
                        }
                        Text {
                            anchors.verticalCenter: parent.verticalCenter
                            text: radice.fissa ? "Fissata" : "Fissa"
                            color: radice.fissa ? Kirigami.Theme.highlightedTextColor : radice.coloreTesto
                            font: Kirigami.Theme.smallFont
                        }
                    }

                    MouseArea {
                        id: zona
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onPressed: radice.clicBarraAlle = Date.now()
                        onClicked: radice.fissa = !radice.fissa
                    }
                }
            }
        }
    }

    ShortcutHandler {
        name: "ClaudeAssistente Tendina"
        text: "Claude Assistente: apri/chiudi Claude Desktop a tendina"
        sequence: ""
        onActivated: if (radice.tendina) radice.tendina.alterna()
    }
    ShortcutHandler {
        name: "ClaudeAssistente Ripristina"
        text: "Claude Assistente: rimetti a posto Claude Desktop"
        sequence: ""
        onActivated: if (radice.tendina) radice.tendina.ripristina()
    }

    Component.onCompleted: {
        try {
            barra.borders = 0
        } catch (e) {
            barra.borders = Qt.TopEdge | Qt.LeftEdge | Qt.RightEdge
        }
        tendina = Logica.crea({
            workspace: Workspace,
            KWin: KWin,
            conf: radice.conf,
            fissa: function () { return radice.fissa },
            dopo: function (ms, fn) {
                const t = Qt.createQmlObject("import QtQuick; Timer {}", radice)
                t.interval = ms
                t.triggered.connect(function () { fn(); t.destroy() })
                t.start()
            },
            barra: {
                altezza: radice.altezzaBarra,
                mostra: function (g) {
                    barra.visible = true
                    barra.x = g.x
                    barra.y = g.y
                    barra.width = g.width
                    barra.height = g.height + radice.sovrapposizione
                },
                nascondi: function () { barra.visible = false },
                eLei: function (w) { return !!w && String(w.caption) === barra.title },
                cliccataDa: function () { return Date.now() - radice.clicBarraAlle }
            }
        })
    }
}
