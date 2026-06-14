# Zoojoy iOS (native Swift)

Native SwiftUI rewrite of the Zoojoy app, built **without a Mac**:
GitHub Actions' macOS runners compile and sign the app, and the Kali
box installs the resulting `.ipa` onto the USB iPhone with
`ideviceinstaller`. Reuses the existing Django REST + WebSocket API
(`https://www.zoojoy.uz/api/v1`) — no backend changes.

## How a build reaches the phone

```
git push  ─►  GitHub Actions (macos-14)
                 ├─ xcodegen generate      (build the .xcodeproj from project.yml)
                 ├─ fastlane match         (dev cert + provisioning profile, incl. device UDID)
                 └─ fastlane build_app     (development-signed Zoojoy.ipa)  ─►  artifact

  on Kali:   ./scripts/install-to-iphone.sh   ─►  ideviceinstaller  ─►  iPhone
```

First launch only: on the iPhone, **Settings → General → VPN & Device
Management → trust the developer cert**.

## Layout

```
project.yml                 XcodeGen spec (the project is generated, not committed)
Zoojoy/
  App/                      @main entry, root switch, Info.plist
  Core/
    Networking/             APIClient (async/await, JWT, 401-refresh), APIError
    Auth/                   AuthStore (session phase), TokenStore
    Storage/                Keychain wrapper
    Models/                 User, Animal, Paginated, …
  Features/
    Auth/                   LoginView
    Animals/                AnimalsListView  (first real screen)
  Resources/                Assets.xcassets
fastlane/                   Fastfile · Appfile · Matchfile
.github/workflows/ios.yml   the cloud build
scripts/install-to-iphone.sh
```

## Required GitHub Actions secrets

Set these under the repo's **Settings → Secrets and variables → Actions**:

| Secret | What it is | Where to get it |
|---|---|---|
| `DEVELOPMENT_TEAM` | 10-char Apple Team ID | developer.apple.com → Membership |
| `ASC_KEY_ID` | App Store Connect API key id | App Store Connect → Users & Access → Integrations → App Store Connect API |
| `ASC_ISSUER_ID` | Issuer ID (UUID) for that API | same page (top of the Keys tab) |
| `ASC_KEY_CONTENT` | the `.p8` key, base64-encoded | `base64 -w0 AuthKey_XXXX.p8` |
| `MATCH_GIT_URL` | HTTPS URL of the **certs** repo | a 2nd private repo, e.g. `https://github.com/<you>/zoojoy-ios-certs.git` |
| `MATCH_PASSWORD` | passphrase encrypting the certs | any strong string you pick |
| `MATCH_GIT_BASIC_AUTHORIZATION` | base64 `user:PAT` for the certs repo | `echo -n "<user>:<github-PAT>" \| base64` |
| `TEST_DEVICE_UDID` | *(optional)* test iPhone UDID | defaults to the current device in `Fastfile` |

The App Store Connect API key needs **App Manager** access so `match`
can create/register certificates, profiles, and the device.

## Run a build

- **Automatic:** push to `main`.
- **Manual:** GitHub → Actions → *iOS device build* → *Run workflow*.

Then on Kali:

```bash
# with gh installed: auto-downloads the newest artifact
./scripts/install-to-iphone.sh

# or after downloading + unzipping the artifact yourself:
./scripts/install-to-iphone.sh ~/Downloads/Zoojoy.ipa
```

## Port status

- [x] Networking core (JWT auth, auto-refresh, error mapping)
- [x] Session / login (email + password + 2FA cloud-password)
- [x] Pet feed (`GET /animals/`)
- [ ] Pet detail · adoption · lost pets
- [ ] Chat (DMs / groups / channels) over WebSocket
- [ ] Circle video · voice messages · stickers · reactions
- [ ] Stories · marketplace · shelters · volunteer · directory · articles
- [ ] Profile · premium · notifications · admin panel

Screens are ported slice by slice; each slice ships to the phone via the
same pipeline.
