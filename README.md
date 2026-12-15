# minitoo-hello

Laat op een Divoom MiniToo zien wat je Claude Code-sessies doen. Je kunt er ook gewone tekst mee op het scherm zetten, zoals "Hallo World".

<img src="docs/screenshots/three-sessions.png" width="320" alt="Drie Claude Code-sessies op de MiniToo: één wacht op jou, één is bezig en één is klaar">

## Hoe het werkt

De MiniToo heeft een klein scherm van 160×128 pixels. Er draaien geen apps op. Je stuurt er een plaatje naartoe en dat blijft staan.

Dat plaatje gaat via **Bluetooth** naar de MiniToo (RFCOMM-kanaal 1). Via de USB-poort kan het niet, voor zover bekend. Dit programma doet drie dingen:

1. Het tekent een plaatje van 160×128 en maakt er een JPEG van (`Sources/TextRenderer.swift`).
2. Het verpakt dat plaatje zoals de Divoom-app dat ook doet (`Sources/MiniTooProtocol.swift`).
3. Het stuurt het via Bluetooth naar de MiniToo (`Sources/BluetoothSender.swift`).

Hoe het protocol werkt, komt uit [divoom-minitoo](https://github.com/bugzmanov/divoom-minitoo) (FINDINGS.md §8i) en [divoom-minitoo-osx](https://github.com/alvinunreal/divoom-minitoo-osx). Je hebt geen Python, Homebrew of `blueutil` nodig. Het is één los programma.

Let op: de MiniToo kent ook een vierkant formaat (128×128). Dat laat een rand zien, en een plaatje van 160×128 in dat formaat laat de MiniToo herstarten. Daarom gebruikt dit programma alleen JPEG.

## Bouwen

Je hebt nodig: macOS 13 of nieuwer en de Xcode Command Line Tools (`xcode-select --install`).

```bash
./build.sh
```

Dit maakt `build/MiniToo Hello.app`. De app werkt op Macs met Apple silicon en op Intel-Macs.

## Tekst op het scherm zetten

1. Koppel de MiniToo in **Systeeminstellingen → Bluetooth**. Is de Divoom-app op je telefoon open? Verbreek dan eerst de verbinding met je telefoon.
2. Dubbelklik op **MiniToo Hello.app**. Je ziet dan "Hallo World". Of start de app vanuit Terminal:

```bash
open -W "build/MiniToo Hello.app"
```

Wil je eigen tekst? Zet die achter `--args`. Met `|` begin je een nieuwe regel. Zo zie je ook de meldingen in je terminal:

```bash
open -W --stdout /dev/tty --stderr /dev/tty "build/MiniToo Hello.app" --args "Goede|morgen"
```

De eerste keer vraagt macOS of MiniToo Hello Bluetooth mag gebruiken. Kies **Sta toe**.

Waarom start je de app en niet `build/minitoo-hello`? macOS geeft Bluetooth-toestemming per app. Start je het programma los, dan vraagt macOS de toestemming aan Terminal of je editor. Dat lukt niet, en dan stopt macOS het programma meteen. Alleen `--dry-run` en `--preview` werken wel los.

Andere opties:

| Optie | Wat het doet |
| --- | --- |
| `--address B1:21:81:B1:F0:84` | Een bepaalde MiniToo kiezen. Zonder deze optie kiest het programma de eerste gekoppelde. |
| `--preview hallo.png` | Het plaatje opslaan dat op het scherm komt |
| `--dry-run` | Alles klaarmaken, maar niets versturen |

## Je Claude Code-sessies op het scherm

De MiniToo laat tot drie sessies tegelijk zien, elk in een eigen balk. De balken zijn even hoog.

| Eén sessie | Drie sessies |
| --- | --- |
| <img src="docs/screenshots/one-session.png" width="320" alt="Eén sessie die op je wacht, met twee lege balken eronder"> | <img src="docs/screenshots/three-sessions.png" width="320" alt="Drie sessies: één wacht op jou, één is bezig en één is klaar"> |

Dit staat er in een balk:

- **Links:** de naam van de repository (vet) en daaronder de naam van de sessie. Werk je in een worktree of in een submap? Dan zie je toch de naam van de repository.
- **De kleur:** wat de sessie doet (zie de tabel hieronder).
- **Rechts:** een wit icoon.

| Status | Kleur | Icoon | Wanneer |
| --- | --- | --- | --- |
| Your turn | rood | ⚠ | Claude wacht op jou, bijvoorbeeld voor toestemming |
| Working | oranje | hamer | Claude is bezig |
| Done | groen | ✓ | Claude is klaar met antwoorden |
| Ready | blauw | geen | de sessie is net gestart |
| Off | bijna zwart | geen | er is geen sessie |

De volgorde: sessies die op jou wachten staan bovenaan. Daarna komen de sessies die bezig zijn, dan die klaar zijn en dan de nieuwe. Hebben twee sessies dezelfde status? Dan staat de nieuwste boven. Heb je meer dan drie sessies? Dan zie je er twee, en in de onderste balk hoeveel er niet passen, bijvoorbeeld "+3 more sessions".

Goed om te weten:

- De naam van de sessie komt uit het transcript van Claude Code. Heeft de sessie nog geen naam? Dan zie je alleen de naam van de repository.
- Sluit je een sessie, dan verdwijnt hij van het scherm. Een sessie waarin 8 uur niets gebeurt, verdwijnt ook. Dat helpt als Claude Code is gecrasht.
- Een sessie komt pas op het scherm als er iets in gebeurt. Een sessie die al openstond, zie je dus pas als je er weer iets in doet.

De plaatjes hierboven komen uit het ontwerp in Claude Design. Ze zijn 3× zo groot als het echte scherm.

### Hoe het werkt

- **Hooks:** Claude Code start `minitoo-hello hook` bij zes momenten: SessionStart, UserPromptSubmit, PreToolUse, Notification, Stop en SessionEnd. De hook schrijft alleen een klein bestand per sessie in `~/Library/Application Support/MiniToo Hello/sessions/`. Hij is meteen klaar, dus Claude wordt er niet trager van.
- **Watcher:** `minitoo-hello watch` houdt de Bluetooth-verbinding open. Verandert er iets, dan wacht hij 0,4 seconde en stuurt dan het nieuwe scherm. Is de MiniToo weg? Dan probeert hij het elke 10 seconden opnieuw.

### Installeren

1. Kopieer de app: `cp -R "build/MiniToo Hello.app" ~/Applications/`
2. Open `~/.claude/settings.json`. Voeg deze hook toe bij elk van de zes momenten hierboven. Zet bij PreToolUse en Notification ook `"matcher": ".*"`.

   ```json
   { "type": "command", "command": "'/Users/<jij>/Applications/MiniToo Hello.app/Contents/MacOS/minitoo-hello' hook", "timeout": 5 }
   ```

3. Laat de watcher starten als je inlogt. Maak daarvoor een LaunchAgent: `~/Library/LaunchAgents/io.mechhive.minitoo-hello.plist`. Die draait `open -W -g "~/Applications/MiniToo Hello.app" --args watch`, met RunAtLoad en KeepAlive aan. Zet hem aan met:

   ```bash
   launchctl bootstrap gui/$(id -u) ~/Library/LaunchAgents/io.mechhive.minitoo-hello.plist
   ```

Wat de watcher doet, staat in `~/Library/Logs/MiniToo Hello.log`.

### Stoppen

```bash
launchctl bootout gui/$(id -u)/io.mechhive.minitoo-hello
```

Wil je het helemaal uitzetten? Haal dan ook de zes `minitoo-hello hook`-regels uit `~/.claude/settings.json`.

## Op een andere Mac gebruiken

Kopieer `MiniToo Hello.app` naar de andere Mac, bijvoorbeeld met AirDrop of een USB-stick. Koppel daar de MiniToo en dubbelklik op de app. Je hoeft daar niets te bouwen.

Blokkeert macOS de app omdat hij van internet of AirDrop komt? Haal dan de blokkade weg:

```bash
xattr -dr com.apple.quarantine "MiniToo Hello.app"
```

## Testen

```bash
./test.sh
```

De tests controleren onder andere:

- of de pakketjes voor de MiniToo goed zijn opgebouwd, vergeleken met opnames van de Android-app;
- of de JPEG klopt (160×128, baseline) en de tekst het hele scherm vult;
- of hook-meldingen de juiste status geven, met de juiste naam van de repository;
- of de sessies goed worden opgeslagen en in de goede volgorde op het scherm komen.

Je hebt er geen MiniToo voor nodig.

## Problemen

- **"could not open the MiniToo's RFCOMM channel":** zet de MiniToo aan, houd hem dichtbij en verbreek de verbinding met je telefoon. Het programma verbreekt zelf één keer de audioverbinding van de Mac en probeert het dan opnieuw.
- **"did not confirm":** kijk op het scherm. Vaak is het plaatje toch goed aangekomen.
- **Zien wat de MiniToo terugstuurt:** start de app met `MINITOO_DEBUG=1`, bijvoorbeeld `open -W --env MINITOO_DEBUG=1 --stdout /dev/tty --stderr /dev/tty "build/MiniToo Hello.app"`.
- **De MiniToo herstart of het scherm wordt zwart:** het plaatje had een verkeerd formaat. Reageert de MiniToo niet meer? Zet hem dan uit en weer aan.
- **Het programma stopt meteen zonder melding (exit 134):** je hebt `minitoo-hello` los gestart. Gebruik de app (zie "Tekst op het scherm zetten").
