# Bot per le riunioni: piano di lavoro

Scritto il 4 dicembre 2026, per riprendere in una nuova chat.

## Aggiornamento, 4 dicembre: prima il bot sul Mac

Abbiamo cambiato strada: **il primo bot gira sul Mac, dentro Verbatim, scritto da noi**. Niente Docker e niente server. Attendee su cappa resta l'opzione per quando il Mac è spento (sotto, il piano originale).

- **Come funziona.** Verbatim apre il Google Chrome installato, con un profilo suo (`~/Library/Application Support/Verbatim/Bot Chrome`), e lo guida col Chrome DevTools Protocol (`Verbatim/Engine/Bot/ChromeDevTools.swift`). Lo stesso schema di Vexa, screenapp e Attendee, ma senza Node né Playwright.
- **L'audio** si prende dentro la pagina, agganciando `RTCPeerConnection`: un mix a 16 kHz che arriva a Swift a pezzi da 0,25 s (`Resources/Bot/bot-common.js`, `BotAudio.swift`). Il microfono e la videocamera della pagina sono finti e muti, così il Mac non apre i suoi.
- **Chi parla** viene dai sottotitoli di Meet, accesi dal bot (`Resources/Bot/bot-meet.js`). Le righe vanno in `MeetingNotes.heard`, come quando sei in call tu.
- **La nota**: `MeetingController.sendBot` / `startBotNotes`. Ha solo l'altra parte, senza "You", e nell'intestazione c'è `via=bot`. A fine call la scrive la pipeline di sempre (voci, nomi, riassunto).
- **Interfaccia**:
  - "Send Bot" accanto a Join, su Meetings e nella barra dei menu. Per una riunione futura il bot è prenotato ed entra all'ora d'inizio.
  - "Send the Bot…" in Take Notes, per incollare un link.
  - Nella pillola, gli stati "joining / waiting / in, taking notes" e il pulsante "Call Back".
  - In Impostazioni → Meetings: account Google, nome, messaggio in chat, finestra visibile.
- **Cosa abbiamo scoperto su Meet (dicembre 2026):**
  - in headless viene bloccato subito;
  - con la finestra, da ospite anonimo, passa la pagina "Continue as guest" ma dopo "Ask to join" viene rifiutato ("You can't join this video call"): Google ora blocca gli ospiti automatici;
  - la soluzione, la stessa degli altri bot, è un **account Google dedicato al bot**. Si accede una volta, nel Chrome del bot ma **senza** DevTools (Google rifiuta il login da un browser guidato): Impostazioni → Meetings → Google account → Sign In…, oppure `-botSignIn YES` in debug.
- **Prove (debug)**:
  - `-testBot <link Meet> [-botVisible YES] [-botSeconds N] [-botOut cartella]` scrive bot.wav, speakers.tsv e people.txt;
  - `-testBotAudio <pagina.html>` prova la cattura audio su una pagina WebRTC locale.
- **Zoom e Teams (scritti il 4 dicembre, non ancora provati dal vivo).** Ogni servizio ha il suo script (`bot-meet.js`, `bot-zoom.js`, `bot-teams.js`). Tutti espongono lo stesso `__vb.call`:
  - `state()`: prejoin, lobby, notStarted, incall, denied, blocked, invalid, signin, passcode, removed, ended;
  - `where()`: dove cliccare;
  - `prejoin`: i passi prima di entrare;
  - `setup`: cosa cliccare una volta dentro;
  - `people()`;
  - `watchSpeakers()`.

  `MeetingBot` guida il join allo stesso modo per tutti. Selettori e testi vengono da Vexa (Apache-2.0) e screenapp (MIT), citati in testa agli script.
  - **Zoom**:
    - il link `/j/<id>?pwd=` diventa il client web `app.zoom.us/wc/<id>/join?pwd=` (quello di Vexa);
    - prima di entrare: cookie, "Join from your browser", "Allow" (senza, Zoom non manda l'audio), nome, mute e video off, Join;
    - chi parla viene dal riquadro dello speaker attivo, una volta al secondo, come per l'app Zoom: `nameFromCaptions` usa la modalità "tile" anche per `service=zoom.us`;
    - attenzione: alcune riunioni mostrano "Automated bots aren't allowed… must use Zoom RTMS". È un'impostazione della riunione, e il bot si ferma subito.
  - **Teams**:
    - il link resta com'è, e si clicca "Continue on this browser";
    - prima di entrare: nome, camera off, mic off, audio "Computer audio" (con "Don't use audio" non sente niente), "Join now", e "Continue without audio or video" se compare;
    - chi parla viene dai sottotitoli live, che il bot accende da More → Captions (oppure Language and speech → Live captions);
    - il nome accetta solo lettere, cifre, spazi e `- ' . _ @`, quindi "Verbatim (Filippo)" diventa "Verbatim - Filippo";
    - se Teams rimanda al login Microsoft, la riunione non accetta ospiti anonimi.
- **Da fare:**
  - la prova dal vivo con l'account (ammissione, sottotitoli, chat, memoria sotto 1 GB);
  - la prova dal vivo di Zoom e Teams: i selettori cambiano spesso, vanno verificati con `-testBot <link> -botVisible YES`.

## L'idea in breve

Accanto agli appunti senza bot di oggi, Verbatim può **mandare un bot nella call**. È una scelta, non un obbligo: un interruttore per riunione.

- **Bot passivo** (si fa per primo): entra, ascolta, e a fine call Verbatim scrive la nota come sempre. Ma con **i nomi veri e chi parlava quando**, presi dalla piattaforma: niente più voci da indovinare. Può anche andare **al posto tuo**, alle riunioni a cui non puoi andare.
- **Bot attivo** (dopo): una "persona" che segue la riunione e fa domande. Prima in chat, poi forse a voce.

Cosa ci serve davvero dal bot: **il file audio** e **chi parlava quando, con i timestamp**. La trascrizione la facciamo noi, con Parakeet.

## Decisioni prese

- **Dove gira il bot:** sul **proprio server** (il nostro è cappa) oppure con **un clic su un hosting** (tipo PikaPods o Railway).
- **Scartati:** "questo Mac" (il Mac dell'utente ha 8 GB e dovrebbe restare acceso) e **Recall.ai** (servizio a pagamento, non interessa).
- **L'app è open source e non si monetizza:** dare più scelte a chi la usa, ognuno col suo server.
- **Il motore è Attendee** ([attendee-labs/attendee](https://github.com/attendee-labs/attendee)): open source, licenza Elastic 2.0. Si può usare e modificare; è vietato solo rivenderlo come servizio.
- **Per ora non va modificato:** quello che serve c'è già nella sua API.

## Cosa dà Attendee (verificato nei suoi docs)

- Un'**app web Django** in un'immagine Docker, più **Postgres** e **Redis**. Le registrazioni vanno su S3 o Azure; in casa si usa **MinIO**, compatibile S3, con la variabile `AWS_ENDPOINT_URL`.
- **Un bot è un Chrome completo** che apre la call (Meet e Teams); per Zoom usa il Meeting SDK. Consuma circa **150 MB in attesa e 1–1,5 GB in call**. L'immagine è per x86 (amd64).
- **API principali:**
  - `POST /api/v1/bots`: crea il bot, con `meeting_url`, `join_at` (bot programmato), `bot_name`, `bot_image`, `bot_chat_message`, `recording_settings` (anche solo audio).
  - `GET /api/v1/bots/{id}`: lo stato del bot.
  - `GET /api/v1/bots/{id}/recording`: il file della registrazione.
  - `GET /api/v1/bots/{id}/participant_events`: per ogni persona, `join`, `leave`, `speech_start`, `speech_stop`, con nome e `timestamp_ms`. **È il "chi parlava quando".**
  - `GET /api/v1/bots/{id}/participants`, più `chat_messages`, `send_chat_message` e `leave`.
  - Webhook (`bot.state_change`, `participant_events.speech_start_stop`…): non servono, perché le app interrogano il server da sole.
- **Audio separato per persona** in diretta, via websocket (`websocket_settings.per_participant_audio`, PCM a 16 kHz con `participant_uuid`). Per riceverlo serve un piccolo programma nostro sul server. Si fa più avanti.
- **Uscita audio e immagine** (`output_audio`, `output_image`) e voice agent: serviranno per il bot attivo.
- Nel repo ci sono `dev.docker-compose.yaml` e `heroku.yml`, utili come base per il "clic su un hosting".
- Una copia scaricata è in `/private/tmp/claude-501/-Users-filippocappa-Developer-apps-Verbatim/84640d06-55fd-48c1-aad1-42ed0720fa04/scratchpad/dl/attendee` (cartella `docs/`). La scratchpad si può cancellare: se manca, riclonare.

## Limiti da sapere

- **Zoom:** dal 2 marzo 2026 un bot che entra in riunioni di *altri account* deve entrare "per conto" di un utente (token on-behalf), e **non entra finché quell'utente non è nella call**.
  - Su Zoom il bot può andare al posto tuo solo nelle **tue** riunioni; in quelle degli altri deve venire con te.
  - Per le riunioni di altri serve anche che Zoom approvi l'app.
  - Creare l'app è gratis: account sviluppatore e "General app" con Meeting SDK.
  - L'alternativa è Zoom RTMS (un'app dentro il client Zoom, supporto beta in Attendee).
- **Meet e Teams:** il bot entra come ospite e **qualcuno deve ammetterlo**. Su Meet, Google può cambiare la pagina e rompere il bot: aggiornare Attendee spesso.
- **Consenso:** il bot deve presentarsi e dire che registra, con il nome e il messaggio in chat. In UE e in Italia è obbligatorio.
- **Timestamp:** bisogna verificare come si allineano i `timestamp_ms` degli eventi con l'inizio del file registrato.

## Lavoro da fare, in ordine

### 0. Prima, le cose in sospeso (non bot)
- **Voci simili (issue #3):** fatto il 4 dicembre, **non ancora committato**.
  - Cosa è cambiato: `Spectral` in `Shared/Engine/Voices.swift`, il nuovo passo in `MeetingNotes.tellVoicesApart`, un flag in `project.yml`, e le opzioni di debug `-people N` e `-noSentencePrints YES` per `-testMeeting`.
  - Risultati con il numero di persone noto: t1 80→88%, t2 98→100%, t3 72→92%.
  - `MeetingNotes.swift` e `Demo.swift` contengono anche il lavoro di stamattina, ancora da provare (OpenRouter speech, Shortcuts, brief, privacy manifest). Decidere se fare uno o due commit.
- Chiudere #3 con un commento sui risultati e su ciò che resta: indovinare il numero di persone.

### 1. Attendee su cappa
**Chiedere prima di installare qualcosa su cappa.**
- [ ] Docker compose su cappa con Attendee, Postgres, Redis e MinIO (bucket per le registrazioni). Partire da `dev.docker-compose.yaml`.
- [ ] Creare l'account nella dashboard di Attendee e una chiave API.
- [ ] Rendere il server raggiungibile da Mac e iPhone anche fuori casa: Tailscale o dominio con HTTPS. Verificare cosa c'è già su cappa.
- [ ] Trascrizione di Attendee spenta: non serve Deepgram, solo registrazione e eventi.
- **Fatto quando:** `curl` crea un bot e la dashboard lo mostra.

### 2. Prima prova vera, su Meet
- [ ] Filippo crea una call Meet (Mac più iPhone come seconda persona) e ammette il bot.
- [ ] Screenshot di cosa vedono i partecipanti: nome, immagine, messaggio in chat.
- [ ] Scaricare registrazione e `participant_events`, e controllare che "chi parlava quando" torni con l'audio (allineamento dei timestamp).
- **Fatto quando:** da registrazione ed eventi si ricostruisce a mano chi ha detto cosa.

### 3. Verbatim usa il bot
- [ ] **Impostazioni → Bot** (Mac e iPhone): indirizzo del server, chiave (nel portachiavi iCloud), nome del bot, immagine, messaggio in chat. Pulsante "Prova" come per le altre chiavi.
- [ ] **"Manda il bot"** su una riunione del Calendario (usa il link della call e l'ora, con `join_at`) o incollando un link. Scelta: "vieni con me" o "vai al posto mio".
- [ ] Stato del bot nell'app: programmato, in attesa di essere ammesso, in call, finito. Le app interrogano il server; il server non chiama mai il Mac.
- [ ] A fine call: scaricare l'audio, trascriverlo con Parakeet a pezzi come oggi, e dare a ogni frase il nome di chi aveva `speech_start` in quel momento. Senza eventi, si torna a distinguere le voci come oggi.
- [ ] La nota va in iCloud come le altre, con l'origine "bot". Riassunto, Ask e tutto il resto restano uguali. Registrazione tenuta se "Keep the recording" è acceso.
- [ ] Sull'iPhone: "Manda il bot" e lo stato. La nota la scrive il Mac, oppure l'iPhone con Parakeet: da decidere.
- [ ] Un hook di debug per provare senza call, per esempio `-testBot <bot_id>` (scarica e scrive la nota).

### 4. Zoom
- [ ] Filippo crea un account sviluppatore Zoom e una General app con Meeting SDK (gratis).
- [ ] Credenziali in Attendee; prova in una riunione creata da Filippo.
- [ ] Più avanti: token on-behalf e approvazione di Zoom per le riunioni di altri.

### 5. Teams
- [ ] Prova con una call Teams: anche lì il bot va ammesso dalla sala d'attesa.

### 6. Un clic su un hosting
- [ ] Capire quale servizio regge Chrome (circa 1,5 GB per bot, memoria condivisa `/dev/shm`) a un costo basso: PikaPods, Railway, Fly.io, Render, Coolify.
- [ ] Un template pronto: compose o `heroku.yml`, con MinIO o lo storage del servizio.
- [ ] Un pulsante "Deploy" nel README e nei docs.

### 7. Docs (`docs/bot.md`)
- [ ] Cos'è il bot, quando usarlo, cosa vedono gli altri, consenso.
- [ ] Installazione sul proprio server, passo per passo.
- [ ] Il clic sull'hosting.
- [ ] L'app Zoom, passo per passo, con il limite on-behalf spiegato.
- [ ] Il collegamento di Verbatim al server: indirizzo, chiave, Tailscale o HTTPS.

### 8. Più avanti
- [ ] **Audio separato per persona:** un piccolo programma sul server riceve il websocket e salva un file per persona. Sovrapposizioni perfette, e la base per il bot attivo.
- [ ] **Bot attivo, fase 1:** domande in chat. Le prepari prima, oppure Claude le propone durante la call e tu dici sì o no dall'iPhone.
- [ ] **Bot attivo, fase 2:** a voce (`output_audio` e voice agent). Decidere quando parlare è la parte difficile. Costa di più: modello e voce sintetica.

## Domande aperte
- Su cappa c'è già Tailscale o un dominio con HTTPS?
- La nota di un bot "al posto mio" la scrive il Mac, l'iPhone, o il server stesso con un Parakeet suo?
- Nome e immagine del bot di default.
- Una nota con bot e senza bot nella stessa call (Filippo presente): unire le due o tenere solo quella del bot?

## Ricerca di riferimento
- **Claude Duet** (Anthropic, 21 ottobre 2026): agente proattivo tra una riunione e l'altra, non un bot da call.
- **Claude Meetings** (beta, 12 novembre 2026): entra in Google Meet come partecipante, risponde in chat se lo chiami, salva trascrizione e riassunto ma non l'audio. Solo piani Team ed Enterprise.
- **Altri:**
  - Otter: Meeting Agent, risponde a voce.
  - Grok Bot: entra dal link, risponde in chat.
  - Microsoft: Copilot Call Delegation, va alle chiamate Teams al posto tuo.
  - Zoom: avatar AI con la tua faccia e la tua voce.
  - DelegateWorker: fa domande strutturate.
  - Quasi tutti parlano solo se chiamati: parlare al momento sbagliato è il rischio più grande.
- **Fonti:**
  - [Claude Meetings, changelog](https://claude.com/changelog/claude-meetings-beta)
  - [Claude Meetings, guida](https://support.claude.com/en/articles/18325154-use-claude-meetings)
  - [CNBC su Claude Duet](https://www.cnbc.com/2026/10/21/anthropic-preview-of-claude-duet-personal-ai-agent-take-on-muse-dots.html)
  - [MeetingStack, AI che parlano nelle riunioni](https://meetingstack.io/insights/voice-ai-hype-check/)
  - [Attendee, consumo di memoria (issue #667)](https://github.com/attendee-labs/attendee/issues/667)
  - [Zoom, passaggio al token on-behalf](https://developers.zoom.us/blog/transition-to-obf-token-meetingsdk-apps/)
