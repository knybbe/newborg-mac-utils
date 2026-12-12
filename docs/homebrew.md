# Homebrew releases

Newborg Mac Utils can be installed with Homebrew from the tap
[knybbe/homebrew-tap](https://github.com/knybbe/homebrew-tap):

```bash
brew install --cask knybbe/tap/newborg-mac-utils
```

The cask `Casks/newborg-mac-utils.rb` in the tap points at the GitHub release DMG
(`https://github.com/knybbe/newborg-mac-utils/releases/download/<version>/NewborgMacUtils-<version>.dmg`)
and pins its SHA-256. The direct DMG download stays available.

## Release checklist addition

After the GitHub release and the Apple Labs page are updated:

```bash
scripts/bump-cask.sh <version> --dry-run   # downloads the release DMG, verifies its .sha256, shows the cask change
scripts/bump-cask.sh <version>            # commits and pushes the cask to knybbe/homebrew-tap
```

Then check on a Mac: `brew update && brew info --cask knybbe/tap/newborg-mac-utils` shows the new
version, and `brew upgrade --cask newborg-mac-utils` installs it.

The script clones the tap into a temporary directory (or uses `--tap-dir`), refuses to continue if
the downloaded DMG does not match the published `.sha256`, and does nothing if the cask is already
current. It commits with the git identity configured where it runs; set it to
`Kim Nyberg <kny@iki.fi>` if needed. Pushing needs write access to the tap.

No GitHub Actions workflow updates the cask: releases are built and published locally, and the bump
is one command.
