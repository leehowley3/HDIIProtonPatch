# Helldivers 2 Proton Fix

Helldivers 2 currently only works on Linux with **Proton 11.0-2e**, and Steam no
longer offers that version. This installs it and sets Helldivers 2 to use it.

## For players (Steam Deck or any Linux PC)

1. On a Steam Deck, switch to **Desktop Mode** (Steam button > Power > Switch to Desktop).
2. Download **HD2-Proton-Fix.desktop** from the
   [latest release](https://github.com/leehowley3/HDIIProtonPatch/releases/latest).
3. Open your Downloads folder and double-click it. If you're asked whether to
   trust or run it, choose **Continue** / **Execute**.
4. Follow the pop-ups. Steam will close and reopen by itself. On a Steam Deck
   you'll be offered a button to go back to Gaming Mode.

Running it again is safe: it only fixes what's missing.

## For the maintainer: publishing

1. `./make-tarball.sh` packages your working `compatibilitytools.d/Proton-11.0-2e`
   into `dist/Proton-11.0-2e.tar.xz` and writes its checksum into `hd2-proton-fix.sh`.
2. Push the repo, then create a release with the tag **`Proton-11.0-2e`** and attach
   `dist/Proton-11.0-2e.tar.xz` and `HD2-Proton-Fix.desktop`.

The `.desktop` launcher always fetches `hd2-proton-fix.sh` from the `main` branch,
so script fixes reach players without a new release.
