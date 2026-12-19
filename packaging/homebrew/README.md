# Homebrew tap

`Casks/redos.rb` is the cask for the tap **Carassale/homebrew-redos**. The tap is a separate repository, so you
create it once by hand. After that the release workflow keeps it up to date.

## Setup (once)

1. Create the public repository `Carassale/homebrew-redos` on GitHub, with no template.
2. Copy `packaging/homebrew/Casks/redos.rb` into it as `Casks/redos.rb`, and add a short README.
3. Create a fine-grained token with access to `Carassale/homebrew-redos` only and the **Contents: read and
   write** permission. Then save it as a secret of the main repository:

   ```bash
   gh secret set HOMEBREW_TAP_TOKEN --repo Carassale/redos
   ```

From then on, every release workflow writes the new version and the dmg's SHA-256 into the tap
(`scripts/update-cask.sh`). Until the secret exists, that step is skipped.

## Users

```bash
brew install --cask carassale/redos/redos
```

The app updates itself with Sparkle (`auto_updates true`), so `brew upgrade` leaves it alone unless you pass
`--greedy`.

## Checking a change to the cask

```bash
brew tap carassale/redos
brew audit --cask --online carassale/redos/redos
brew install --cask carassale/redos/redos
```
