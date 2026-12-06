#!/usr/bin/env python3
"""Ponte tra il widget Plasma "Claude Assistente" e Claude Code CLI / Whisper.

Lo stato (conversazione, sessione, ultimo URL del sito) sta in un file unico,
cosi' tutti i widget (anche su schermi diversi) vedono la stessa conversazione
e niente si perde se il popup si chiude.

Comandi (stampano sempre JSON su stdout):
  storia                         -> stato completo
  invia <b64 testo> <b64 cartella> <permessi> <modello>
                                 -> manda un messaggio a Claude Code (avvia in background)
  ferma                          -> interrompe la risposta in corso
  nuova                          -> nuova conversazione
  sito <b64 url>                 -> salva l'ultimo URL di claude.ai
  mic-inizio <lingua> <b64 modello> <secondi di silenzio>
                                 -> inizia a registrare; si ferma da solo quando smetti di parlare
  mic-stato                      -> volume, testo in diretta, se hai parlato, da quanto c'e' silenzio
  mic-fine                       -> ferma (se serve) e aspetta la trascrizione finale
  mic-annulla                    -> ferma senza trascrivere
  modello-stato / modello-scarica
  controlla-claude <b64 comando> -> Claude Code installato? login? comando per installarlo
  scorciatoie <tasto sito> <tasto codice>
                                 -> registra in KDE le scorciatoie "apri claude.ai" e "apri Claude Code"
  apri <tutti|sito|codice>       -> lo lancia KDE quando premi la scorciatoia: avvisa il widget
  aspetta <istanza> <principale> -> il widget resta in attesa delle scorciatoie (esce quando arriva)
  controlla-desktop              -> Claude Desktop e' installato?
  desktop alterna <x> <y> <larghezza> <altezza> <fisso 0|1>
                                 -> apre/chiude Claude Desktop a tendina sotto l'icona (script di KWin)
  desktop spegni                 -> rimette a posto la finestra e toglie lo script da KWin
"""
import base64
import fcntl
import json
import os
import select
import shutil
import signal
import subprocess
import sys
import time
import urllib.request

DATI = os.path.join(os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share")), "claude-assistente")
STATO = os.path.join(DATI, "stato.json")
BLOCCO = os.path.join(DATI, "stato.lock")
PID_CLAUDE = os.path.join(DATI, "claude.pid")
PID_MIC = os.path.join(DATI, "mic.pid")
WAV = os.path.join(DATI, "voce.wav")
MODELLO = os.path.join(DATI, "ggml-small.bin")
PROGRESSO = os.path.join(DATI, "scarica.json")
PID_SCARICA = os.path.join(DATI, "scarica.pid")
SCARICABILI = {"small": 488, "base": 148, "large-v3-turbo": 1624, "medium": 1533, "tiny": 78}
PROFILO_WEB = os.path.join(DATI, "browser")
CARTELLE_MODELLI = [
    os.path.expanduser("~/.local/share/vocalwisper/models/whispercpp"),  # VocalWisper
    DATI,
    "/usr/share/whisper.cpp/models", "/usr/share/whisper-cpp/models",
]
ORDINE_MODELLI = ["small", "base", "large-v3-turbo", "medium", "large-v3", "tiny"]
PROFILI_BROWSER = {  # cartella del profilo normale di ogni browser
    "brave": "~/.config/BraveSoftware/Brave-Browser", "brave-browser": "~/.config/BraveSoftware/Brave-Browser",
    "google-chrome-stable": "~/.config/google-chrome", "google-chrome": "~/.config/google-chrome",
    "chromium": "~/.config/chromium", "chromium-browser": "~/.config/chromium",
    "microsoft-edge-stable": "~/.config/microsoft-edge", "vivaldi-stable": "~/.config/vivaldi",
}
BROWSER = ["brave", "brave-browser", "google-chrome-stable", "google-chrome", "chromium",
           "chromium-browser", "microsoft-edge-stable", "vivaldi-stable"]
URL_MODELLI = "https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-{}.bin"
MAX_MESSAGGI = 400

os.makedirs(DATI, exist_ok=True)


def esci(obj):
    print(json.dumps(obj, ensure_ascii=False))
    sys.exit(0)


def b64(s):
    if not s:
        return ""
    try:
        return base64.b64decode(s.encode() + b"=" * (-len(s) % 4)).decode("utf-8", "replace")
    except Exception:
        return ""


class Stato:
    """Legge/scrive lo stato con un lock, per evitare scritture concorrenti."""

    def __enter__(self):
        self.f = open(BLOCCO, "w")
        fcntl.flock(self.f, fcntl.LOCK_EX)
        try:
            with open(STATO, encoding="utf-8") as g:
                self.d = json.load(g)
        except Exception:
            self.d = {}
        self.d.setdefault("sessione", "")
        self.d.setdefault("messaggi", [])
        self.d.setdefault("inCorso", False)
        self.d.setdefault("ultimoUrl", "")
        return self.d

    def __exit__(self, *a):
        self.d["messaggi"] = self.d["messaggi"][-MAX_MESSAGGI:]
        tmp = STATO + ".tmp"
        with open(tmp, "w", encoding="utf-8") as g:
            json.dump(self.d, g, ensure_ascii=False)
        os.replace(tmp, STATO)
        fcntl.flock(self.f, fcntl.LOCK_UN)
        self.f.close()


def pid_vivo(path):
    try:
        pid = int(open(path).read().strip())
        os.kill(pid, 0)
        return pid
    except Exception:
        return 0


def leggi_stato():
    with Stato() as d:
        # Se il processo e' morto (es. riavvio) togli il "sta scrivendo"
        if d["inCorso"] and not pid_vivo(PID_CLAUDE):
            d["inCorso"] = False
            if d["messaggi"] and d["messaggi"][-1].get("parziale"):
                d["messaggi"][-1]["parziale"] = False
        d["micAttivo"] = bool(pid_vivo(PID_MIC))
        d["modelloVoce"] = bool(scegli_modello())
        return dict(d)


def descrivi_strumento(nome, inp):
    det = ""
    for k in ("command", "file_path", "pattern", "url", "query", "description", "path"):
        if isinstance(inp, dict) and inp.get(k):
            det = str(inp[k])
            break
    det = det.replace("\n", " ")
    if len(det) > 90:
        det = det[:87] + "..."
    return f"{nome}: {det}" if det else nome


# ---------------------------------------------------------------- Claude Code

def invia(testo, cartella, permessi, modello, comando=""):
    testo = testo.strip()
    if not testo:
        esci({"ok": False, "errore": "Messaggio vuoto"})
    with Stato() as d:
        if d["inCorso"] and pid_vivo(PID_CLAUDE):
            esci({"ok": False, "errore": "Claude sta gia' rispondendo"})
        ora = time.time()
        d["messaggi"].append({"ruolo": "utente", "testo": testo, "ora": ora})
        d["messaggi"].append({"ruolo": "claude", "testo": "", "strumenti": [], "parziale": True, "ora": ora})
        d["inCorso"] = True
        sessione = d["sessione"]

    # Lancia il lavoro vero in un processo staccato: il widget non resta bloccato
    # e la risposta arriva anche se il popup viene chiuso.
    args = [sys.executable, os.path.abspath(__file__), "_lavora",
            base64.b64encode(testo.encode()).decode(), cartella or "",
            permessi or "default", modello or "", sessione, comando or ""]
    p = subprocess.Popen(args, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    open(PID_CLAUDE, "w").write(str(p.pid))
    esci({"ok": True})


def trova_claude(scelto=""):
    """Il comando con cui l'utente lancia di solito Claude Code.
    Il pannello non ha ~/.local/bin nel PATH, quindi lo cerco a mano: cosi'
    si usano anche eventuali wrapper personali messi in ~/.local/bin."""
    if scelto:
        return os.path.expanduser(scelto)
    for c in (os.path.expanduser("~/.local/bin/claude"), os.path.expanduser("~/bin/claude"),
              shutil.which("claude"), os.path.expanduser("~/.claude/local/claude"), "/usr/bin/claude"):
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return c
    return "claude"


GUIDA_INSTALLA = "https://code.claude.com/docs/en/setup"
INSTALLA_CLAUDE = "curl -fsSL https://claude.ai/install.sh | bash"


def distro():
    """Legge /etc/os-release (ID, ID_LIKE, PRETTY_NAME)."""
    info = {}
    try:
        with open("/etc/os-release") as f:
            for riga in f:
                k, _, v = riga.strip().partition("=")
                info[k] = v.strip().strip('"')
    except OSError:
        pass
    return info


def comando_installa(info):
    """Il comando da incollare nel terminale per installare Claude Code su questa distro:
    l'installatore ufficiale (va su tutte) + curl col gestore pacchetti giusto."""
    ids = (info.get("ID", "") + " " + info.get("ID_LIKE", "")).lower().split()
    if any(i in ids for i in ("debian", "ubuntu", "linuxmint", "pop", "elementary", "zorin")):
        prima = "sudo apt install -y curl"
    elif any(i in ids for i in ("fedora", "rhel", "centos", "rocky", "almalinux", "nobara")):
        prima = "sudo dnf install -y curl"
    elif any(i in ids for i in ("arch", "cachyos", "manjaro", "endeavouros", "garuda")):
        prima = "sudo pacman -S --needed curl"
    elif any(i == "suse" or i.startswith("opensuse") for i in ids):
        prima = "sudo zypper install -y curl"
    elif "alpine" in ids:
        prima = "sudo apk add bash curl"
    else:
        prima = ""
    return f"{prima} && {INSTALLA_CLAUDE}" if prima else INSTALLA_CLAUDE


def controlla_claude(scelto=""):
    """Claude Code c'e'? Ha il login? E come si installa su questa distro."""
    info = distro()
    r = {"ok": True, "distro": info.get("PRETTY_NAME") or info.get("NAME") or "Linux",
         "comandoInstalla": comando_installa(info), "guida": GUIDA_INSTALLA,
         "installato": False, "login": None, "piano": "", "versione": "", "percorso": ""}
    claude = trova_claude(scelto)
    percorso = claude if os.path.isabs(claude) else (shutil.which(claude) or "")
    r["percorso"] = percorso
    if not (percorso and os.path.isfile(percorso) and os.access(percorso, os.X_OK)):
        esci(r)
    r["installato"] = True
    try:
        p = subprocess.run([percorso, "--version"], capture_output=True, text=True, timeout=20)
        r["versione"] = (p.stdout.strip().splitlines() or [""])[0]
    except Exception:  # noqa
        pass
    try:
        # risponde in JSON: {"loggedIn": true, "subscriptionType": "pro", ...}
        p = subprocess.run([percorso, "auth", "status"], capture_output=True, text=True, timeout=20)
        j = json.loads(p.stdout[p.stdout.index("{"):])
        r["login"] = bool(j.get("loggedIn"))
        r["piano"] = j.get("subscriptionType") or j.get("planTier") or ""
    except Exception:  # noqa  versione vecchia o risposta diversa: non so, non blocco
        pass
    esci(r)


def lavora(testo_b64, cartella, permessi, modello, sessione, comando=""):
    testo = b64(testo_b64)
    claude = trova_claude(comando)
    cmd = [claude, "-p", "--output-format", "stream-json", "--verbose"]
    if sessione:
        cmd += ["--resume", sessione]
    if permessi and permessi != "default":
        cmd += ["--permission-mode", permessi]
    if modello:
        cmd += ["--model", modello]
    if not cartella or not os.path.isdir(cartella):
        cartella = os.path.expanduser("~")

    testi, strumenti, errore, nuova_sessione = [], [], "", ""
    ultimo_salvataggio = 0.0

    def salva(finale=False):
        with Stato() as d:
            if d["messaggi"] and d["messaggi"][-1]["ruolo"] == "claude":
                m = d["messaggi"][-1]
                m["testo"] = "\n\n".join(t for t in testi if t.strip()) or (f"⚠️ {errore}" if errore else m["testo"])
                m["strumenti"] = strumenti[-30:]
                m["parziale"] = not finale
                if finale and errore and testi:
                    m["testo"] += f"\n\n⚠️ {errore}"
            if nuova_sessione:
                d["sessione"] = nuova_sessione
            if finale:
                d["inCorso"] = False

    try:
        # il messaggio passa da stdin: un testo che inizia con "-" non diventa un'opzione
        proc = subprocess.Popen(cmd, cwd=cartella, stdin=subprocess.PIPE,
                                stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True,
                                start_new_session=True)
        proc.stdin.write(testo)
        proc.stdin.close()
        open(PID_CLAUDE + ".figlio", "w").write(str(proc.pid))
        for riga in proc.stdout:
            try:
                ev = json.loads(riga)
            except Exception:
                continue
            t = ev.get("type")
            if ev.get("session_id"):
                nuova_sessione = ev["session_id"]
            if t == "assistant":
                for blocco in ev.get("message", {}).get("content", []):
                    if blocco.get("type") == "text":
                        testi.append(blocco.get("text", ""))
                    elif blocco.get("type") == "tool_use":
                        strumenti.append(descrivi_strumento(blocco.get("name", "?"), blocco.get("input")))
            elif t == "result":
                if ev.get("is_error") or ev.get("subtype") not in (None, "success"):
                    errore = ev.get("result") or ev.get("subtype") or "errore"
                elif not testi and ev.get("result"):
                    testi.append(ev["result"])
            if time.time() - ultimo_salvataggio > 0.4:
                salva()
                ultimo_salvataggio = time.time()
        proc.wait()
        if proc.returncode not in (0, None) and not testi and not errore:
            err = (proc.stderr.read() or "").strip()
            errore = err[-500:] or f"claude e' uscito con codice {proc.returncode}"
            if sessione and "session" in err.lower():
                # sessione sparita: ricomincia da capo la prossima volta
                nuova_sessione = ""
                with Stato() as d:
                    d["sessione"] = ""
    except FileNotFoundError:
        errore = "Comando 'claude' non trovato. Installa Claude Code e fai il login nel terminale."
    except Exception as e:  # noqa
        errore = str(e)
    salva(finale=True)
    for f in (PID_CLAUDE, PID_CLAUDE + ".figlio"):
        try:
            os.remove(f)
        except OSError:
            pass


def ferma():
    for f in (PID_CLAUDE + ".figlio", PID_CLAUDE):
        pid = pid_vivo(f)
        if pid:
            try:
                os.killpg(pid, signal.SIGTERM)
            except Exception:
                try:
                    os.kill(pid, signal.SIGTERM)
                except Exception:
                    pass
    with Stato() as d:
        d["inCorso"] = False
        if d["messaggi"] and d["messaggi"][-1].get("parziale"):
            m = d["messaggi"][-1]
            m["parziale"] = False
            m["testo"] = (m["testo"] + "\n\n⏹ *Interrotto*").strip()
    esci({"ok": True})


def nuova():
    ferma_silenzioso()
    with Stato() as d:
        d["sessione"] = ""
        d["messaggi"] = []
        d["inCorso"] = False
    esci({"ok": True})


def ferma_silenzioso():
    for f in (PID_CLAUDE + ".figlio", PID_CLAUDE):
        pid = pid_vivo(f)
        if pid:
            try:
                os.killpg(pid, signal.SIGTERM)
            except Exception:
                pass


# ---------------------------------------------------------------- Microfono

MIC_STATO = os.path.join(DATI, "mic.json")
SEGMENTO = 25  # secondi: oltre, il pezzo gia' detto viene fissato e si riparte
ATTESA_VOCE = 15  # secondi: se in questo tempo non parli, il microfono si spegne da solo
# frasi che Whisper "sente" nel silenzio (sottotitoli dei video con cui e' stato addestrato)
ALLUCINAZIONI = ("sottotitoli a cura di qtss", "sottotitoli creati dalla comunità amara.org",
                 "sottotitoli e revisione a cura di qtss", "sottotitoli a cura della redazione")


def scrivi_mic(d):
    import threading
    tmp = f"{MIC_STATO}.{os.getpid()}.{threading.get_ident()}.tmp"
    with open(tmp, "w") as f:
        json.dump(d, f, ensure_ascii=False)
    os.replace(tmp, MIC_STATO)


class Silenzio:
    """Capisce quando hai parlato e quando hai smesso, guardando il volume ogni 0,1 s.
    - La voce "pulsa" (sillabe), il rumore di fondo (ventola, frigo) e' piatto:
      conta come voce solo un suono piu' forte del fondo E che varia.
    - Il rumore di fondo si misura da solo, solo nei momenti senza voce (10° percentile),
      cosi' va bene sia con la cuffia sia col microfono lontano in una stanza rumorosa,
      anche se cominci a parlare subito."""

    def __init__(self, silenzio_max=2.0, attesa_voce=ATTESA_VOCE):
        import collections
        self.silenzio_max = silenzio_max
        self.attesa_voce = attesa_voce
        self.fondo = collections.deque(maxlen=100)   # volumi senza voce (ultimi ~10 s)
        self.recenti = collections.deque(maxlen=8)   # ultimi 0,8 s
        self.di_fila = 0
        self.pezzi_voce = 0
        self.ultima_voce = None
        self.inizio = None
        self.parlato = False
        self.silenzio = 0.0

    def soglia(self):
        if len(self.fondo) < 5:
            rumore = 0.003  # all'inizio non so ancora quanto rumore c'e'
        else:
            rumore = sorted(self.fondo)[len(self.fondo) // 10]
        return max(0.006, rumore * 2.5)

    def varia(self):
        if len(self.recenti) < 4:
            return False
        media = sum(self.recenti) / len(self.recenti)
        if media <= 0:
            return False
        scarto = (sum((x - media) ** 2 for x in self.recenti) / len(self.recenti)) ** 0.5
        return scarto / media > 0.2

    def aggiungi(self, rms, ora):
        """Ritorna 'fine' (hai finito di parlare), 'nessuna' (non hai mai parlato) o None."""
        if self.inizio is None:
            self.inizio = ora
        self.recenti.append(rms)
        voce = rms > self.soglia() and self.varia()
        if not voce and len(self.recenti) >= 4:
            self.fondo.append(rms)
        self.di_fila = self.di_fila + 1 if voce else 0
        if self.di_fila >= 2:  # almeno 0,2 s di voce: un colpo o un clic non conta
            self.ultima_voce = ora
            self.pezzi_voce += 1
            if self.pezzi_voce >= 4:
                self.parlato = True
        if self.parlato:
            self.silenzio = ora - self.ultima_voce
            if self.silenzio_max > 0 and self.silenzio >= self.silenzio_max:
                return "fine"
        elif ora - self.inizio >= self.attesa_voce:
            return "nessuna"
        return None


def leggi_mic():
    try:
        return json.load(open(MIC_STATO))
    except Exception:
        return {}


def mic_inizio(lingua="it", scelto="", silenzio="2"):
    vecchio = pid_vivo(PID_MIC)
    if vecchio:
        # una registrazione precedente sta ancora chiudendo: la annullo e riparto pulito
        try:
            os.kill(vecchio, signal.SIGTERM)
        except OSError:
            pass
        for _ in range(30):
            if not pid_vivo(PID_MIC):
                break
            time.sleep(0.05)
    if not shutil.which("pw-record") and not shutil.which("arecord"):
        esci({"ok": False, "errore": "Serve pw-record (pipewire) o arecord"})
    if not scegli_modello(scelto):
        esci({"ok": False, "errore": "Manca il modello vocale: scaricalo dalle impostazioni del widget"})
    if not shutil.which("whisper-cli"):
        esci({"ok": False, "errore": "Manca whisper-cli (pacchetto whisper-cpp)"})
    try:
        silenzio = min(10.0, max(0.0, float(silenzio)))
    except ValueError:
        silenzio = 2.0
    sessione = str(int(time.time() * 1000))
    scrivi_mic({"stato": "ascolto", "sessione": sessione, "livello": 0, "testo": "", "parlato": False, "silenzio": 0})
    p = subprocess.Popen([sys.executable, os.path.abspath(__file__), "_ascolta", lingua or "it", scelto or "",
                          str(silenzio), sessione],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    open(PID_MIC, "w").write(str(p.pid))
    esci({"ok": True, "sessione": sessione})


def trascrivi(pcm, lingua, modello, fili):
    """Trascrive audio PCM 16 kHz mono s16 con whisper-cli."""
    import tempfile
    import wave
    if len(pcm) < 16000 * 2 * 0.4:  # meno di 0,4 s
        return ""
    with tempfile.NamedTemporaryFile(suffix=".wav", dir=DATI, delete=False) as t:
        nome = t.name
    try:
        with wave.open(nome, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(16000)
            w.writeframes(bytes(pcm))
        r = subprocess.run(["whisper-cli", "-m", modello, "-l", lingua, "-nt", "-np", "-t", str(fili), "-f", nome],
                           capture_output=True, text=True)
        testo = " ".join(r.stdout.split()).strip()
        for rumore in ("[BLANK_AUDIO]", "[ Silence ]", "(musica)", "[Musica]", "[MUSICA]", "(Musica)"):
            testo = testo.replace(rumore, "")
        testo = testo.strip()
        if testo.lower().strip(" .!") in ALLUCINAZIONI:
            return ""
        return testo
    finally:
        try:
            os.remove(nome)
        except OSError:
            pass


def ascolta(lingua, scelto, silenzio_max=2.0, sessione=""):
    """Registra e trascrive mentre l'utente parla (dettatura in diretta).
    Si ferma da solo dopo `silenzio_max` secondi di silenzio (dopo che hai parlato);
    se non parli per ATTESA_VOCE secondi si spegne senza trascrivere.
    SIGINT = fine (trascrizione finale), SIGTERM = annulla."""
    import array
    import math
    import threading
    modello = scegli_modello(scelto)
    # anteprima veloce col modello "base" (se c'e'), testo finale col modello scelto
    veloce = modelli_vocali().get("base") if os.path.getsize(modello) > 200_000_000 else None
    veloce = veloce or modello
    fili = max(2, (os.cpu_count() or 4) // 2)
    if shutil.which("pw-record"):
        cmd = ["pw-record", "--raw", "--rate", "16000", "--channels", "1", "--format", "s16", "-"]
    else:
        cmd = ["arecord", "-q", "-t", "raw", "-f", "S16_LE", "-r", "16000", "-c", "1", "-"]
    rec = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL)

    audio = bytearray()
    blocco = threading.Lock()
    stato = {"fine": False, "annulla": False, "come": "", "livello": 0.0, "fissato": "", "anteprima": "", "inizio": 0}
    vad = Silenzio(silenzio_max)

    def ferma(sig, _):
        if not stato["fine"]:
            stato["come"] = "annullato" if sig == signal.SIGTERM else "a mano"
        stato["fine"] = True
        stato["annulla"] = stato["annulla"] or sig == signal.SIGTERM
    signal.signal(signal.SIGINT, ferma)
    signal.signal(signal.SIGTERM, ferma)

    def testo_ora():
        return " ".join(x for x in (stato["fissato"], stato["anteprima"]) if x).strip()

    def scrivi_ascolto():
        scrivi_mic({"stato": "ascolto", "sessione": sessione, "livello": round(stato["livello"], 3),
                    "testo": testo_ora(), "parlato": vad.parlato, "silenzio": round(vad.silenzio, 2)})

    def leggi():
        # gira a parte: il volume e il silenzio si aggiornano anche mentre Whisper lavora
        ultimo_scritto = 0.0
        while not stato["fine"]:
            dati = rec.stdout.read(3200)  # 0,1 s
            if not dati:
                break
            with blocco:
                audio.extend(dati)
            campioni = array.array("h", dati[: len(dati) // 2 * 2])
            if not campioni:
                continue
            rms = math.sqrt(sum(c * c for c in campioni) / len(campioni)) / 32768
            stato["livello"] = min(1.0, rms * 6)
            ora = time.time()
            esito = vad.aggiungi(rms, ora)
            if esito == "fine" and not stato["fine"]:
                stato["come"] = "silenzio"
                stato["fine"] = True
            elif esito == "nessuna" and not stato["fine"]:
                stato["come"] = "nessuna"
                stato["annulla"] = True
                stato["fine"] = True
            if not stato["fine"] and ora - ultimo_scritto > 0.15:
                scrivi_ascolto()
                ultimo_scritto = ora
    t = threading.Thread(target=leggi, daemon=True)
    t.start()

    ultima_trascr, lung_trascr = 0.0, 0
    while not stato["fine"]:
        time.sleep(0.1)
        with blocco:
            lung = len(audio)
        if time.time() - ultima_trascr > 1.2 and lung - lung_trascr > 16000:  # almeno 0,5 s nuovi
            with blocco:
                pezzo = bytes(audio[stato["inizio"]:])
            seg = SEGMENTO * 16000 * 2
            if len(pezzo) > seg:
                # il pezzo e' lungo: lo fisso e riparto da li'
                stato["fissato"] = (stato["fissato"] + " " + trascrivi(pezzo[:seg], lingua, modello, fili)).strip()
                stato["inizio"] += seg
                pezzo = pezzo[seg:]
            stato["anteprima"] = trascrivi(pezzo, lingua, veloce, fili)
            ultima_trascr, lung_trascr = time.time(), lung

    rec.terminate()
    try:
        rec.wait(timeout=2)
    except Exception:
        rec.kill()
    t.join(timeout=2)
    base = {"sessione": sessione, "livello": 0, "come": stato["come"], "parlato": vad.parlato}
    if stato["annulla"]:
        scrivi_mic({**base, "stato": "nessuna" if stato["come"] == "nessuna" else "annullato", "testo": ""})
    else:
        scrivi_mic({**base, "stato": "finale", "testo": testo_ora()})
        with blocco:
            pezzo = bytes(audio[stato["inizio"]:])
        fine = trascrivi(pezzo, lingua, modello, fili)
        testo = (stato["fissato"] + " " + fine).strip()
        scrivi_mic({**base, "stato": "fatto", "testo": testo})
    try:
        os.remove(PID_MIC)
    except OSError:
        pass


def mic_stop(annulla=False):
    pid = pid_vivo(PID_MIC)
    if pid:
        os.kill(pid, signal.SIGTERM if annulla else signal.SIGINT)


def modelli_vocali():
    trovati = {}
    for d in CARTELLE_MODELLI:
        try:
            for f in sorted(os.listdir(d)):
                if f.startswith("ggml-") and f.endswith(".bin") and os.path.getsize(os.path.join(d, f)) > 20_000_000:
                    trovati.setdefault(f[5:-4], os.path.join(d, f))
        except OSError:
            pass
    return trovati


def scegli_modello(scelto=""):
    if scelto and os.path.isfile(os.path.expanduser(scelto)):
        return os.path.expanduser(scelto)
    m = modelli_vocali()
    if scelto in m:
        return m[scelto]
    for n in ORDINE_MODELLI:
        if n in m:
            return m[n]
    return next(iter(m.values()), "")


def esito_mic(d):
    """Risposta finale per il widget, se la registrazione e' finita (altrimenti None)."""
    s = d.get("stato")
    if s == "fatto":
        if d.get("testo"):
            return {"ok": True, "testo": d["testo"], "come": d.get("come", "")}
        return {"ok": False, "errore": "Non ho capito nulla, riprova"}
    if s == "nessuna":
        return {"ok": False, "errore": "Non ho sentito nessuna voce: microfono spento"}
    if s == "annullato":
        return {"ok": False, "annullato": True, "errore": ""}
    return None


def mic_fine():
    """Ferma la registrazione (se non si e' gia' fermata da sola) e aspetta la trascrizione finale."""
    if not pid_vivo(PID_MIC):
        esci(esito_mic(leggi_mic()) or {"ok": False, "errore": "Non stavo registrando"})
    if leggi_mic().get("stato") == "ascolto":
        mic_stop()
    for _ in range(1200):  # max 2 minuti
        r = esito_mic(leggi_mic())
        if r:
            esci(r)
        if not pid_vivo(PID_MIC):
            time.sleep(0.2)
            esci(esito_mic(leggi_mic()) or {"ok": False, "errore": "La registrazione si e' interrotta"})
        time.sleep(0.1)
    esci({"ok": False, "errore": "Trascrizione troppo lunga"})


def scrivi_progresso(d):
    tmp = PROGRESSO + ".tmp"
    with open(tmp, "w") as f:
        json.dump(d, f)
    os.replace(tmp, PROGRESSO)


def leggi_progresso():
    try:
        d = json.load(open(PROGRESSO))
    except Exception:
        return {}
    if d.get("stato") == "scarico" and not pid_vivo(PID_SCARICA):
        d["stato"] = "errore"
        d["errore"] = "scaricamento interrotto"
    return d


def modello_scarica(nome):
    nome = nome if nome in SCARICABILI else "small"
    if pid_vivo(PID_SCARICA):
        esci({"ok": True})
    scrivi_progresso({"stato": "scarico", "nome": nome, "fatto": 0, "totale": SCARICABILI[nome] * 1_000_000})
    p = subprocess.Popen([sys.executable, os.path.abspath(__file__), "_scarica", nome],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    open(PID_SCARICA, "w").write(str(p.pid))
    esci({"ok": True})


def _scarica(nome):
    dest = os.path.join(DATI, f"ggml-{nome}.bin")
    tmp = dest + ".part"
    try:
        req = urllib.request.Request(URL_MODELLI.format(nome), headers={"User-Agent": "claude-assistente"})
        with urllib.request.urlopen(req, timeout=60) as r, open(tmp, "wb") as f:
            totale = int(r.headers.get("Content-Length") or SCARICABILI[nome] * 1_000_000)
            fatto, ultimo = 0, 0.0
            while True:
                blocco = r.read(1 << 20)
                if not blocco:
                    break
                f.write(blocco)
                fatto += len(blocco)
                if time.time() - ultimo > 0.5:
                    scrivi_progresso({"stato": "scarico", "nome": nome, "fatto": fatto, "totale": totale})
                    ultimo = time.time()
        if fatto < 10_000_000:
            raise RuntimeError("file troppo piccolo, scaricamento fallito")
        os.replace(tmp, dest)
        scrivi_progresso({"stato": "fatto", "nome": nome, "fatto": fatto, "totale": fatto})
    except Exception as e:
        try:
            os.remove(tmp)
        except OSError:
            pass
        scrivi_progresso({"stato": "errore", "nome": nome, "errore": str(e)})
    try:
        os.remove(PID_SCARICA)
    except OSError:
        pass


# ---------------------------------------------------------------- claude.ai

def trova_browser(scelto=""):
    if scelto:
        return shutil.which(scelto) or scelto
    for b in BROWSER:
        p = shutil.which(b)
        if p:
            return p
    return ""


def cartella_profilo(browser, separato):
    if separato:
        return PROFILO_WEB
    return os.path.expanduser(PROFILI_BROWSER.get(os.path.basename(browser), ""))


def ultima_chat(profilo):
    """L'ultima chat di claude.ai, letta dalla cronologia del browser."""
    import sqlite3
    import tempfile
    if not profilo:
        return ""
    stor = os.path.join(profilo, "Default", "History")
    if not os.path.exists(stor):
        return ""
    with tempfile.TemporaryDirectory() as t:
        copia = os.path.join(t, "h")
        shutil.copy(stor, copia)
        try:
            c = sqlite3.connect(copia)
            r = c.execute("SELECT url FROM urls WHERE url LIKE 'https://claude.ai/chat/%' "
                          "OR url LIKE 'https://claude.ai/project/%' "
                          "ORDER BY last_visit_time DESC LIMIT 1").fetchone()
            c.close()
            return r[0] if r else ""
        except Exception:
            return ""


def porta_davanti():
    """Cerca la finestra app di claude.ai e la porta in primo piano (KWin, anche su Wayland).
    Ritorna True se l'ha trovata."""
    qdbus = shutil.which("qdbus6") or shutil.which("qdbus")
    if not qdbus or not shutil.which("journalctl"):
        return False
    segno = "claude-assistente-%d" % int(time.time() * 1000)
    script = os.path.join(DATI, "attiva.js")
    with open(script, "w") as f:
        f.write("""
var lista = workspace.windowList ? workspace.windowList() : workspace.clientList();
var trovata = false;
for (var i = 0; i < lista.length; i++) {
    var w = lista[i];
    var c = String(w.resourceClass) + " " + String(w.resourceName);
    // finestre "--app" di Chromium/Brave: la classe contiene l'indirizzo (claude.ai__...)
    if (c.indexOf("claude.ai") !== -1 || c.indexOf("claude-assistente") !== -1) {
        w.minimized = false;
        if (workspace.activeWindow !== undefined) workspace.activeWindow = w; else workspace.activeClient = w;
        trovata = true;
        break;
    }
}
print("%s " + (trovata ? "SI" : "NO"));
""" % segno)
    nome = "claude-assistente-attiva"
    q = lambda *a: subprocess.run([qdbus, "org.kde.KWin", *a], capture_output=True, text=True)
    q("/Scripting", "org.kde.kwin.Scripting.unloadScript", nome)
    r = q("/Scripting", "org.kde.kwin.Scripting.loadScript", script, nome)
    sid = r.stdout.strip()
    if r.returncode != 0 or not sid.lstrip("-").isdigit() or int(sid) < 0:
        return False
    q("/Scripting/Script" + sid, "org.kde.kwin.Script.run")
    trovata = False
    for _ in range(10):
        time.sleep(0.1)
        out = subprocess.run(["journalctl", "--user", "-b", "--since", "-10s", "-o", "cat", "--no-pager",
                              "-g", segno], capture_output=True, text=True).stdout
        if segno in out:
            trovata = segno + " SI" in out
            break
    q("/Scripting", "org.kde.kwin.Scripting.unloadScript", nome)
    return trovata


def sito_apri(scelto="", nuova_chat=False, separato=False):
    if not nuova_chat and porta_davanti():
        esci({"ok": True, "giaAperto": True})
    b = trova_browser(scelto)
    if not b:
        esci({"ok": False, "errore": "Nessun browser Chromium trovato (Brave, Chrome, Chromium, Edge)"})
    profilo = cartella_profilo(b, separato)
    url = "https://claude.ai/new" if nuova_chat else (ultima_chat(profilo) or "https://claude.ai/new")
    cmd = [b, "--app=" + url]
    if separato:
        os.makedirs(PROFILO_WEB, exist_ok=True)
        cmd += ["--user-data-dir=" + PROFILO_WEB, "--class=claude-assistente", "--no-first-run",
                "--no-default-browser-check"]
    subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                     start_new_session=True)
    esci({"ok": True, "url": url})


# ---------------------------------------------------------------- Scorciatoie da tastiera
#
# La scorciatoia "generale" e' quella di Plasma (Plasmoid.globalShortcut). Le altre due
# ("apri claude.ai" e "apri Claude Code") Plasma non le prevede per i widget, quindi:
#  1. un file .desktop in ~/.local/share/kglobalaccel/ con due azioni, registrate in
#     KDE (kglobalaccel) con i tasti scelti nelle impostazioni del widget;
#  2. quando premi i tasti, KDE lancia "ponte.py apri sito|codice";
#  3. il widget tiene in attesa "ponte.py aspetta" su una FIFO: "apri" ci scrive dentro,
#     "aspetta" esce e il widget apre la scheda giusta (poi si rimette in attesa).

COMPONENTE = "org.zimu96.claudeassistente.desktop"
ISTANZE = os.path.join(DATI, "istanze.json")
AZIONI = {"sito": "Apri claude.ai", "codice": "Apri Claude Code"}


def cartella_kglobalaccel():
    return os.path.join(os.environ.get("XDG_DATA_HOME", os.path.expanduser("~/.local/share")), "kglobalaccel")


def fifo_attesa(istanza, pid):
    return os.path.join(DATI, "apri-%s-%d.fifo" % ("".join(c for c in istanza if c.isalnum()) or "0", pid))


def pulisci_fifo():
    """Toglie le FIFO rimaste da attese morte (es. plasmashell chiuso di colpo)."""
    import glob
    for f in glob.glob(os.path.join(DATI, "apri-*-*.fifo")):
        try:
            os.kill(int(f.rsplit("-", 1)[1].split(".")[0]), 0)
        except (ValueError, ProcessLookupError):
            try:
                os.remove(f)
            except OSError:
                pass
        except PermissionError:
            pass


def istanze(modifica=None):
    """Elenco dei widget in attesa (uno per pannello/schermo), con lock."""
    with open(ISTANZE + ".lock", "w") as blocco:
        fcntl.flock(blocco, fcntl.LOCK_EX)
        try:
            with open(ISTANZE, encoding="utf-8") as f:
                d = json.load(f)
        except Exception:
            d = {}
        if modifica:
            modifica(d)
            tmp = ISTANZE + ".tmp"
            with open(tmp, "w", encoding="utf-8") as f:
                json.dump(d, f)
            os.replace(tmp, ISTANZE)
        return d


def segna_usata(istanza):
    """Ricorda quale widget hai aperto per ultimo (con piu' schermi apre quello)."""
    if istanza:
        istanze(lambda d: d.setdefault(istanza, {}).update(usato=time.time()))


def aspetta(istanza, principale):
    pulisci_fifo()
    pid = os.getpid()
    fifo = fifo_attesa(istanza, pid)
    try:
        os.remove(fifo)
    except FileNotFoundError:
        pass
    os.mkfifo(fifo, 0o600)
    # aperta in lettura+scrittura: cosi' select() aspetta davvero (senza scrittori darebbe sempre "pronto")
    fd = os.open(fifo, os.O_RDWR | os.O_NONBLOCK)

    def segna(d):
        # ogni attesa ha la sua FIFO: una vecchia rimasta viva non puo' "rubare" la scorciatoia
        d.setdefault(istanza, {}).update(principale=principale, visto=time.time(), pid=pid, fifo=fifo)
        for k in [k for k in d if not os.path.exists(d[k].get("fifo", ""))]:
            del d[k]  # widget tolti o attese finite
    istanze(segna)

    def fine(risposta=None):
        try:
            os.remove(fifo)
        except OSError:
            pass
        if risposta is None:
            os._exit(0)
        esci(risposta)

    genitore = os.getppid()
    scadenza = time.time() + 900  # ogni 15 minuti il widget la rilancia (cosi' non restano processi orfani)
    dati = b""
    while time.time() < scadenza:
        pronti, _, _ = select.select([fd], [], [], 2.0)
        if os.getppid() != genitore:  # plasmashell chiuso o riavviato
            fine()
        if not pronti:
            if istanze().get(istanza, {}).get("pid") != pid:  # c'e' un'attesa piu' nuova
                fine()
            continue
        try:
            dati += os.read(fd, 4096)
        except BlockingIOError:
            continue
        if b"\n" in dati:
            try:
                r = json.loads(dati.split(b"\n")[0])
            except Exception:
                r = {}
            scheda = r.get("scheda") if r.get("scheda") in ("tutti", "sito", "codice") else "tutti"
            fine({"ok": True, "scheda": scheda})
    fine({"ok": True, "scheda": ""})


def apri(scheda):
    if scheda not in ("tutti", "sito", "codice"):
        scheda = "tutti"
    riga = (json.dumps({"scheda": scheda, "ora": time.time()}) + "\n").encode()
    for _ in range(20):  # fino a 2 s: il widget potrebbe star rilanciando l'attesa
        d = istanze()
        # prima il widget che ha anche la scorciatoia generale, poi quello aperto per ultimo
        ordine = sorted(d, key=lambda k: (not d[k].get("principale"), -d[k].get("usato", 0)))
        for istanza in ordine:
            try:
                fd = os.open(d[istanza].get("fifo", ""), os.O_WRONLY | os.O_NONBLOCK)
            except OSError:  # nessuno in ascolto su quella
                continue
            try:
                os.write(fd, riga)
            finally:
                os.close(fd)
            esci({"ok": True, "istanza": istanza, "scheda": scheda})
        time.sleep(0.1)
    esci({"ok": False, "errore": "Nessun widget Claude Assistente in attesa"})


def virgolette_exec(s):
    """Quoting per la riga Exec dei .desktop."""
    if s and not any(c in s for c in " \t\n\"'\\><~|&;$*?#()`%"):
        return s
    # dentro le virgolette \ " ` $ vanno preceduti da \ , e nel file ogni \ va scritto doppio
    s = s.replace("\\", "\\\\\\\\").replace("%", "%%")
    for c in '"`$':
        s = s.replace(c, "\\\\" + c)
    return '"' + s + '"'


def scrivi_desktop():
    cartella = cartella_kglobalaccel()
    os.makedirs(cartella, exist_ok=True)
    python = sys.executable or shutil.which("python3") or "/usr/bin/python3"
    comando = virgolette_exec(python) + " " + virgolette_exec(os.path.abspath(__file__)) + " apri "
    # KDE lancia un .desktop fuori da applications/ solo se e' eseguibile (altrimenti
    # "Access denied, not owned by root and executable flag not set"): riga #! come la
    # mette KDE stesso + permesso di esecuzione (sotto), cosi' non lo riscrive.
    testo = (
        "#!/usr/bin/env xdg-open\n"
        "[Desktop Entry]\n"
        "Type=Application\n"
        "Name=Claude Assistente\n"
        "Comment=Scorciatoie del widget Claude Assistente\n"
        "Icon=claude-assistente\n"
        f"Exec={comando}tutti\n"
        "StartupNotify=false\n"
        # solo le azioni qui sotto (niente scorciatoia "avvia" in piu')
        "X-KDE-GlobalShortcutType=Service\n"
        "Actions=sito;codice;\n"
    )
    for nome, titolo in AZIONI.items():
        testo += f"\n[Desktop Action {nome}]\nName={titolo}\nExec={comando}{nome}\n"
    percorso = os.path.join(cartella, COMPONENTE)
    try:
        uguale = open(percorso, encoding="utf-8").read() == testo
    except OSError:
        uguale = False
    if not uguale:
        tmp = percorso + ".tmp"
        with open(tmp, "w", encoding="utf-8") as f:
            f.write(testo)
        os.replace(tmp, percorso)
    if os.stat(percorso).st_mode & 0o777 != 0o755:
        os.chmod(percorso, 0o755)
    return percorso


def kglobalaccel(metodo, id_azione, tasto=None):
    """Chiama kglobalaccel su D-Bus (busctl di systemd, altrimenti gdbus). Ritorna (ok, uscita)."""
    servizio, oggetto, interfaccia = "org.kde.kglobalaccel", "/kglobalaccel", "org.kde.KGlobalAccel"
    if shutil.which("busctl"):
        cmd = ["busctl", "--user", "call", servizio, oggetto, interfaccia, metodo]
        if metodo == "setForeignShortcutKeys":
            cmd += ["asa(ai)", "4", *id_azione] + (["1", "1", str(tasto)] if tasto else ["0"])
        else:
            cmd += ["as", "4", *id_azione]
    elif shutil.which("gdbus"):
        lista = "[" + ", ".join(json.dumps(x) for x in id_azione) + "]"
        cmd = ["gdbus", "call", "--session", "--dest", servizio, "--object-path", oggetto,
               "--method", f"{interfaccia}.{metodo}", lista]
        if metodo == "setForeignShortcutKeys":
            cmd.append(f"[([{int(tasto)}],)]" if tasto else "@a(ai) []")
    else:
        return False, "serve busctl (systemd) o gdbus (glib2)"
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
    except Exception as e:  # noqa
        return False, str(e)
    return p.returncode == 0, (p.stdout + p.stderr).strip()


def attiva(istanza):
    """Apre il popup come fa KDE col tasto Meta per il menu: chiede a kglobalaccel di
    "premere" l'azione «activate widget <id>» di plasmashell. Aperto cosi' il popup si
    vede e prende la tastiera anche se in primo piano c'e' un altro programma
    (con un semplice expanded = true, su Wayland, a volte restava invisibile)."""
    nome = f"activate widget {istanza}"
    servizio, oggetto, interfaccia = "org.kde.kglobalaccel", "/component/plasmashell", "org.kde.kglobalaccel.Component"
    if shutil.which("busctl"):
        cmd = ["busctl", "--user", "call", servizio, oggetto, interfaccia, "invokeShortcut", "s", nome]
    elif shutil.which("gdbus"):
        cmd = ["gdbus", "call", "--session", "--dest", servizio, "--object-path", oggetto,
               "--method", f"{interfaccia}.invokeShortcut", nome]
    else:
        esci({"ok": False, "errore": "serve busctl (systemd) o gdbus (glib2)"})
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=5)
    except Exception as e:  # noqa
        esci({"ok": False, "errore": str(e)})
    if p.returncode != 0:
        esci({"ok": False, "errore": (p.stdout + p.stderr).strip()})
    esci({"ok": True})


def scorciatoie(tasti):
    """tasti = {"sito": int, "codice": int} (codici Qt: tasto | modificatori, 0 = nessuna)."""
    if not any(tasti.values()) and not os.path.exists(os.path.join(cartella_kglobalaccel(), COMPONENTE)):
        esci({"ok": True})  # mai usate: non creo niente
    scrivi_desktop()
    errori = []
    for azione, tasto in tasti.items():
        id_azione = [COMPONENTE, azione, "Claude Assistente", AZIONI[azione]]
        ok, out = kglobalaccel("doRegister", id_azione)
        if ok:
            ok, out = kglobalaccel("setForeignShortcutKeys", id_azione, tasto)
        if ok and tasto:
            ok, out = kglobalaccel("shortcutKeys", id_azione)
            # busctl risponde "a(ai) 1 1 <tasto>", gdbus "([([<tasto>],)],)"
            ok = ok and str(tasto) in out
            if not ok:
                out = "KDE non ha accettato il tasto (forse e' gia' usato da un altro programma)"
        if not ok:
            errori.append(f"{AZIONI[azione]}: {out}")
    if errori:
        esci({"ok": False, "errore": "Scorciatoie non registrate. " + " | ".join(errori)})
    esci({"ok": True})


def installa_icona():
    """Mette l'icona nel tema, cosi' compare anche nell'elenco 'Aggiungi oggetti'."""
    dest = os.path.expanduser("~/.local/share/icons/hicolor/scalable/apps/claude-assistente.svg")
    src = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "images", "claude-assistente.svg")
    try:
        if not os.path.exists(dest) or os.path.getsize(dest) != os.path.getsize(src):
            os.makedirs(os.path.dirname(dest), exist_ok=True)
            shutil.copy(src, dest)
    except OSError:
        pass


# ---------------------------------------------------------------- Claude Desktop "a tendina"
#
# Su Wayland la finestra di un altro programma non si puo' mettere dentro il widget. Allora uno
# script QML di KWin (code/tendina.qml + tendina-logica.js) prende la finestra vera di Claude
# Desktop e la mette sotto l'icona, senza bordo e sopra le altre, con una barretta sopra (tasto
# per fissarla); quando la chiudi la rimette com'era. Lo script resta caricato in KWin e si
# comanda con le sue scorciatoie (premute qui con kglobalaccel).
# Se la finestra non c'e' (app chiusa, o nella barra di sistema) lancio Claude Desktop: se e' gia'
# aperto, il secondo avvio fa solo ricomparire la sua finestra, che lo script mette a tendina.

CLASSE_DESKTOP = "com.anthropic.Claude"
TENDINA = "claudeassistente-tendina"
TENDINA_CARTELLA = os.path.join(DATI, "tendina")
TENDINA_CONF = os.path.join(DATI, "tendina.json")
MODELLO_TENDINA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tendina.qml")
LOGICA_TENDINA = os.path.join(os.path.dirname(os.path.abspath(__file__)), "tendina-logica.js")


def dbus(servizio, oggetto, interfaccia, metodo, firma="", *args):
    """Chiamata D-Bus. Ritorna (ok, valori). Con busctl i valori sono quelli veri (JSON);
    con gdbus (sistemi senza systemd) solo numeri e vero/falso, per le chiamate semplici."""
    args = [str(a) for a in args]
    if shutil.which("busctl"):
        cmd = ["busctl", "--user", "--json=short", "call", servizio, oggetto, interfaccia, metodo]
        if firma:
            cmd += [firma, *args]
    elif shutil.which("gdbus"):
        cmd = ["gdbus", "call", "--session", "--dest", servizio, "--object-path", oggetto,
               "--method", f"{interfaccia}.{metodo}", *args]
    else:
        return False, "serve busctl (systemd) o gdbus (glib2)"
    try:
        p = subprocess.run(cmd, capture_output=True, text=True, timeout=10)
    except Exception as e:  # noqa
        return False, str(e)
    if p.returncode != 0:
        return False, (p.stderr or p.stdout).strip()
    if cmd[0] == "busctl":
        try:
            return True, json.loads(p.stdout).get("data", []) if p.stdout.strip() else []
        except ValueError:
            return True, []
    import re
    valori = []
    for m in re.finditer(r"\b(true|false)\b|int32 (-?\d+)", p.stdout):
        valori.append(m.group(1) == "true" if m.group(1) else int(m.group(2)))
    return True, valori


def comando_desktop():
    """Come si avvia Claude Desktop: la riga Exec del suo .desktop (com.anthropic.Claude),
    altrimenti claude-desktop nel PATH. Lista vuota = non installato."""
    import shlex
    cartelle = [os.environ.get("XDG_DATA_HOME") or os.path.expanduser("~/.local/share")]
    cartelle += (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    cartelle += [os.path.expanduser("~/.local/share/flatpak/exports/share"), "/var/lib/flatpak/exports/share"]
    for c in cartelle:
        f = os.path.join(c, "applications", CLASSE_DESKTOP + ".desktop")
        try:
            righe = open(f, encoding="utf-8").read().splitlines()
        except OSError:
            continue
        gruppo = ""
        for r in righe:
            r = r.strip()
            if r.startswith("["):
                gruppo = r
            elif gruppo == "[Desktop Entry]" and r.startswith("Exec="):
                try:
                    parti = shlex.split(r[5:])
                except ValueError:
                    break
                # via i segnaposto (%U %f ...) che servono solo per aprire file/link
                parti = [p.replace("%%", "%") for p in parti if not (len(p) == 2 and p[0] == "%")]
                if parti and (shutil.which(parti[0]) or os.path.isfile(parti[0])):
                    return parti
                break
    for c in (shutil.which("claude-desktop"), "/usr/lib/claude-desktop/claude-desktop"):
        if c and os.path.isfile(c) and os.access(c, os.X_OK):
            return [c]
    return []


def finestre_desktop():
    """Le finestre di Claude Desktop che KWin ha ora (anche minimizzate).
    Lista vuota = nessuna; None = non lo so (KWin non ha risposto)."""
    # la ricerca finestre di KWin (quella di KRunner) trova anche per classe: "anthropic"
    ok, d = dbus("org.kde.KWin", "/WindowsRunner", "org.kde.krunner1", "Match", "s", "anthropic")
    if not ok or not d or not isinstance(d[0], list):
        return None
    trovate = []
    for r in d[0]:
        uuid = str(r[0]).split("_", 1)[-1]
        ok, info = dbus("org.kde.KWin", "/KWin", "org.kde.KWin", "getWindowInfo", "s", uuid)
        if not ok or not info or not isinstance(info[0], dict):
            continue
        i = {k: (v.get("data") if isinstance(v, dict) else v) for k, v in info[0].items()}
        if CLASSE_DESKTOP in (i.get("resourceClass"), i.get("desktopFile")) and not i.get("hasTransientParent"):
            trovate.append(i)
    return trovate


def desktop_in_esecuzione():
    for pid in os.listdir("/proc"):
        if pid.isdigit():
            try:
                if open(f"/proc/{pid}/comm").read().strip() == "claude-desktop":
                    return True
            except OSError:
                pass
    return False


def avvia_desktop():
    cmd = comando_desktop()
    if not cmd:
        return False
    try:
        subprocess.Popen(cmd, cwd=os.path.expanduser("~"), stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                         stderr=subprocess.DEVNULL, start_new_session=True)
    except OSError:
        return False
    return True


def tema_desktop():
    """Il tema di Claude Desktop, per dare alla barra della tendina il colore della finestra.
    Claude Desktop salva nel suo config.json la scelta del tema (userThemeMode: light, dark o
    system; se manca e' system) e i colori che la sua pagina usa per ogni tema
    (bootPlaceholderColors). Con system segue il sistema, che leggo dal portale come fa lui
    (color-scheme: 1 scuro, 2 chiaro).
    Ritorna {"scuro": bool, "fondo": "#rrggbb"}; {} = non lo so (la barra segue Plasma)."""
    cfg = {}
    base = os.environ.get("XDG_CONFIG_HOME") or os.path.expanduser("~/.config")
    for f in (os.path.join(base, "Claude", "config.json"),
              os.path.expanduser("~/.var/app/com.anthropic.Claude/config/Claude/config.json")):
        try:
            cfg = json.load(open(f, encoding="utf-8"))
            break
        except (OSError, ValueError):
            continue
    if not isinstance(cfg, dict):
        cfg = {}
    modo = cfg.get("userThemeMode")
    if modo in ("light", "dark"):
        scuro = modo == "dark"
    else:
        valore = None
        for metodo in ("ReadOne", "Read"):  # Read: portali vecchi
            ok, d = dbus("org.freedesktop.portal.Desktop", "/org/freedesktop/portal/desktop",
                         "org.freedesktop.portal.Settings", metodo, "ss",
                         "org.freedesktop.appearance", "color-scheme")
            if ok:
                valore = d
                break
        # busctl lo da' dentro una o due "scatole" (variant): [{"type":"v","data":[...]}]
        while isinstance(valore, (list, dict)):
            if isinstance(valore, dict):
                valore = valore.get("data")
            else:
                valore = valore[0] if len(valore) == 1 else None
        if valore not in (1, 2):
            return {}
        scuro = valore == 1
    fondo = "#1f1f1f" if scuro else "#ffffff"
    try:
        c = cfg["bootPlaceholderColors"]["dark" if scuro else "light"]["sidebar"]
        fondo = "#%02x%02x%02x" % tuple(max(0, min(255, int(c[k]))) for k in ("red", "green", "blue"))
    except (KeyError, TypeError, ValueError):
        pass
    return {"scuro": scuro, "fondo": fondo}


def premi_kwin(nome):
    """Preme una scorciatoia di KWin (quelle registrate da tendina.qml)."""
    return dbus("org.kde.kglobalaccel", "/component/kwin", "org.kde.kglobalaccel.Component", "invokeShortcut", "s", nome)


def tendina_caricata():
    ok, d = dbus("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting", "isScriptLoaded", "s", TENDINA)
    return ok and bool(d) and d[0] is True


def tendina_spegni():
    """Rimette a posto la finestra (se era a tendina) e toglie lo script da KWin."""
    if tendina_caricata():
        premi_kwin("ClaudeAssistente Ripristina")
        time.sleep(0.05)
        dbus("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting", "unloadScript", "s", TENDINA)
    # tendina.js = la 1.1.0 (script JS, senza barra)
    for f in (TENDINA_CONF, os.path.join(DATI, "tendina.js")):
        try:
            os.remove(f)
        except OSError:
            pass
    shutil.rmtree(TENDINA_CARTELLA, ignore_errors=True)


def tendina_alterna(conf, aperta=False):
    """Apre/chiude la tendina. Lo script si ricarica solo se cambiano le impostazioni
    (posizione dell'icona, misura, fissa, tema di Claude Desktop) o il widget e' stato
    aggiornato. aperta = la tendina e' aperta ora: allora il clic la chiude e basta."""
    import hashlib
    modello = open(MODELLO_TENDINA, encoding="utf-8").read()
    logica = open(LOGICA_TENDINA, encoding="utf-8").read()
    conf = dict(conf, versione=hashlib.sha1((modello + logica).encode()).hexdigest()[:12])
    try:
        vecchia = json.load(open(TENDINA_CONF))
    except Exception:
        vecchia = None

    def uguale(a, b):
        # l'icona che si sposta di poco non conta (es. pannello fluttuante che si "stacca"
        # quando la tendina lo tocca): altrimenti ogni clic ricaricherebbe e riaprirebbe
        if not isinstance(a, dict) or {k: v for k, v in a.items() if k not in ("x", "y")} != \
                {k: v for k, v in b.items() if k not in ("x", "y")}:
            return False
        try:
            return abs(a["x"] - b["x"]) <= 40 and abs(a["y"] - b["y"]) <= 40
        except (KeyError, TypeError):
            return False
    caricata = tendina_caricata()
    if uguale(vecchia, conf) and caricata:
        return premi_kwin("ClaudeAssistente Tendina")
    # era aperta: tendina_spegni la chiude (e' quello che chiedeva il clic), il nuovo script
    # resta pronto per il clic dopo
    subito = not (aperta and caricata and vecchia is not None)
    tendina_spegni()
    # ogni volta una cartella nuova: KWin tiene in memoria i file QML (e l'elenco dei file
    # delle cartelle) gia' visti, e non vedrebbe quelli nuovi o cambiati
    cartella = os.path.join(TENDINA_CARTELLA, "%d-%d" % (time.time_ns(), os.getpid()))
    os.makedirs(cartella)
    # appena caricato, lo script fa subito "alterna" (cioe' esegue questo clic)
    testo = modello.replace("__CONF__", json.dumps(dict(conf, subito=subito))) \
                   .replace("__LOGICA__", "tendina-logica.js")
    with open(os.path.join(cartella, "tendina-logica.js"), "w", encoding="utf-8") as f:
        f.write(logica)
    qml = os.path.join(cartella, "tendina.qml")
    with open(qml, "w", encoding="utf-8") as f:
        f.write(testo)
    ok, d = dbus("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting", "loadDeclarativeScript", "ss", qml, TENDINA)
    if not ok or not d or not isinstance(d[0], int) or d[0] < 0:
        return False, "KWin non ha caricato lo script della tendina" + (f": {d}" if not ok else "")
    ok, out = dbus("org.kde.KWin", f"/Scripting/Script{d[0]}", "org.kde.kwin.Script", "run")
    if not ok:
        dbus("org.kde.KWin", "/Scripting", "org.kde.kwin.Scripting", "unloadScript", "s", TENDINA)
        return False, f"KWin non ha avviato lo script della tendina: {out}"
    with open(TENDINA_CONF, "w") as f:
        json.dump(conf, f)
    return True, ""


def desktop_alterna(x, y, larghezza, altezza, fisso):
    def numero(v, base):
        try:
            return int(round(float(v)))
        except (TypeError, ValueError):
            return base
    if not comando_desktop():
        esci({"ok": False, "errore": "Claude Desktop non è installato"})
    finestre = finestre_desktop()
    avviato = False
    # niente finestra: lo avvio (se e' nella barra di sistema, il secondo avvio fa ricomparire la finestra)
    if finestre == [] or (finestre is None and not desktop_in_esecuzione()):
        avviato = avvia_desktop()
    # aperta a tendina = visibile, sopra le altre e senza bordi (come la mette tendina-logica.js)
    aperta = any(not f.get("minimized") and f.get("keepAbove") and f.get("noBorder") for f in finestre or [])
    ok, errore = tendina_alterna({"x": numero(x, -1), "y": numero(y, -1),
                                  "larghezza": max(300, numero(larghezza, 480)),
                                  "altezza": max(300, numero(altezza, 680)), "fisso": fisso == "1",
                                  "tema": tema_desktop()}, aperta)
    if not ok:
        esci({"ok": False, "errore": errore or "KWin non risponde"})
    esci({"ok": True, "avviato": avviato})


# ---------------------------------------------------------------- main

def main():
    a = sys.argv[1:] or ["storia"]
    c = a[0]
    if c == "storia":
        installa_icona()
        if len(a) > 2 and a[2] == "aperto":
            segna_usata(a[1])
        esci(leggi_stato())
    elif c == "invia":
        a += [""] * 6
        invia(b64(a[1]), b64(a[2]), a[3], a[4], b64(a[5]))
    elif c == "_lavora":
        a += [""] * 7
        lavora(a[1], a[2], a[3], a[4], a[5], a[6])
    elif c == "ferma":
        ferma()
    elif c == "nuova":
        nuova()
    elif c == "sito":
        with Stato() as d:
            d["ultimoUrl"] = b64(a[1]) if len(a) > 1 else ""
        esci({"ok": True})
    elif c == "mic-inizio":
        a += [""] * 4
        mic_inizio(a[1] or "it", b64(a[2]), a[3] or "2")
    elif c == "_ascolta":
        a += [""] * 5
        try:
            silenzio = float(a[3] or 2)
        except ValueError:
            silenzio = 2.0
        ascolta(a[1] or "it", a[2], silenzio, a[4])
    elif c == "mic-stato":
        esci(leggi_mic())
    elif c == "mic-fine":
        mic_fine()
    elif c == "mic-annulla":
        mic_stop(annulla=True)
        esci({"ok": True})
    elif c == "modello-stato":
        m = modelli_vocali()
        esci({"ok": True, "presente": bool(m), "modelli": m, "usato": scegli_modello(),
              "scaricabili": list(SCARICABILI), "progresso": leggi_progresso(),
              "claude": trova_claude(), "browser": trova_browser()})
    elif c == "controlla-claude":
        controlla_claude(b64(a[1]) if len(a) > 1 else "")
    elif c == "sito-apri":
        a += [""] * 4
        sito_apri(b64(a[1]), a[2] == "nuova", a[3] == "separato")
    elif c == "scorciatoie":
        a += ["0"] * 3

        def numero(x):
            try:
                return max(0, int(x or 0))
            except ValueError:
                return 0
        scorciatoie({"sito": numero(a[1]), "codice": numero(a[2])})
    elif c == "apri":
        apri(a[1] if len(a) > 1 else "tutti")
    elif c == "attiva":
        attiva(a[1] if len(a) > 1 else "0")
    elif c == "aspetta":
        a += [""] * 3
        aspetta(a[1] or "0", a[2] == "1")
    elif c == "controlla-desktop":
        cmd = comando_desktop()
        esci({"ok": True, "installato": bool(cmd), "comando": " ".join(cmd)})
    elif c == "desktop":
        a += [""] * 7
        if a[1] == "alterna":
            desktop_alterna(a[2], a[3], a[4], a[5], a[6])
        elif a[1] == "spegni":
            tendina_spegni()
            esci({"ok": True})
        esci({"ok": False, "errore": f"desktop: comando sconosciuto {a[1]}"})
    elif c == "modello-scarica":
        modello_scarica(a[1] if len(a) > 1 else "small")
    elif c == "_scarica":
        _scarica(a[1])
    else:
        esci({"ok": False, "errore": f"comando sconosciuto: {c}"})


if __name__ == "__main__":
    main()
