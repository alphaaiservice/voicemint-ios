# Releasing voicemint-ios

The SDK ships through **Swift Package Manager**: the git tag is the release.
SwiftPM reads `vX.Y.Z` as version `X.Y.Z`.

Nothing is pushed to **CocoaPods trunk**: trunk has been read-only since
2 December 2026 and no longer accepts new podspecs. `VoiceMint.podspec` and
`VoiceMintCore.podspec` stay in the repository and fetch the source at the tag
`v#{s.version}`, so CocoaPods apps (and the React Native / Flutter plugins'
CocoaPods fallback) install them with `:git` + `:tag`. Keep their versions in
step and keep them passing `pod lib lint`.

`.github/workflows/release.yml` runs on the tag: it checks the versions, runs
CI (Linux + macOS, `pod lib lint`), checks the package at the tag with
`swift package describe` and a throwaway consumer package that resolves
`exact: "X.Y.Z"`, and creates the GitHub Release.

voicemint-react-native and voicemint-flutter depend on this repository's tag
(SwiftPM, or CocoaPods `:git`/`:tag`), so tag this repository **before**
releasing them.

## Cut a release

1. Bump the version in **all three** places (the workflow fails if they differ):
   - `VoiceMint.podspec` → `s.version`
   - `VoiceMintCore.podspec` → `s.version`
   - `Sources/VoiceMint/VoiceMintSession.swift` → `VoiceMintSession.version`

   While the major version is 0, a breaking change bumps the minor version.
2. Add a `## X.Y.Z` section at the top of `CHANGELOG.md`. It becomes the
   GitHub Release notes, and the release fails without it.
3. Check locally on a Mac, then merge to `main` through a pull request:

   ```bash
   .github/scripts/release-verify.sh X.Y.Z   # prints the release notes
   swift test
   pod lib lint VoiceMintCore.podspec --allow-warnings
   pod lib lint VoiceMint.podspec --allow-warnings --include-podspecs=VoiceMintCore.podspec
   ```
4. Tag the merged commit on `main` and push the tag (the tag is the
   release):

   ```bash
   git switch main && git pull
   git tag -a vX.Y.Z -m "voicemint-ios X.Y.Z"
   git push origin vX.Y.Z
   ```
Never move or delete a pushed tag: SwiftPM caches and CocoaPods `:tag`
installs point at it. Fix a bad release with the next patch version.

### Dry run

Actions → **Release** → Run workflow, leave **dry_run** ticked: CI (including
`pod lib lint`) and `swift package describe`; no GitHub Release. The
consumer-resolution check only runs on a tag. A manual run on a tag with
**dry_run** unticked creates (or updates) the GitHub Release.

## One-time setup

SwiftPM needs no setup; the Swift Package Index can list the package once it
is submitted at swiftpackageindex.com/add-a-package.

There is no CocoaPods trunk setup any more. If the repository still has a
`cocoapods` environment or a `COCOAPODS_TRUNK_TOKEN` secret, they are unused
and can be deleted (Settings → Environments).
