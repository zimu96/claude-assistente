import QtQuick
import org.kde.plasma.configuration

ConfigModel {
    ConfigCategory {
        name: i18n("Generale")
        icon: "configure"
        source: "ConfigGenerale.qml"
    }
    ConfigCategory {
        name: i18n("Scorciatoie e microfono")
        icon: "audio-input-microphone"
        source: "ConfigVoce.qml"
    }
}
