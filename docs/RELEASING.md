# Releasing Hither

How a release ships, and the constraints that come from distributing a self-signed app whose
Accessibility grant is anchored to the signing certificate.

## Pipeline

Pushing a tag matching `v*.*.*` triggers `.github/workflows/release.yml`, which:

1. Builds the `Hither` scheme in Release with `MARKETING_VERSION` derived from the tag
   (`v0.2.0` → `0.2.0`) and `CURRENT_PROJECT_VERSION` from the CI run number, with Xcode
   signing disabled.
2. Signs the bundle with the self-signed certificate (hardened runtime enabled).
3. Zips the app (`Hither.app` → `hither-<version>.zip`) with `ditto` and computes its SHA-256.
4. Creates the GitHub release with the zip attached and the SHA-256 in the release notes.
5. Bumps `Casks/hither.rb` in `harshalhanda9/homebrew-tap` to the new version + SHA-256
   (plain clone-edit-commit-push using the `UPDATE_HOMEBREW_TAP` PAT).

When bumping the release version, also update `MARKETING_VERSION` in
`Hither.xcodeproj/project.pbxproj` (both configurations) to match the new tag. CI overrides
it, but from-source builds report it, and the in-app update check compares it against the
latest release — a stale-high value silently disables update notices for those builds.

## Rebrand release (0.2.0) checklist

The centerd → Hither rebrand ships as 0.2.0. One-time steps, in order:

1. **Rename the GitHub repo** to `hither` (or the chosen repo name). GitHub 301-redirects
   the old `harshalhanda9/hither` URLs, so existing links, clones, and the release workflow
   keep working — but update them anyway (README badges/links, this doc).
2. **Update the `UpdateChecker` URL** after the rename so the in-app check hits the new
   repo path directly instead of riding the redirect.
3. **Migrate the tap** (`harshalhanda9/homebrew-tap`), manually and once: add `Casks/hither.rb`
   (pointing at the `hither-<version>.zip` asset), and deprecate `Casks/centerd.rb` with a
   `deprecate!` message directing users to `hither`. The release workflow only bumps
   `Casks/hither.rb`, so this must land before the 0.2.0 tag is pushed.
4. **Call out the Accessibility re-grant in the release notes.** The bundle identifier
   changed (`com.fefedimoraes.centerd` → `com.bearforge.hither`), so TCC treats Hither as a
   new app: every user must re-grant Accessibility in System Settings → Privacy & Security
   after updating. This is expected and accepted — but it must be prominent in the notes.
5. **Migrations ship in-app** (nothing to do at release time): on first launch Hither copies
   `~/.config/centerd/config.json` → `~/.config/hither/config.json` (if the new path is
   missing) and copies `centerd.*` UserDefaults keys to `hither.*` (old values are left in
   place in both cases).

## Certificate lifecycle

The signing identity is a self-signed certificate stored in repository secrets:

- `SELF_SIGNED_CERT_P12` — the base64-encoded `.p12`.
- `SELF_SIGNED_CERT_PASSWORD` — its import password.

**Rotating or replacing this certificate resets every user's Accessibility grant.** TCC
anchors the grant to the app's designated requirement, and for a self-signed app that
requirement pins the certificate itself (see TN3127); a build signed with a different cert no
longer satisfies it, so on the next update macOS silently treats Hither as untrusted until
the user re-grants Accessibility. Consequences:

- Mint replacement certificates with **10+ years validity** so rotation is rare.
- When rotation is unavoidable, **call it out prominently in the release notes**: users must
  remove and re-add Hither in System Settings → Privacy & Security → Accessibility.

To confirm what the designated requirement pins, inspect a signed build:

```sh
codesign -d -r- Hither.app
```

For the current setup the output pins the self-signed certificate (its hash / anchor), which
is exactly why cert changes invalidate the grant.

## Long-term recommendation

Move to a **Developer ID certificate + notarization** (hardened runtime is already enabled).
That would:

- Remove the macOS 15+ Gatekeeper friction for direct downloads (no "Open Anyway" dance) and
  let the cask drop its quarantine-stripping postflight.
- Make the designated requirement anchor to the **Team ID** instead of one certificate, so
  TCC grants survive certificate renewal.
