# Release firmate, notarizzate e distribuite

Le release ufficiali sono firmate con un certificato **Developer ID Application**, con l'hardened runtime e gli
entitlements di `Resources/RedOS.entitlements`. Apple le notarizza, e il ticket viene graffettato (stapled) su app e DMG.
Così RedOS si apre con un doppio clic, senza passare da "Apri comunque".

**Senza Developer ID** il workflow di release pubblica una *release sorgente*: solo il tag e le note, dopo aver
verificato che l'app si costruisce e parte. `docs/install.sh` costruisce quel tag sul Mac di chi installa, e
un'app costruita sul Mac dove gira non ha l'attributo di quarantena, quindi si apre senza notarizzazione. Non
serve nessun secret: per pubblicare basta aggiornare `VERSION` e avviare il workflow. Quando aggiungi i secret
qui sotto, le release successive diventano notarizzate da sole.

Lo sviluppo locale non cambia. `make run` e `make install` usano ancora l'identità autoprodotta
"RedOS Development" (`make cert`), senza hardened runtime né notarizzazione.

## Cosa devi fare tu (una volta)

Nessuno di questi passi si può automatizzare dal repository. Riguardano il tuo account Apple, il tuo
Portachiavi e i secret del repository.

1. **Iscriviti all'Apple Developer Program** su <https://developer.apple.com/programs/enroll/>. Costa 99 USD
   all'anno, come persona fisica o come organizzazione (per un'organizzazione serve il D-U-N-S). Il certificato
   Developer ID lo può creare solo l'Account Holder.
2. **Crea il certificato Developer ID Application**.
   1. Sul Mac apri Accesso Portachiavi → Assistente Certificato → *Richiedi un certificato da un'autorità di
      certificazione*. Metti la tua email, scegli "Salvato su disco" e otterrai un file `.certSigningRequest`.
   2. Su <https://developer.apple.com/account/resources/certificates/add> scegli **Developer ID Application**,
      profilo **G2 Sub-CA**, e carica il CSR.
   3. Scarica il `.cer` e aprilo con un doppio clic: finisce nel Portachiavi *login* insieme alla chiave privata.

   Se il Mac è gestito da Intune e il Portachiavi è limitato, fai questo passo su un Mac dove puoi farlo, oppure
   chiedi all'IT.
3. **Esporta il `.p12`**. In Accesso Portachiavi → login → I miei certificati, fai clic destro su
   "Developer ID Application: … (TEAMID)" → Esporta, in formato `.p12`, con una password robusta. Esporta
   **solo** quella identità.
4. **Crea una API key di App Store Connect** per notarytool.
   1. Vai su <https://appstoreconnect.apple.com/access/integrations/api> → Team Keys → **+**, con ruolo
      **Developer** (basta per notarizzare).
   2. Scarica `AuthKey_XXXXXXXXXX.p8`: si può scaricare **una volta sola**, conservalo in un posto sicuro.
   3. Annota il **Key ID** (10 caratteri) e l'**Issuer ID** (un UUID, sopra l'elenco delle chiavi).
5. **Carica i secret** su GitHub, dalla cartella del repository, con `gh` autenticato:

   ```bash
   scripts/setup-release-secrets.sh DeveloperID.p12 AuthKey_XXXXXXXXXX.p8 ISSUER_ID
   ```

   Lo script chiede la password del `.p12` e non la scrive da nessuna parte. Se non gli passi un file di chiave
   Sparkle, esporta quella che c'è già nel Portachiavi (account `redos`). Usa sempre la stessa chiave: le copie
   installate accettano solo aggiornamenti firmati con quella.
6. **Togli i vecchi secret** del certificato autoprodotto, che non servono più:
   `gh secret delete REDOS_CERT_P12` e `gh secret delete REDOS_CERT_PASSWORD`.

### Nomi dei secret

| Secret | Contenuto |
|---|---|
| `DEVELOPER_ID_P12` | il `.p12` del certificato Developer ID Application, in base64 |
| `DEVELOPER_ID_P12_PASSWORD` | la password del `.p12` |
| `NOTARY_API_KEY` | il contenuto del file `AuthKey_XXXXXXXXXX.p8` |
| `NOTARY_API_KEY_ID` | il Key ID della API key |
| `NOTARY_API_ISSUER_ID` | l'Issuer ID di App Store Connect |
| `SPARKLE_ED_KEY` | la chiave privata EdDSA di Sparkle (la stessa di sempre) |
| `HOMEBREW_TAP_TOKEN` | facoltativo: un token con permesso di scrittura sul solo repository del tap |

### Installer da una riga e tap Homebrew

7. **GitHub Pages** per `docs/install.sh`: in Settings → Pages del repository scegli *Deploy from a branch*,
   branch `main`, cartella `/docs`. Lo script sarà su `https://carassale.github.io/redos/install.sh`.
   Lo script installa solo release che hanno `SHA256SUMS` e sono notarizzate: funziona dalla prima release fatta
   con questo workflow, non con la v0.26.0.
8. **Tap Homebrew**: crea il repository `Carassale/homebrew-redos` e il secret `HOMEBREW_TAP_TOKEN`, come
   spiegato in [packaging/homebrew/README.md](../packaging/homebrew/README.md).

## Fare una release

1. Aggiorna `VERSION`, fai il commit e il push su main.
2. Lancia: `gh workflow run release.yml -f channel=beta` (oppure `stable`).

   Il workflow fa nell'ordine:
   1. Firma Sparkle dall'interno verso l'esterno (`Autoupdate`, `Updater.app`, il framework) e poi l'app, con
      `--options runtime --timestamp` e gli entitlements.
   2. Notarizza l'app (`xcrun notarytool submit --wait`), la graffetta e la verifica con `spctl`.
   3. Prepara lo zip per Sparkle e il DMG.
   4. Firma il DMG, lo notarizza e lo graffetta.
   5. Scrive `SHA256SUMS` per zip e DMG.
   6. Pubblica zip, DMG e `SHA256SUMS`. `scripts/publish.sh` si rifiuta di pubblicare un DMG o uno zip senza
      ticket, o che non corrisponde a `SHA256SUMS`.
   7. Aggiorna versione e sha256 del cask nel tap, se c'è il secret `HOMEBREW_TAP_TOKEN`.

In locale, con il certificato nel Portachiavi e le variabili `NOTARY_KEY_FILE`, `NOTARY_KEY_ID` e
`NOTARY_ISSUER`, basta `make release`. `make release NOTARIZE=0` serve solo per una prova e non va pubblicato.

## Cosa cambia per chi ha già RedOS installato

- **Aggiornamenti**: Sparkle accetta il passaggio dal certificato autoprodotto al Developer ID, perché la firma
  EdDSA dell'aggiornamento resta la stessa. Non cambiare nello stesso momento anche la chiave Sparkle.
- **Permessi**: macOS lega Accessibilità, Registrazione schermo, Microfono e gli altri permessi alla firma
  dell'app. Dopo il primo aggiornamento firmato con Developer ID vanno concessi di nuovo, una volta sola.
  Scrivilo nelle note della release.
- **Portachiavi**: alla prima lettura delle chiavi API, macOS può chiedere una volta se consentire l'accesso
  alla nuova app.

## Entitlements

`Resources/RedOS.entitlements` contiene solo quello che l'hardened runtime richiede per le funzioni di RedOS:

- microfono (`com.apple.security.device.audio-input`);
- Apple Events (`com.apple.security.automation.apple-events`);
- calendari e promemoria (`com.apple.security.personal-information.calendars`).

L'app non è sandboxed e non chiede eccezioni dell'hardened runtime (JIT, memoria non firmata, librerie di
terzi).
