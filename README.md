# Meridian: website + Chrome extension

Live: **https://meridian-location.vercel.app**

```
site/                 Static website deployed on Vercel (root directory = site)
  index.html          Landing page with downloads and the "Download extension" button
  privacy.html        Privacy policy (required by the Chrome Web Store)
  config.js           Set CHROME_STORE_URL after the store approves the extension
  downloads/          Meridian-iOS-source.zip, meridian-companion.zip, meridian-chrome-extension.zip
extension/            Chrome extension (Manifest V3) "Meridian Location"
store-assets/         Chrome Web Store screenshot and promo tiles
CHROME_WEB_STORE_UTMUTATO.md   Step-by-step Web Store publishing guide (Hungarian)
```

## Chrome extension
- Overrides `navigator.geolocation` (`getCurrentPosition`, `watchPosition`, `clearWatch`) in every frame at `document_start`. When disabled, all calls pass through to Chrome's real API.
- Popup: place search (OpenStreetMap Nominatim), coordinate/Maps-link paste, saved places.
- **Send to iPhone**: posts the coordinate to the Meridian Companion (`POST /v1/location`, bearer token from the pairing link). Host access is requested only at pairing time (`optional_host_permissions`).
- Tested in Chrome: enabling, changing location, reload and disabling all behave correctly (`watchPosition` subscribers receive updates live).

Local install: `chrome://extensions` → Developer mode → Load unpacked → `extension/`.

## Updating the downloads
```bash
cd extension && zip -r ../site/downloads/meridian-chrome-extension.zip . -x '.*'
```

## Deploy
Vercel project `meridian-location`, root directory `site`, no build step.
