#!/bin/sh
# Installa/aggiorna il widget "Claude Assistente" e ricarica Plasma
set -e
cd "$(dirname "$0")"
ID=org.zimu96.claudeassistente
if kpackagetool6 -t Plasma/Applet -s "$ID" >/dev/null 2>&1; then
    kpackagetool6 -t Plasma/Applet -u package
else
    kpackagetool6 -t Plasma/Applet -i package
fi
# Plasma tiene in cache i QML: riavvio la shell per vedere le modifiche
systemctl --user restart plasma-plasmashell.service 2>/dev/null || (kquitapp6 plasmashell; kstart plasmashell) >/dev/null 2>&1 &
echo "Installato. Tasto destro sul pannello > Modifica > Aggiungi oggetti > 'Claude Assistente'"
