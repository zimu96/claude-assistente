# Claude Assistente — widget per KDE Plasma 6

Parla con Claude dal pannello di KDE Plasma 6, come Siri o Copilot: **Claude Code** (il programma sul
computer, col tuo login) e **claude.ai** (il sito) nello stesso popup, con la dettatura vocale.

> Widget **non ufficiale**, fatto da un utente: non è collegato ad Anthropic.
> *Unofficial widget, not affiliated with Anthropic.* — [English below](#english)

L'icona nel pannello (la stella arancione): un clic e si apre il popup.

![Icona nel pannello](screenshot/pannello.png)

Il popup: a sinistra la scheda **Claude Code**, a destra la scheda **claude.ai**.

<p>
  <img src="screenshot/popup-claude-code.png" alt="Scheda Claude Code" width="49%">
  <img src="screenshot/popup-claude-ai.png" alt="Scheda claude.ai" width="49%">
</p>

![Impostazioni: generale](screenshot/impostazioni-generale.png)

## Cosa fa

Nelle impostazioni scegli cosa usare:
- **Tutti e due** (Claude Code e claude.ai, con le schede)
- **Solo Claude Code**: il programma sul computer (serve un piano Pro, Max, Team, Enterprise o un account Console)
- **Solo claude.ai**: il sito, va bene anche col **piano gratuito**
- **Claude Desktop**: l'app di Anthropic, se è installata (vedi sotto)

Le schede:
- **Claude Code**: chat a fumetti che usa il tuo `claude` già loggato. La conversazione resta salvata e
  riprende da dove eri, anche se chiudi il popup o hai più schermi. Se Claude Code non è installato o manca
  il login, il widget te lo dice e ti dà il comando giusto per la tua distribuzione.
- **claude.ai**: il sito dentro il popup del widget (niente finestre esterne), col suo login, e riprende
  l'ultima chat. Quando chiudi il popup, dopo 30 secondi la pagina viene messa a riposo e si ricarica da
  sola quando lo riapri: così non pesa su Plasma.

Il microfono:
- dettatura locale con [whisper.cpp](https://github.com/ggerganov/whisper.cpp), in tutte e due le schede;
  il testo compare mentre parli;
- si ferma da solo quando smetti di parlare (secondi di silenzio a scelta, 2 di base) e poi, a scelta,
  **manda subito** il messaggio oppure **scrive il testo e aspetta** che lo mandi tu;
- su claude.ai il testo dettato viene scritto nella casella della chat del sito;
- se non parli per 15 secondi si spegne da solo;
- il modello vocale si scarica dalle impostazioni.

Le scorciatoie da tastiera (impostazioni → «Scorciatoie e microfono»):
- **Apri**: apre il popup sull'ultima scheda usata;
- **Apri claude.ai** e **Apri Claude Code**: aprono direttamente quella scheda (se il popup è aperto
  sull'altra, cambiano scheda). Premendo di nuovo la stessa scorciatoia il popup si chiude;
- il microfono può partire da solo: solo quando apri con la scorciatoia, sempre, o mai;
- le scorciatoie compaiono anche in Impostazioni di sistema → Scorciatoie → «Claude Assistente».

E poi la **puntina** per tenere il popup aperto.

**Claude Desktop** (dalla 1.1.3, la scelta compare solo se l'app è installata): su Wayland la finestra di
un altro programma non si può mettere dentro un widget, quindi il clic sull'icona (o la scorciatoia «Apri»)
porta la **finestra vera** di Claude Desktop subito sotto l'icona, senza bordo e sopra le altre, come una
tendina, con una barretta sopra (dello stesso colore della finestra, chiara o scura come il tema scelto in
Claude Desktop) e il tasto **Fissa**: fissata resta lì anche mentre lavori con un altro programma. Quando
la chiudi (altro clic sull'icona, o clic fuori se non è fissata) torna com'era prima: stessa posizione,
stessa misura, massimizzata se lo era. Se Claude Desktop è chiuso o nella barra di sistema, lo apre. Lo fa
con un piccolo script di KWin che il widget carica da solo; nelle impostazioni la misura della tendina
(Claude Desktop non scende sotto 632 × 442).

![Claude Desktop a tendina sotto l'icona, fissata](screenshot/claude-desktop-tendina.png)

![Scorciatoie e microfono](screenshot/scorciatoie-e-microfono.png)

## Requisiti
- KDE Plasma 6 e Python 3
- Per la scheda claude.ai: Qt WebEngine (pacchetto `qt6-webengine`)
- Per la scheda Claude Code: [Claude Code](https://code.claude.com/docs/en/setup) installato e con il login fatto.
  - Installazione (serve `curl`): `curl -fsSL https://claude.ai/install.sh | bash`
  - Login: `~/.local/bin/claude auth login` (si apre il browser)
  - Il piano gratuito di claude.ai non comprende Claude Code: in quel caso usa «Solo claude.ai».
- Per la voce: `whisper-cli` (pacchetto `whisper-cpp`) e PipeWire (`pw-record`) o ALSA (`arecord`)
- Per le scorciatoie «Apri claude.ai / Apri Claude Code»: `busctl` (systemd) oppure `gdbus` (glib2)
- Per la scelta «Claude Desktop»: Claude Desktop per Linux installato, KWin (Plasma su Wayland) e `busctl`

## Installazione

**Dal negozio di KDE:** tasto destro sul pannello → *Aggiungi oggetti* → *Scarica nuovi oggetti* →
*Scarica nuovi oggetti Plasma* → cerca «Claude Assistente».

**Dal file:** scarica `claude-assistente-<versione>.plasmoid` dalle
[Release](https://github.com/zimu96/claude-assistente/releases), poi tasto destro sul pannello →
*Aggiungi oggetti* → *Scarica nuovi oggetti* → *Installa oggetto da file locale*.

**Dal codice:**
```sh
git clone https://github.com/zimu96/claude-assistente.git
cd claude-assistente
./installa.sh        # installa/aggiorna e riavvia plasmashell
./crea-zip.sh        # crea dist/claude-assistente-<versione>.plasmoid
```

## Dove salva i dati
`~/.local/share/claude-assistente/` (conversazione, modelli vocali, profilo del browser).
Se trova già dei modelli Whisper (per esempio quelli di VocalWisper), usa quelli.

![Informazioni](screenshot/informazioni-1.1.3.png)

## Problemi e idee
Apri una segnalazione nelle [Issues](https://github.com/zimu96/claude-assistente/issues).

---

## English

A KDE Plasma 6 panel widget to talk to Claude: **Claude Code** (the CLI on your computer, with your own
login) and **claude.ai** (the website) in one popup, with tabs. The interface is in Italian.

- Voice dictation with whisper.cpp: it stops by itself when you stop talking, then sends the message
  or waits for you to send it.
- Keyboard shortcuts: open the popup, open claude.ai directly, open Claude Code directly.
- Choose "Only claude.ai" if you are on the free plan (Claude Code needs a paid plan or a Console account).
- If the Claude Desktop app is installed, you can choose it instead: a click on the icon brings the real
  Claude Desktop window right under the icon, like a drop-down, with a slim bar on top (same color as the window, light or dark like Claude Desktop's theme) and a "pin" button
  to keep it open while you work in another app; when you close it, it goes back as it was (a small KWin
  script does this; real embedding of another app's window is not possible on Wayland).

Requirements: Plasma 6, Python 3, `qt6-webengine`; `whisper-cpp` and PipeWire/ALSA for voice;
Claude Code installed and logged in for the CLI tab.

Install from *Add Widgets → Get New Widgets* (search "Claude Assistente"), or from the `.plasmoid` file in
[Releases](https://github.com/zimu96/claude-assistente/releases).

Unofficial project, not affiliated with or endorsed by Anthropic. "Claude" is a trademark of Anthropic.

## Licenza / License
[GPL-3.0-or-later](LICENSE) — © 2026 Zimu96, scritto insieme a Claude Code.
