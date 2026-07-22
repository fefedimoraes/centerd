# BearForge / Hither — Release Distribution Design (path B: free, brew-clean)

**Date:** 2026-07-23
**Status:** Design — awaiting review
**Goal:** Ship Hither under the **BearForge** brand with two install paths — a Homebrew cask
(`brew install --cask bearforge/tap/hither`) and a direct DMG download from the product site —
distributed for **free** (no paid Apple Developer Program), while keeping the source repo private.

---

## 0. The hard constraint (read first)

"Not flagged by macOS security" on a direct download is **only** achievable via Apple
**notarization**, which requires the **Apple Developer Program ($99/yr)** and a **Developer ID**
certificate. We are deliberately choosing **path B (free, self-signed)** instead. Therefore:

- **Brew installs launch clean** — the cask strips the quarantine attribute on install.
- **Direct DMG downloads WILL show Gatekeeper's "Apple could not verify…" block on first launch.**
  The user must go to System Settings → Privacy & Security → **"Open Anyway"** (macOS 15+ removed
  the old right-click→Open shortcut). The landing page must document this clearly.
- The Accessibility TCC grant survives app updates **only while the signing certificate is stable**
  (mint it 10+ years). See `docs/RELEASING.md`.

This design is structured so a later upgrade to **Developer ID + notarization** is additive
(swap one secret, uncomment notarize/staple steps) with no rework. That upgrade resets every
user's Accessibility grant **once** (DR anchor changes from cert-hash to Team ID) — a one-time,
release-noted event.

---

## 1. Repos & identity

| Repo | Visibility | Contents |
|---|---|---|
| `BearForge/hither` | **private** | App source (moved/renamed from `harshalhanda9/hither`) |
| `BearForge/homebrew-tap` | **public** | `Casks/hither.rb` only (formula + SHA; no source) |

- **Bundle id:** stays `com.bearforge.hither` (already correct — no TCC identity change, no re-grant
  from the rebrand itself).
- **Brew command:** `brew install --cask bearforge/tap/hither` (org `BearForge`, tap repo
  `homebrew-tap`, cask `hither`) — the idiomatic Homebrew layout.
- **Rebrand edits:** README badges/links, `docs/RELEASING.md`, and the in-app **`UpdateChecker`
  URL**.
  - ⚠️ **Update-check on a private source repo:** the current `UpdateChecker` hits the GitHub API for
    `harshalhanda9/hither` releases. A private repo's API requires auth, which we must NOT embed in a
    shipped app. **Resolution:** point the update check at a PUBLIC endpoint instead — the public tap
    repo's releases, a public `latest.json` on the product domain, or the public releases location
    (§4). Decide alongside the DMG-hosting choice; both can share one public base URL.

## 2. Signing (free — path B)

- Keep the **self-signed certificate**, minted with **10+ years validity**, stored as the existing
  CI secrets `SELF_SIGNED_CERT_P12` / `SELF_SIGNED_CERT_PASSWORD`.
- **Hardened runtime** stays enabled (already is: `ENABLE_HARDENED_RUNTIME = YES` + `--options
  runtime` at sign time).
- Sign the `.app` (top-level, not `--deep`), then sign the `.dmg` with the same identity.
- **Upgrade seam:** the workflow reads the signing identity from one place; switching to Developer ID
  later = replace the secret + add `notarytool submit --wait` and `stapler staple` steps (kept as
  commented, ready-to-enable blocks).

## 3. DMG packaging (new)

- CI builds Release `.app` → signs it → builds a styled DMG with **`create-dmg`** (Homebrew
  formula): app icon positioned, an **Applications-folder symlink** for drag-install, a background
  image, window size/position. Output: `Hither-<version>.dmg`.
- Sign the DMG with the self-signed cert.
- A local, runnable `scripts/make-dmg.sh` mirrors the CI step so the DMG can be built/verified
  on a dev machine without a full release.

## 4. Hosting the DMG (your domain)

- **Decision (chosen):** host the DMG on the product domain, e.g.
  `https://<DOMAIN>/download/Hither-<version>.dmg`, plus a stable
  `https://<DOMAIN>/download/Hither-latest.dmg`.
- CI uploads the built+signed DMG to an **object store** behind the domain
  (`<OBJECT_STORE>` — e.g. Cloudflare R2 / AWS S3+CloudFront), using upload credentials stored as a
  CI secret. The workflow targets **one env-configurable base URL** so the store is swappable.
- **PLACEHOLDER — you decide:**
  - `<DOMAIN>` — `hitherapp.com` vs `gethither.com` vs other (not yet purchased).
  - `<OBJECT_STORE>` — R2 / S3+CloudFront / other; provides the CI upload creds.
  Until chosen, the CI upload step is **stubbed** with instructions and the base URL is a single
  secret/variable.

## 5. Homebrew cask (`BearForge/homebrew-tap` → `Casks/hither.rb`)

```ruby
cask "hither" do
  version "X.Y.Z"
  sha256 "<dmg-sha256>"

  url "https://<DOMAIN>/download/Hither-#{version}.dmg"
  name "Hither"
  desc "Keyboard-driven macOS window & Space switcher"
  homepage "https://<DOMAIN>"

  depends_on macos: ">= :sonoma"   # deployment target is macOS 14.0

  app "Hither.app"

  # Self-signed (not notarized): strip the quarantine attribute so first launch does not hit
  # Gatekeeper. (Drop this postflight once the app is notarized.)
  postflight do
    system_command "/usr/bin/xattr",
                   args: ["-dr", "com.apple.quarantine", "#{appdir}/Hither.app"]
  end

  uninstall quit: "com.bearforge.hither"

  zap trash: [
    "~/.config/hither",
    "~/Library/Preferences/com.bearforge.hither.plist",
  ]
end
```

- CI bumps `version` + `sha256` on each release (plain clone-edit-commit-push with a PAT to the
  public tap — same mechanism as today, retargeted to `BearForge/homebrew-tap`).
- **One-time tap migration:** create `BearForge/homebrew-tap` with `Casks/hither.rb`; if migrating
  users from the old tap, add a `deprecate!`/redirect in the old cask.

## 6. Landing site (static, on your domain)

- Scaffold `site/`: `index.html` + `style.css` + assets. Sections:
  - **Hero** — BearForge/Hither brand + the nested-windows mark, one-line pitch.
  - **Feature highlights** — app shortcuts, Alt-Tab HUD, Search Switcher, Space/desktop switching.
  - **Screenshots** — placeholders wired for real captures.
  - **Install** — a **Download DMG** button (→ `Hither-latest.dmg`) and the **brew one-liner** with a
    copy-to-clipboard button.
  - **First-launch help** — the "Open Anyway" steps (unavoidable on path B), shown for the DMG path.
- Static output; you deploy the folder to the host behind `<DOMAIN>`. No GitHub Pages required.

## 7. Release flow (end state)

Push `vX.Y.Z` tag →
1. Build Release `.app` (version from tag, build# from run number), sign with self-signed cert.
2. Build styled DMG with `create-dmg`, sign it.
3. Compute SHA-256.
4. Upload DMG to `<OBJECT_STORE>` → available at `https://<DOMAIN>/download/Hither-<version>.dmg`
   (+ update `Hither-latest.dmg`).
5. Create the GitHub release (on the public releases location) with the SHA in the notes.
6. Bump `Casks/hither.rb` in `BearForge/homebrew-tap` (version + SHA).

Users: `brew install --cask bearforge/tap/hither` (clean) **or** download the DMG from the site
(drag to Applications; first launch → "Open Anyway").

---

## 8. Your action items (outside what code can do)

1. **Create the `BearForge` GitHub org**; move/rename `harshalhanda9/hither` → `BearForge/hither`
   (keep private). GitHub 301-redirects old URLs, but update them anyway.
2. **Create `BearForge/homebrew-tap`** (public).
3. **Mint a stable self-signed cert (10+ yr)**; add as `SELF_SIGNED_CERT_P12` /
   `SELF_SIGNED_CERT_PASSWORD` secrets on `BearForge/hither`.
4. **Buy the domain** (`<DOMAIN>`); set up the **object store** (`<OBJECT_STORE>`) + a public
   `download/` path; add upload creds + `UPDATE_HOMEBREW_TAP` PAT as CI secrets.
5. **Deploy `site/`** to the host behind the domain.

## 9. What the implementation will produce (code side)

- Rewritten `.github/workflows/release.yml`: DMG build + sign + upload + notarize-ready seam,
  retargeted to `BearForge/homebrew-tap`.
- `scripts/make-dmg.sh` (+ `create-dmg` config/background asset) — runnable locally.
- `Casks/hither.rb` template (for the public tap).
- `site/` static landing page.
- Rebrand edits: `UpdateChecker` URL (to a public endpoint), README, `docs/RELEASING.md`.

## 10. Explicitly OUT of scope (this pass)

- Apple Developer enrollment / Developer ID / notarization (path A) — deferred, seam left ready.
- The AI feature brainstorm (smarter ranking + NL commands) — separate, paused mid-design.
- Any change to the switching core / settings UI.

## 11. Open decisions blocking full implementation

1. `<DOMAIN>` — which domain.
2. `<OBJECT_STORE>` — which store + creds.
3. Update-check public endpoint (§1) — tap releases vs a `latest.json` on the domain.

Until these land, implementation can still do: `scripts/make-dmg.sh`, the cask template, the `site/`
scaffold, and the parameterized workflow/rebrand edits — with the three values as clearly-marked
configurable placeholders.
