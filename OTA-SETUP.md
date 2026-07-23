# Zoojoy OTA — native "update without App Store" (ad-hoc itms-services)

This is the native-Swift equivalent of EAS Update. It installs a **whole
re-signed `.ipa`** over the air to **our own UDID-registered devices** with
**zero App Store review** — it does NOT hot-patch code, and it does NOT reach
public App Store users (Apple forbids hot-patching a compiled-Swift store
binary, Guideline 2.5.2). Three independent tracks, never cross-signed:

| Track | Bundle id | Signing | Who gets it |
|------|-----------|---------|-------------|
| App Store | `com.zoojoy.app` | App Store dist | public users (full review) |
| **OTA beta** | `com.zoojoy.app.beta` | **ad-hoc** | our devices, instant |
| USB sideload | `com.zoojoy.app` | development | cable fallback |

## ✅ Already done (in this repo + on the server)

- **App side** — `Zoojoy/Core/Update/UpdateChecker.swift` polls
  `https://upload.zoojoy.uz/ota/version.json` on foreground (throttled 1/h),
  and if `build > CFBundleVersion` shows an "Доступно обновление" alert whose
  **Обновить** button opens the `itms-services://` install URL. Wired in
  `ZoojoyApp.swift` via `scenePhase`.

  **⚠️ 2.5.2 — compiled out of the App Store build.** The updater (and the
  `itms-services://` string) is gated behind the `ALLOW_OTA` Swift compilation
  condition in BOTH `UpdateChecker.swift` and `ZoojoyApp.swift`. `ALLOW_OTA` is
  set **only** by the ad-hoc `beta_ota` lane's xcargs (see below) and is NEVER
  defined in `release.yml`, so the store binary contains no self-install scheme.
  A runtime "the alert never fires in the store build" guard is NOT enough —
  Apple statically greps the binary for `itms-services://` and rejected exactly
  that (Submission edb0f609, build 175, Guideline 2.5.2). Do not remove the
  `#if ALLOW_OTA` gates or reference `UpdateChecker` from any always-compiled
  code path.
- **Server** — `https://upload.zoojoy.uz/ota/` is live (nginx `location /ota/`,
  direct origin, no Cloudflare, no redirect, `Cache-Control: no-store`, correct
  content-types: `.plist`→text/xml, `.json`→application/json, `.ipa`→octet-stream,
  gzip off). `version.json` currently advertises build 151 = no update.

## ☐ You must do (Apple account — I can't manage signing/UDIDs)

1. **Register device UDIDs** in the dev portal (Farruh's iPhone, Озода, testers).
   Cap ~100/year; slots free only at the annual reset.
2. **New bundle id** `com.zoojoy.app.beta` in the portal (must differ from the
   store id, or the ad-hoc build is silently refused while the store copy is
   installed). Give it a distinct name/icon ("Zoojoy Beta").
3. **Distribution cert + ad-hoc profile** via fastlane match (headless on CI):
   add an `adhoc` type alongside the existing `development` type — match stores
   both in the same encrypted certs repo.

## ☐ CI (GitHub Actions) — add a `beta_ota` lane

`fastlane/Fastfile` — mirror the device lane but ad-hoc + beta id:

```ruby
lane :beta_ota do
  api_key = app_store_connect_api_key(...)            # existing ASC key
  build = sh("cd .. && /usr/libexec/PlistBuddy -c 'Print CURRENT_PROJECT_VERSION' /dev/stdin <<< $(cat project.yml)").strip rescue ENV['BUILD']
  register_devices(devices_file: "fastlane/devices.txt", api_key: api_key)
  match(type: "adhoc", app_identifier: "com.zoojoy.app.beta",
        force_for_new_devices: true, readonly: false, api_key: api_key)
  build_app(scheme: "Zoojoy", export_method: "ad-hoc",
            output_name: "Zoojoy-beta.ipa",
            xcargs: "PRODUCT_BUNDLE_IDENTIFIER=com.zoojoy.app.beta PRODUCT_NAME='Zoojoy Beta' SWIFT_ACTIVE_COMPILATION_CONDITIONS='$(inherited) ALLOW_OTA'")
end
```

Workflow steps after the lane:
1. **Bump** `CURRENT_PROJECT_VERSION` in `project.yml` (e.g. 151→152) before
   `xcodegen generate`, so the device sees a newer build than its CFBundleVersion.
2. **Render** `manifest.plist` from the template below (substitute `__IPA_URL__`,
   `__BUILD__`) and write `version.json` (`build`, `shortVersion`, `manifestURL`,
   `notes`). Marketing string = `MARKETING_VERSION` in project.yml.
3. **Upload over SSH** (store an `VULTR_SSH_KEY` secret) — IPA FIRST, manifest
   next, **version.json LAST** (it's the trigger the app polls):
   ```
   scp Zoojoy-beta.ipa  deploy@45.76.84.223:/var/www/ota/zoojoy-beta-${BUILD}.ipa
   scp manifest.plist   deploy@45.76.84.223:/var/www/ota/manifest.plist
   scp version.json     deploy@45.76.84.223:/var/www/ota/version.json
   ssh deploy@45.76.84.223 'sudo chmod -R a+rX /var/www/ota'
   ```
   Upload `icon-57.png` + `icon-512.png` once.

Keep the existing device/App-Store lanes and artifacts untouched.

## manifest.plist template (CI fills `__IPA_URL__`, `__BUILD__`)

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>items</key><array><dict>
    <key>assets</key><array>
      <dict><key>kind</key><string>software-package</string><key>url</key><string>__IPA_URL__</string></dict>
      <dict><key>kind</key><string>display-image</string><key>url</key><string>https://upload.zoojoy.uz/ota/icon-57.png</string></dict>
      <dict><key>kind</key><string>full-size-image</string><key>url</key><string>https://upload.zoojoy.uz/ota/icon-512.png</string></dict>
    </array>
    <key>metadata</key><dict>
      <key>bundle-identifier</key><string>com.zoojoy.app.beta</string>
      <key>bundle-version</key><string>__BUILD__</string>
      <key>kind</key><string>software</string>
      <key>platform-identifier</key><string>com.apple.platform.iphoneos</string>
      <key>title</key><string>Zoojoy Beta</string>
    </dict>
  </dict></array>
</dict></plist>
```

Verify after a deploy:
`curl -sI https://upload.zoojoy.uz/ota/manifest.plist` → 200 + `text/xml`, NO 3xx.

## Limitations (be honest with testers)

- Full re-download each update (not a JS diff). Skips review, not rebuild.
- Only UDID-registered ad-hoc devices — never App Store users.
- Ad-hoc profile **expires after 12 months** → yearly re-sign + reinstall.
- Manual: tap Обновить → tap Install on the Home-Screen prompt; needs internet
  on first launch (cert OCSP check).
- The `itms-services` link only works via Safari / `UIApplication.open` — not in
  Chrome or in-app webviews.
- Any `/ota/` redirect or gzip on the `.ipa` silently breaks install (#1 cause).

## The App Store build can't OTA — use SDUI/remote-config instead

To change the **live store build** between releases without a review, the only
2.5.2-safe lever is data-driven: serve feature flags / strings / colors / a
declarative JSON layout from our own Django backend that maps to SwiftUI views
**already compiled** into the reviewed binary. Never ship an interpreter or a
payload that adds features absent from the reviewed app. (TestFlight internal
testers — up to 100, no UDID list, ~minutes, no Beta App Review — is the
lowest-maintenance compliant alternative to ad-hoc if UDID management becomes a chore.)

## Remote config — update ALL users without any release (live since 2026-07-02)

`https://upload.zoojoy.uz/ota/app-config.json` (same no-store /ota/ location).
The app refreshes it on foreground (≤ every 15 min, cached offline) via
`Core/Update/RemoteConfig.swift`. Edit the file on the server → every phone
applies it on next foreground. Levers:

- `announcement` — {id, enabled, title, text, url}: a megaphone card on top of
  Home on EVERY device; bump `id` to show a new one (X dismisses per-id).
- `flags.tour_enabled`, `flags.guide_banner_enabled` — hide/show those Home cards.
- `texts.home_guide_title` / `texts.home_guide_sub` — override banner copy.

Add more flags/texts freely — unknown keys are ignored by old builds.
