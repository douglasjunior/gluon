# Releasing Gluon

Gluon has two kinds of release, published separately ([ADR 0062](adr/0062-runtimes-and-app-released-separately.md)):

- **App release**, tagged `vX.Y.Z`: `.github/workflows/release.yml` builds `Gluon.dmg` with the Steam tool, signs it,
  notarizes it and attaches the DMG and its `.sha256` to the release. The name is the same in every release, so
  `releases/latest/download/Gluon.dmg` (the README's link) always serves the latest one. The DMG holds no runtime.
- **Runtime release**, tagged `runtime-vX.Y.Z`: `.github/workflows/runtime.yml` builds, signs, notarizes and publishes
  the `cx` and `arm64` runtimes whose inputs changed, and the signed runtime catalog that every installed Gluon.app
  installs its runtimes from ([below](#the-runtime-catalog-key)).

Nothing is built or published on a push to `main`. Build details are in [BUILDING.md](BUILDING.md#ci-and-releases);
why the DMG is signed and notarized is in [ADR 0023](adr/0023-developer-id-signed-and-notarized.md).

## Releasing

Merge the pull requests of the release into `main` and wait for CI (`ci.yml`) to pass there. When the release changes a
runtime and the app needs that runtime, publish the runtime release first and wait for it to finish.

**Runtime release.** Test it first as a pre-release:

1. Publish a pre-release, with notes on what changes for games:

   ```bash
   gh release create runtime-v1.0.0 --target main --prerelease --title "Gluon runtimes 1.0.0" --notes-file notes.md
   ```

2. Follow the run with `gh run list --limit 5`. `Runtime` builds the runtimes whose inputs changed (about an hour for
   `cx` and several for `arm64`; an unchanged one is reused) and attaches the signed `runtimes.json` and `.sig` to the
   pre-release. Installed apps do not see it.
3. Test it through Steam: download the two files and start Gluon.app with
   `GLUON_RUNTIME_CATALOG=<path>/runtimes.json` ([CONFIGURATION.md](CONFIGURATION.md)).
4. Turn the pre-release into a release (`gh release edit runtime-v1.0.0 --prerelease=false --latest=false`). `Runtime`
   runs again, builds nothing and publishes the catalog that installed apps read.

A runtime release can also be published as a release directly, with `--latest=false` instead of `--prerelease`. A
runtime release must never be the repository's latest release, which serves the README's `Gluon.dmg` link. When no
release is marked as the latest, GitHub picks the newest itself, whatever `--latest=false` says, so `release.yml` marks
each app release as the latest; if a runtime release still becomes the latest, `Runtime` refuses it before it builds
anything, and `gh release edit <last app tag> --latest` fixes it. To roll installed apps back to
the runtimes of an earlier runtime release, rerun the `Publish the runtime catalog` job of its run.

**App release.**

1. Publish the release, with the notes in the format of the earlier ones:

   ```bash
   gh release create v0.2.0 --target main --title "Gluon 0.2.0" --notes-file notes.md
   ```

2. Follow the run with `gh run list --limit 5`. The DMG is attached to the release when `Release` finishes, in minutes.

`release.yml` can also be started by hand from the Actions tab (`workflow_dispatch`, with a version input); the DMG is
then a workflow artifact and nothing is published. A manual run of `runtime.yml` builds the missing runtimes as
workflow artifacts and publishes nothing either.

**Runtimes.** Each variant's runtime (Wine and friends) is a content-addressed pre-release
`runtime-<variant>-<hash12>`, so a runtime release reuses every runtime whose inputs did not change. The `arm64`
runtime is built on a macOS 26 runner because it needs macOS 26 ([ADR 0056](adr/0056-native-arm64-variant-with-fex.md)).
See [Published runtimes](BUILDING.md#published-runtimes).

## Signing

Signing the app is optional. Without the secrets below the DMG is ad-hoc signed, the release notes get a notice saying
so, and macOS makes the user choose **Open Anyway** on first launch. With them the DMG is signed with a Developer ID and
notarized by Apple, and macOS only asks to confirm opening an app downloaded from the internet.

Publishing a runtime is not optional about signing: `runtime.yml` publishes only runtimes that are signed and
notarized, because the signature is not an input of the runtime hash, and a runtime published unsigned would stay the
runtime of its hash. That needs every secret below (the profile only for `arm64`). Without them a runtime is built and
uploaded as a workflow artifact, and the catalog job of the runtime release fails. A runtime release publishes what any
other run with the same hash would: the hash covers the build, the
staging, `sign-runtime.sh`, `Runtime.entitlements` and `runtime-artifact.sh` (`pack`), so a change to any of them gets
a hash of its own.

| Secret | Purpose |
|---|---|
| `CSC_LINK`, `CSC_KEY_PASSWORD` | Developer ID Application certificate: the base64 of the `.p12` and its password |
| `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `APPLE_TEAM_ID` | Notarization: the Apple ID of the developer account, an app-specific password of it and the Team ID |
| `GLUON_PROVISIONING_PROFILE_BASE64` | The base64 of the Developer ID provisioning profile of the `arm64` `wine.app` ([below](#the-arm64-wineapp-app-id-and-profile)) |
| `GLUON_CATALOG_SIGNING_KEY` | The runtime catalog's Ed25519 private key, base64 of a raw 32-byte seed ([below](#the-runtime-catalog-key)) |

**Where the secrets go.** In `runtime.yml` nothing secret is present while the runtime builds: the multi-hour build
of third-party code runs with `GLUON_ALLOW_ADHOC_SIGN=1`, and the `arm64` `wine.app` is signed ad hoc. Only after
staging, three steps get secrets, in this order: `scripts/ci-signing.sh import-certificate` puts the `.p12` into a
temporary keychain whose private key cannot be exported and is usable only by `codesign` and Apple's tools, and which
locks again after an hour; `import-profile` (for `arm64`) decodes the profile into `$RUNNER_TEMP` as
`GLUON_PROVISIONING_PROFILE`; `sign-runtime.sh` signs every Mach-O again, checks that none is left with the ad hoc
signature, and notarizes (it fails when the notarization credentials are missing; `--no-notarize` is for local
checks). A step that always runs at the end deletes the keychain, the profile and the decoded certificate. The
`GITHUB_TOKEN` is passed only to the steps that call `gh` (the plan, the re-check and the publish, and in the catalog
job the steps that read the releases and upload the catalog), and the checkout does not keep it in `.git/config`.
`GLUON_CATALOG_SIGNING_KEY` reaches only the catalog job's signing step.

`release.yml` imports the certificate right before it builds the DMG and passes `GLUON_REQUIRE_SIGNING=1`, so a
published release fails instead of shipping an unsigned DMG (a missing identity or missing notarization credentials
is fatal).

**What is signed.** Every Mach-O file is signed with the identity, a secure timestamp and the hardened runtime
(`--options runtime`), each with its entitlements:

| Files | Signed by | Entitlements | Why |
|---|---|---|---|
| The Wine loaders of a runtime: `bin/wine` and `lib/wine/*-unix/wine` | `scripts/sign-runtime.sh` | `components/app/Runtime.entitlements`: `disable-executable-page-protection`, `disable-library-validation`, `allow-dyld-environment-variables` | They map and run Windows code as writable and executable memory (`disable-executable-page-protection` also permits what `allow-jit` and `allow-unsigned-executable-memory` do, so those are not set); Wine loads libraries of other teams (Valve's overlay, the D3DMetal the user imported); the launcher passes `DYLD_*` variables to it |
| Every other Mach-O of a runtime outside `wine.app` (wineserver, DXMT, lsteamclient, the overlay libraries, dylibs) | `scripts/sign-runtime.sh` | none | wineserver runs no guest code, and a library takes the hardened-runtime state of the process that loads it |
| The `arm64` runtime's `wine.app` (bundle id `io.github.douglasjunior.gluon.wine`), signed last, as a bundle, with the profile embedded | `scripts/sign-runtime.sh` (`sign_wine_app`; `build.sh` uses the same function) | `loader/wine_arm64_entitlements.plist` of the patched Wine source (`patches/wine-arm64`) | FEX needs 4 KB pages, an entitlement only the provisioning profile grants; nothing may sign a file inside the bundle afterwards |
| The tool's launcher, `Contents/Resources/tool/gluon` | `components/app/build-app.sh` | `components/app/Launcher.entitlements`: `disable-library-validation`, `allow-dyld-environment-variables` | Steam starts it with its overlay libraries injected, and it passes `DYLD_*` to Wine; it maps no executable memory |
| The tool's enabler, `Contents/Resources/tool/lib/libgluon_enabler.dylib` | `components/app/build-app.sh` | none | A library loaded into Steam, where its own entitlements would not apply |
| The app executable | `components/app/build-app.sh` | `components/app/Gluon.entitlements`: `automation.apple-events` | The app asks Steam to quit and reopen |

A runtime copy signed this way (Developer ID, hardened runtime, these entitlements) passes `scripts/smoke.sh`:
`wine cmd /c ver`, D3D11 via DXMT and D3D12 via D3DMetal.

**What is notarized.** The DMG and each published runtime. `package-app.sh` signs the DMG, submits it with `notarytool --wait`
(the `notarytool` log is printed when Apple rejects it), staples the ticket to it and only then writes the `.sha256`.
The app inside is not stapled; after the user drags it out, Gatekeeper looks up its ticket online.
`scripts/sign-runtime.sh` submits each signed runtime as a zip; a runtime is not a bundle, so there is no ticket to
staple.

## Getting the credentials

The certificate is a **Developer ID Application**: it signs an app distributed outside the Mac App Store. The other
kinds do not fit: Developer ID Installer signs `.pkg` installers, which Gluon does not make; Apple Distribution and Mac
Installer Distribution are for the Mac App Store only; an ad-hoc signature (`-`) has no Team ID, so Gatekeeper asks the
user to override it.

A certificate is two halves: a private key, made on your Mac and never sent anywhere, and the certificate Apple signs
for that key. The `.p12` joins them, and only the `.p12` is secret.

Done once, on the Mac that keeps the private key, with an Apple Developer Program membership:

1. **Certificate request (CSR).** Open Keychain Access (on macOS 15 and later it lives in
   `/System/Library/CoreServices/Applications/Keychain Access.app`), then Keychain Access > Certificate Assistant >
   Request a Certificate From a Certificate Authority. Fill in your email and a common name for the key (for example
   `Gluon Developer ID`), leave the CA email empty and choose **Saved to disk**. You get
   `CertificateSigningRequest.certSigningRequest`, and the private key stays in the login keychain of this Mac. The CSR
   is public.
2. **Certificate.** At developer.apple.com/account/resources/certificates/list: **+** > **Developer ID Application** >
   profile type **G2 Sub-CA (Xcode 11.4.1 or later)** > upload the CSR > Download. Only the Account Holder of the
   membership can create it. The `developerID_application.cer` is public too: it signs only together with the private
   key of step 1. If the portal says the account reached its certificate limit, do not revoke a Developer ID that signed
   apps people use.
3. **Install.** On the Mac of step 1, install the **Developer ID - G2** intermediate from apple.com/certificateauthority
   (without it `codesign` does not see the identity), then open the `.cer` into the login keychain.
   `security find-identity -v -p codesigning` lists `Developer ID Application: <name> (<Team ID>)`; the Team ID is the
   value between the parentheses.
4. **Export.** In Keychain Access > login > My Certificates, select the certificate (its private key is under it), then
   File > Export Items... as a `.p12` with a password. Keep the file and the password in a password manager, never in
   git: without the private key only a new certificate helps.
   `openssl x509 -inform der -in developerID_application.cer -noout -dates` shows its validity.
5. **App-specific password.** At account.apple.com > Sign-In and Security > App-Specific Passwords, with two-factor
   authentication on the Apple ID of the membership, create one named for notarization. Apple shows it once: to replace
   it, create a new one, update the secret, then revoke the old one.
6. **Secrets.**

   ```bash
   base64 -i DeveloperID.p12 | gh secret set CSC_LINK
   gh secret set CSC_KEY_PASSWORD           # the .p12 password
   gh secret set APPLE_ID                   # the Apple ID of the membership
   gh secret set APPLE_APP_SPECIFIC_PASSWORD
   gh secret set APPLE_TEAM_ID
   ```

The certificate lasts five years. Renew it by repeating steps 1 to 4 and replacing `CSC_LINK` and `CSC_KEY_PASSWORD`;
never revoke the old one, since revoking stops the installed apps it signed from opening.

## The runtime catalog key

Gluon.app trusts a runtime catalog only when its signature matches the Ed25519 public key built into the app
(`CatalogPublicKey.embedded` in `components/app/Sources/GluonCore/Domain/CatalogPublicKey.swift`), and installs only
runtimes signed by the Apple team of its own signature. The catalog job of `runtime.yml` signs with the private half,
the secret `GLUON_CATALOG_SIGNING_KEY`, and checks the result against the embedded key before it uploads, so a secret
that does not match the app fails the job instead of publishing a catalog no Gluon trusts. Format, job and development
override: [BUILDING.md](BUILDING.md#runtime-catalog); why: [ADR 0057](adr/0057-downloaded-runtimes-and-per-game-variant.md).

Done once, on a trusted Mac:

```bash
./scripts/sign-catalog.sh keygen ~/gluon-catalog.seed     # prints the public key; the seed file is mode 600
gh secret set GLUON_CATALOG_SIGNING_KEY < ~/gluon-catalog.seed
```

Put the printed public key into `CatalogPublicKey.embedded`, merge it, and keep the seed file in a password manager,
then delete it. **Rotating the key is an app release:** the apps already installed trust only the key they were built
with. Replace the secret when the pull request with the new public key merges (the catalog job checks the two
against each other), then release Gluon. Installed apps refuse the catalogs signed with the new key and keep the one
they cached until their users update Gluon.

## The arm64 wine.app App ID and profile

The `arm64` runtime's `wine.app` needs a Developer ID provisioning profile for its own App ID. Done once, by the Account
Holder or an Admin of the membership, at developer.apple.com/account/resources:

1. **App ID.** Identifiers > **+** > **App IDs** > type **App**. Description `Gluon Wine`, Bundle ID **Explicit**:
   `io.github.douglasjunior.gluon.wine`. Under Capabilities (or Additional Capabilities), enable **Cross-Architecture
   Support** (`com.apple.developer.cross-architecture-support`), then Continue and Register.
2. **Profile.** Profiles > **+** > under Distribution, **Developer ID** > App ID `io.github.douglasjunior.gluon.wine` >
   the Developer ID Application certificate that signs the releases (the one in `CSC_LINK`) > name it
   `Gluon Wine Developer ID` > Generate > Download. A profile is tied to that certificate: renewing the certificate means
   generating the profile again.
3. **Secret.**

   ```bash
   base64 -i Gluon_Wine_Developer_ID.provisionprofile | gh secret set GLUON_PROVISIONING_PROFILE_BASE64
   ```

To build the `arm64` runtime on your Mac, point `GLUON_PROVISIONING_PROFILE` at the downloaded profile, with the
certificate's identity in the login keychain ([BUILDING.md](BUILDING.md#signing-the-arm64-wineapp)).

## Checking a build

Download the DMG of the release the way a user does (in a browser, so it is quarantined), then:

```bash
codesign -dv --verbose=2 /Applications/Gluon.app      # Team ID, and "runtime" among the flags
spctl --assess -vv --type execute /Applications/Gluon.app   # accepted, source=Notarized Developer ID
spctl --assess -vv --type open --context context:primary-signature Gluon.dmg
xcrun stapler validate Gluon.dmg                # the stapled ticket
```

`package-app.sh` runs the same checks while verifying the DMG. A rejected notarization prints a submission id, and
`xcrun notarytool log <id> --apple-id ... --password ... --team-id ...` shows why.

## On your Mac

With the Developer ID Application identity in the login keychain, `package-app.sh` finds it by `APPLE_TEAM_ID` (or take
it from `--sign <identity>` or `GLUON_SIGN_IDENTITY`). Export the notarization variables to notarize as well:

```bash
export APPLE_ID=you@example.com
export APPLE_APP_SPECIFIC_PASSWORD=xxxx-xxxx-xxxx-xxxx
export APPLE_TEAM_ID=ABCDE12345
./scripts/package-app.sh --version X.Y.Z
```

To sign and notarize a runtime by hand: `scripts/stage-runtime.sh
--variant=<variant>`, then `scripts/sign-runtime.sh build/runtime-stage/<variant>/runtime` (with
`GLUON_PROVISIONING_PROFILE` for `arm64`). It needs the notarization variables above; `--no-notarize` signs only, and
that runtime must not be published.

Add `--no-notarize` for a quick signed build without the upload. With nothing set, the build is ad hoc; set
`GLUON_REQUIRE_SIGNING=1` to make that an error.
