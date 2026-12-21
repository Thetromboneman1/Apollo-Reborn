# Cloud phone builds (no Mac)

Builds, signs and publishes Apollo for the owner's iPhone entirely in the
cloud. A Claude cloud session (or the Actions page) asks for a build; GitHub's
Mac runners build it; a cloud-only signing certificate signs it; an install
page on Cloudflare serves it. CornMB is not involved.

| Piece | Where | What it does |
|---|---|---|
| `.github/workflows/phone-build.yml` | GitHub Actions | Build (reuses `build-ipa.yml`), sign, publish |
| `scripts/cloud/asc_signing.py` | runner | Creates/renews the certificate and profile through the App Store Connect API |
| `scripts/cloud/apollo_ota.py` | runner | Deploys the `apollo-ota` worker, protects it with Access, uploads the IPA |
| `cloud/apollo-ota/worker.js` | Cloudflare | The install page, same design as `facebook-ota` |
| `Apollo Cloud` vault | 1Password | Every secret; only the build's service account can open it |
| `.github/workflows/sign-ipa.yml` | GitHub Actions | Signs any IPA from a link and publishes it in its own slot on the same page |
| `scripts/cloud/fetch_ipa.py` | runner | Downloads that IPA (direct or Google Drive link) without logging the link |
| `scripts/cloud/add_tweaks.py` | runner | Builds the IPA's tweaks (`cloud/tweaks/`) and injects them before signing |
| `scripts/cloud/sealed_link.py` | runner / session | Encrypts the link for the request file; only the vault's `Sign IPA Key` opens it |
| `.github/workflows/boneman-upstream-sync.yml` | GitHub Actions | Merges upstream main and every open upstream PR into a fork PR |

## One-time setup (all from an iPhone)

### Part 1: Apple (appstoreconnect.apple.com, in Safari)

1. If App Store Connect shows an agreement banner, accept it at
   developer.apple.com/account (Account Holder only). No banner there means
   nothing is pending.
2. Users and Access, then the **Integrations** tab.
3. **App Store Connect API**, then **Team Keys**. Tap **Request Access** if
   it's offered and accept.
4. **+** (Generate API Key). Name `Apollo Cloud Signing`, Access **Admin**,
   **Generate**.
5. Note the **Issuer ID** (above the table) and the key's **Key ID** (10
   characters).
6. **Download** the key (`AuthKey_XXXXXXXXXX.p8`). Apple allows one download.

### Part 2: 1Password app

7. New vault named exactly `Apollo Cloud`.
8. In it, an **API Credential** titled `ASC API Key`: **username** = Key ID; a
   text field labelled `Issuer ID`; **attach** the `.p8` file.
9. Delete the `.p8` from Files.

### Part 3: 1Password.com (Safari; service accounts can't be made in the app)

10. Developer, then Directory, then **Service Account**. Name it
    `Apollo Cloud GitHub`.
11. Give it the `Apollo Cloud` vault only, with **Read** and **Write**. Tap
    outside the permissions box before saving (it can otherwise save as
    read-only; permissions can't be changed afterwards).
12. Copy the token (shown once) and keep a copy in 1Password.

### Part 4: GitHub (Safari; the GitHub app can't edit secrets)

13. github.com/Thetromboneman1/Apollo-Reborn, then Settings, then Secrets
    and variables, then Actions, then **New repository secret**.
14. Name `OP_CLOUD_SIGNING_TOKEN`, value: the token from step 12.
15. Actions tab, then **Boneman Upstream Sync**, then **Enable workflow** (it
    was switched off on 2026-12-14; it no longer has a daily schedule, so it
    only runs when asked).

### Part 5: Cloudflare (dash.cloudflare.com, in Safari)

16. My Profile, then API Tokens, then Create Token, then **Custom token**,
    with these **Account** permissions: Workers Scripts: Edit, Workers KV
    Storage: Edit, Access: Apps and Policies: Edit.
17. Save it in the `Apollo Cloud` vault as an **API Credential** titled
    `Cloudflare API Token` (token in **credential**). Any single item whose
    title contains "Cloudflare" also works.

Every Phone build first runs a one-minute setup check (`scripts/cloud/check_setup.py`):
it opens the vault and proves write access, signs in to App Store Connect and
tests the Cloudflare token, so a missing key fails before the 40-minute build.

The first run then does the rest by itself:

- creates the Apple Development certificate (saved as `Signing Certificate`
  in the vault before anything else happens);
- creates the `Apollo Cloud` development profile, copying the app ID and
  devices of the profile the Mac-signed builds used (UUID starting
  `952abaf9`, falling back to the widest active profile covering Apollo), so
  the build has the same identity and installs over the existing app with its
  data;
- creates the `apollo-ota` KV namespace, an upload token (saved as
  `Apollo OTA`), deploys the worker, and puts `/install` behind Cloudflare
  Access with the same sign-in rules as the `facebook-ota` page.

## Asking for a build

From a Claude cloud session, on the session's own branch:

| Want | Commit and push |
|---|---|
| Phone build of this branch | a change to `.github/cloud-requests/phone-build.json` |
| Upstream sync (main + every open upstream PR) | a change to `.github/cloud-requests/upstream-sync.json` |
| Sign another IPA (e.g. X) | a change to `.github/cloud-requests/sign-ipa.json` |

Pushes to `main` never trigger either. Example request file:

```json
{"requested_at": "2026-12-20T19:00:00Z", "note": "Upstream refresh, build 398"}
```

The `note` appears on the install page. Or run either workflow from the
Actions tab (website or GitHub app).

Typical refresh: request an upstream sync, wait for its fork PR
(`Thetromboneman1/all-open-upstream-prs-…`), resolve any conflicts there or on
a session branch merged from it, then request a phone build of that branch.

When it finishes, the run's summary shows the install page,
`https://apollo-ota.<your-workers-subdomain>.workers.dev/install`, and the
lifecycle email arrives. The address stays the same for every build. On the
iPhone: open it in Safari, sign in through Cloudflare Access, tap
**Install Apollo**. Install buttons last 2 hours; reload for fresh ones.

## Signing another IPA

`Sign IPA` signs an IPA that wasn't built here with the same certificate and
profile, then publishes it on the same install page in its own slot, so
Apollo stays there too.

The download link never goes into this public repo or its logs. The runner
keeps an X25519 key, `Sign IPA Key`, in the `Apollo Cloud` vault, and the
request file carries the link encrypted with its public half
(`scripts/cloud/sealed_link.py`):

1. Push a request with no link. The run creates the key if needed, signs
   nothing, and shows the public key as a "Sign IPA public key" notice and in
   its summary. The key stays the same, so this is needed once.
2. Seal the link (anywhere with Python `cryptography`):
   `echo '<link>' | python3 scripts/cloud/sealed_link.py seal --pubkey <key>`
3. Push a request with the result:

```json
{"requested_at": "2026-12-21T01:10:00Z", "url_sealed": "v1.…",
 "slug": "x", "title": "X", "note": "X 12.53 with NeoFreeBird"}
```

- The link is a direct https link, or a Google Drive file shared as "Anyone
  with the link". Run workflow (once this is on main) also takes a plain
  link in its form; the run masks it in the log.
- `slug`: the page slot (`x` is kept on every deploy; another slug lasts
  until the next publish elsewhere). `apollo` is refused: it's Phone build's.
- `worker`: the install worker to publish to (default `apollo-ota`). X uses
  its own, `x-install-ota` (its own page, KV namespace and 1Password state
  item `Apollo OTA (x-install-ota)`). Every publish then downloads the build
  back through the install link, the way an iPhone does, and fails unless
  every byte matches the signed IPA.
- Tweaks: before signing, `scripts/cloud/add_tweaks.py` builds and injects
  the tweaks under `cloud/tweaks/` that `cloud/tweaks/auto.json` lists for
  the IPA's bundle ID, plus any named in the request (`"tweaks": [...]`).
  Every X build (`com.atebits.Tweetie2`) always gets `x-share-media`: post
  links X shares or copies become `d.fixupx.com` links, so Messages shows only
  the picture or video, not x.com's "Name (@handle) / N likes · N replies"
  caption and X's own link card. It also always gets `x-video-hold-download`:
  pressing and holding a video (full screen or in the timeline) opens
  NeoFreeBird's download menu, as its ••• menu does, in place of X's
  fast-forward; if the post can't be found X's own behaviour runs.
- The IPA keeps its bundle ID. iOS won't install it over an App Store copy of
  the same app (a different team signed that one): delete the App Store app
  first. Entitlements come from the wildcard profile, so app groups, push
  and iCloud aren't available; extensions that rely on an app group may not
  share data with the app.

## Renewal and limits

- The certificate is renewed 30 days before it expires, the profile 14 days
  before, or when the device list changes. Nothing to do by hand.
- Registering a new device: add it at developer.apple.com (Devices) and to
  the Mac profile, or remove that profile so every enabled device is used.
- Profiles with an explicit app ID aren't copied yet (one wildcard profile
  covers the app and all its extensions); the run stops with an explanation.
- The build uses GitHub's Xcode 26.0.1 and the pinned iOS 26.0 SDK (iOS 14
  floor), the same as CI and releases. Private iOS 27 SDK builds still need
  a Mac.
- Actions logs are public on this fork. The scripts print no secrets, device
  names or UDIDs, and the signing keychain and files are deleted at the end
  of every run.

## Tests

`tests/cloud_signing_test.py`, `tests/apollo_ota_publish_test.py` (fake Apple,
1Password and Cloudflare) and `tests/apollo_ota_worker_test.mjs` (Node, fake
KV and Access) run in `scripts/validate-downstream.sh`.
