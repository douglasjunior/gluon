# Releasing Gluon

A release is a GitHub Release with a semver tag (`v0.2.0`). Publishing one runs `.github/workflows/release.yml`, which
builds
`Gluon-<version>.dmg`, signs it, notarizes it and attaches the DMG and its `.sha256` to the release. Build details are
in
[BUILDING.md](BUILDING.md#ci-and-releases); why the DMG is signed and notarized is in
[ADR 0023](adr/0023-developer-id-signed-and-notarized.md).

## Releasing

1. Merge the pull requests of the release into `main` and wait for CI (`ci.yml`) to pass there.
2. Publish the release, with the notes in the format of the earlier ones:

   ```bash
   gh release create v0.2.0 --target main --title "Gluon 0.2.0" --notes-file notes.md
   ```

3. Follow the run with `gh run list --limit 5`. The DMG is attached to the release when `Release` finishes.

The workflow can also be started by hand from the Actions tab (`workflow_dispatch`, with a version input); the DMG is
then a
workflow artifact and nothing is published.

**Runtime pre-release.** The slow part (Wine and friends) is a content-addressed pre-release `runtime-<hash12>` that
`release.yml` reuses or builds first, so an app-only release takes minutes and a runtime change about 45 minutes. See
[Prebuilt runtime](BUILDING.md#prebuilt-runtime).

## Signing

Signing is optional. Without the secrets below the DMG is ad-hoc signed, the release notes get a notice saying so, and
macOS makes the user choose **Open Anyway** on first launch. With them the DMG is signed with a Developer ID and
notarized
by Apple, and macOS only asks to confirm opening an app downloaded from the internet.

| Secret | Purpose |
|---|---|
| `CSC_LINK`, `CSC_KEY_PASSWORD` | Developer ID Application certificate: the base64 of the `.p12` and its password |
| `APPLE_ID`, `APPLE_APP_SPECIFIC_PASSWORD`, `APPLE_TEAM_ID` | Notarization: the Apple ID of the developer account, an app-specific password of it and the Team ID |

With `CSC_LINK` set, the workflow imports the `.p12` into a temporary keychain and passes `GLUON_REQUIRE_SIGNING=1`, so
a
published release fails instead of shipping an unsigned DMG (a missing identity or missing notarization credentials is
fatal). The secrets reach only the import step and the build step, and the temporary keychain is deleted at the end of
the
job.

**What is signed.** `components/app/build-app.sh` signs every Mach-O file with the identity, a secure timestamp and the
hardened runtime (`--options runtime`), each with its entitlements:

| Files | Entitlements file | Why |
|---|---|---|
| Every Mach-O of the bundled runtime (Wine, the launcher, DXMT and the rest) | `components/app/Runtime.entitlements`: `allow-jit`, `allow-unsigned-executable-memory`, `disable-executable-page-protection`, `disable-library-validation`, `allow-dyld-environment-variables` | Wine maps Windows code as writable and executable memory; the launcher passes `DYLD_FALLBACK_*` to Wine; Wine loads libraries of other teams (Valve's overlay, the D3DMetal the user imported) |
| The app executable | `components/app/Gluon.entitlements`: `automation.apple-events` | The app asks Steam to quit and reopen |

A runtime copy signed this way (Developer ID, hardened runtime, these entitlements) passes `scripts/smoke.sh`:
`wine cmd /c
ver`, D3D11 via DXMT and D3D12 via D3DMetal.

**What is notarized.** Only the DMG: `package-app.sh` signs it, submits it with `notarytool --wait` (the `notarytool`
log is
printed when Apple rejects it), staples the ticket to it and only then writes the `.sha256`. That is one upload of about
150 MB. The app inside is not stapled; after the user drags it out, Gatekeeper looks up its ticket online.

## Getting the credentials

The certificate is a **Developer ID Application**: it signs an app distributed outside the Mac App Store. The other
kinds do
not fit: Developer ID Installer signs `.pkg` installers, which Gluon does not make; Apple Distribution and Mac Installer
Distribution are for the Mac App Store only; an ad-hoc signature (`-`) has no Team ID, so Gatekeeper asks the user to
override it.

A certificate is two halves: a private key, made on your Mac and never sent anywhere, and the certificate Apple signs
for
that key. The `.p12` joins them, and only the `.p12` is secret.

Done once, on the Mac that keeps the private key, with an Apple Developer Program membership:

1. **Certificate request (CSR).** Open Keychain Access (on macOS 15 and later it lives in
   `/System/Library/CoreServices/Applications/Keychain Access.app`), then Keychain Access > Certificate Assistant >
   Request a Certificate From a Certificate Authority. Fill in your email and a common name for the key (for example
   `Gluon Developer ID`), leave the CA email empty and choose **Saved to disk**. You get
   `CertificateSigningRequest.certSigningRequest`, and the private key stays in the login keychain of this Mac. The CSR
   is
   public.
2. **Certificate.** At developer.apple.com/account/resources/certificates/list: **+** > **Developer ID Application** >
   profile type **G2 Sub-CA (Xcode 11.4.1 or later)** > upload the CSR > Download. Only the Account Holder of the
   membership can create it. The `developerID_application.cer` is public too: it signs only together with the private
   key
   of step 1. If the portal says the account reached its certificate limit, do not revoke a Developer ID that signed
   apps people use.
3. **Install.** On the Mac of step 1, install the **Developer ID - G2** intermediate from apple.com/certificateauthority
   (without it `codesign` does not see the identity), then open the `.cer` into the login keychain.
   `security find-identity -v -p codesigning` lists `Developer ID Application: <name> (<Team ID>)`; the Team ID is the
   value
   between the parentheses.
4. **Export.** In Keychain Access > login > My Certificates, select the certificate (its private key is under it), then
   File > Export Items... as a `.p12` with a password. Keep the file and the password in a password manager, never in
   git:
   without the private key only a new certificate helps.
   `openssl x509 -inform der -in developerID_application.cer -noout
   -dates` shows its validity.
5. **App-specific password.** At account.apple.com > Sign-In and Security > App-Specific Passwords, with two-factor
   authentication on the Apple ID of the membership, create one named for notarization. Apple shows it once: to replace
   it,
   create a new one, update the secret, then revoke the old one.
6. **Secrets.**

   ```bash
   base64 -i DeveloperID.p12 | gh secret set CSC_LINK
   gh secret set CSC_KEY_PASSWORD           # the .p12 password
   gh secret set APPLE_ID                   # the Apple ID of the membership
   gh secret set APPLE_APP_SPECIFIC_PASSWORD
   gh secret set APPLE_TEAM_ID
   ```

The certificate lasts five years. Renew it by repeating steps 1 to 4 and replacing `CSC_LINK` and `CSC_KEY_PASSWORD`;
never
revoke the old one, since revoking stops the installed apps it signed from opening.

## Checking a build

Download the DMG of the release the way a user does (in a browser, so it is quarantined), then:

```bash
codesign -dv --verbose=2 /Applications/Gluon.app      # Team ID, and "runtime" among the flags
spctl --assess -vv --type execute /Applications/Gluon.app   # accepted, source=Notarized Developer ID
spctl --assess -vv --type open --context context:primary-signature Gluon-0.2.0.dmg
xcrun stapler validate Gluon-0.2.0.dmg                # the stapled ticket
```

`package-app.sh` runs the same checks while verifying the DMG. A rejected notarization prints a submission id, and
`xcrun notarytool log <id> --apple-id ... --password ... --team-id ...` shows why.

## On your Mac

With the Developer ID Application identity in the login keychain, `package-app.sh` finds it by `APPLE_TEAM_ID` (or take
it
from `--sign <identity>` or `GLUON_SIGN_IDENTITY`). Export the notarization variables to notarize as well:

```bash
export APPLE_ID=you@example.com
export APPLE_APP_SPECIFIC_PASSWORD=xxxx-xxxx-xxxx-xxxx
export APPLE_TEAM_ID=ABCDE12345
./scripts/package-app.sh --version X.Y.Z
```

Add `--no-notarize` for a quick signed build without the upload. With nothing set, the build is ad hoc, as before; set
`GLUON_REQUIRE_SIGNING=1` to make that an error.
