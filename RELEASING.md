# Releasing voicemint-ios

The SDK ships two ways from the same tag:

- **Swift Package Manager**: the git tag is the release. SwiftPM reads
  `vX.Y.Z` as version `X.Y.Z`.
- **CocoaPods trunk**: `VoiceMintCore` and `VoiceMint` (which depends on
  `VoiceMintCore` at the same version). Both podspecs fetch the source at the
  tag `v#{s.version}`.

`.github/workflows/release.yml` runs on the tag: it checks the versions, runs
CI (Linux + macOS, `pod lib lint`), checks the package at the tag with
`swift package describe` and a throwaway consumer package that resolves
`exact: "X.Y.Z"`, pushes `VoiceMintCore` then `VoiceMint` to trunk and creates
the GitHub Release.

voicemint-react-native and voicemint-flutter depend on the `VoiceMint` pod, so
release this repository **before** them.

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
4. Tag the merged commit on `main` and push the tag:

   ```bash
   git switch main && git pull
   git tag -a vX.Y.Z -m "voicemint-ios X.Y.Z"
   git push origin vX.Y.Z
   ```
5. Approve the `cocoapods` environment deployment if it has required
   reviewers.

Never move or delete a pushed tag: SwiftPM caches and CocoaPods specs point at
it. Fix a bad release with the next patch version.

### Dry run

Actions → **Release** → Run workflow, leave **dry_run** ticked: CI (including
`pod lib lint`) and `swift package describe`; nothing pushed to trunk. The
consumer-resolution check only runs on a tag. A manual run on a tag with
**dry_run** unticked publishes (pods already on trunk at that version are
skipped).

## One-time setup

### CocoaPods trunk

1. Register a trunk session for the company address (confirm the e-mail link):

   ```bash
   pod trunk register developers@alphaaiservice.com "Alpha AI Service Pvt Ltd" --description="voicemint-ios CI"
   ```
2. The first push of a pod name makes that session its owner. To let the
   workflow push, copy the session token from `~/.netrc`
   (`machine trunk.cocoapods.org … password <token>`) into the
   `COCOAPODS_TRUNK_TOKEN` secret. Trunk tokens last about 4 months: when
   pushes start failing with an auth error, register again and replace the
   secret.
3. Add other maintainers with `pod trunk add-owner VoiceMint <email>` (and
   `VoiceMintCore`).

### GitHub (repository settings)

- **Environments → New environment → `cocoapods`**. Recommended: required
  reviewers, and deployment tags limited to `v*`.
- Environment secret `COCOAPODS_TRUNK_TOKEN` (see above).

SwiftPM needs no setup; the Swift Package Index can list the package once it
is submitted at swiftpackageindex.com/add-a-package.
