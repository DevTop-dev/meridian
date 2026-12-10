# A Meridian Location bővítmény feltöltése a Chrome Web Store-ba (lépésről lépésre)

Minden, ami kell, megvan ebben a repóban:

| Mi kell | Hol van |
|---|---|
| A bővítmény ZIP-je (a `manifest.json` a ZIP gyökerében van) | `site/downloads/meridian-chrome-extension.zip` (vagy az oldalról letöltve) |
| Ikon, 128×128 | `extension/icons/icon128.png` |
| Képernyőkép, 1280×800 | `store-assets/screenshot-1280x800.png` |
| Kis promóciós kép, 440×280 | `store-assets/promo-small-440x280.png` |
| Nagy (marquee) promóciós kép, 1400×560 (nem kötelező) | `store-assets/promo-marquee-1400x560.png` |
| Adatvédelmi irányelvek URL | `https://meridian-location.vercel.app/privacy.html` |

---

## 1. Fejlesztői fiók létrehozása (csak egyszer)

1. Lehetőleg egy **külön Gmail-fiókot** használj erre. A fiók e-mail-címe később **nem módosítható**, és ide jönnek a fontos értesítések.
2. Kapcsold be a **kétlépcsős azonosítást** a Google-fiókon: myaccount.google.com → Biztonság → Kétlépcsős azonosítás. Enélkül nem lehet közzétenni.
3. Nyisd meg: **https://chrome.google.com/webstore/devconsole**
4. Fogadd el a fejlesztői szerződést, és fizesd ki az **egyszeri 5 dolláros regisztrációs díjat** bankkártyával.
5. A **Account** (Fiók) fülön add meg a következőket:
   - **Publisher name:** például `DevTop`. Ez jelenik meg nyilvánosan.
   - **Contact email:** ezt is ellenőrizni kell. Kapsz egy levelet, abban kattints a linkre.
   - Ha a rendszer kéri, töltsd ki a **Trader/Non-trader** nyilatkozatot is (EU-s kötelezettség). Ha ingyenes, magánszemélyként kiadott bővítményről van szó, a „Non-trader” a megfelelő. Ha cégként árulsz valamit, akkor a „Trader”.

## 2. A bővítmény feltöltése

1. A Developer Dashboardon kattints a **+ New item** (Új elem) gombra.
2. Válaszd ki a `meridian-chrome-extension.zip` fájlt, majd kattints az **Upload**-ra.
   - Ha hibát kapsz, hogy nincs `manifest.json`, akkor rossz ZIP-et választottál. A ZIP-ben közvetlenül a `manifest.json` legyen, ne egy mappán belül.

## 3. Store listing (áruházi adatlap) fül

| Mező | Mit írj be |
|---|---|
| **Description** (leírás) | Másold be lentről a „Leírás” részt |
| **Category** | `Tools` (Eszközök) |
| **Language** | English |
| **Store icon** | `icon128.png` |
| **Screenshots** | `screenshot-1280x800.png` (legalább 1 kell, legfeljebb 5) |
| **Small promo tile** | `promo-small-440x280.png` |
| **Marquee promo tile** | `promo-marquee-1400x560.png` (nem kötelező) |
| **Official URL / Homepage URL** | `https://meridian-location.vercel.app` |
| **Support URL** | a GitHub repó címe + `/issues` |

**Leírás (ezt másold be):**
```
Meridian Location lets you choose the location that websites receive from Chrome.

• Search any place worldwide, or paste coordinates (decimal, DMS, Google/Apple Maps links)
• One switch to turn it on or off. When off, websites get your real location again
• Saved places for quick switching
• Optional: send the same location to your iPhone with the free Meridian Companion (requires Developer Mode on the iPhone)

How it works: while enabled, the extension answers websites' geolocation requests (navigator.geolocation) with the location you chose. It does not change your IP address and does not affect other apps.

Privacy: no accounts, no analytics, no tracking. Settings stay in your browser. Place searches are sent to OpenStreetMap Nominatim.
```

## 4. Privacy (adatvédelem) fül. Ezen bukik el a legtöbb beküldés, ezért pontosan töltsd ki!

**Single purpose description** (egyetlen cél):
```
Lets the user set a custom location that websites receive through the browser's geolocation API, and optionally forward that location to the user's own Meridian Companion.
```

**Permission justifications** (engedélyek indoklása), mindegyikhez:

| Engedély | Indoklás (ezt másold be) |
|---|---|
| `storage` | `Stores the chosen location, on/off state, saved places and the optional companion pairing locally in the browser.` |
| Host permission `<all_urls>` (content scripts) | `The extension's single purpose is to replace the geolocation that websites receive. To do that it must run on every page the user visits. It only overrides navigator.geolocation and reads or sends no page content.` |
| `alarms` | `Checks every 30 seconds whether the user's own Meridian Desktop app on this computer has a new location, so websites follow the location the user set there.` |
| Host permission `http://127.0.0.1/*` | `Reads the location the user set in their own Meridian Desktop app, which runs only on this computer (localhost). No other server is contacted.` |
| `https://nominatim.openstreetmap.org/*` | `Used to search for place names that the user types into the popup.` |
| Optional host permission `http://*/*` | `Requested only when the user pairs the extension with their own Meridian Companion running on their computer or local network, to send the chosen coordinate to it. Not requested otherwise.` |
| **Are you using remote code?** | **No, I am not using remote code.** (Minden JavaScript a csomagban van.) |

**Data usage** (adatkezelés):
- Pipáld be: **Location** (helyadat). A bővítmény a felhasználó által megadott helyet kezeli.
- Mást ne pipálj be (nincs személyazonosító adat, böngészési előzmény, hitelesítési adat stb.).
- Pipáld be mindhárom nyilatkozatot:
  - I do not sell or transfer user data to third parties, outside of the approved use cases
  - I do not use or transfer user data for purposes that are unrelated to my item's single purpose
  - I do not use or transfer user data to determine creditworthiness or for lending purposes

**Privacy policy URL:** `https://meridian-location.vercel.app/privacy.html`

## 5. Distribution (terjesztés) fül

- **Visibility:** `Public` (bárki megtalálja). Ha csak link alapján akarod elérhetővé tenni, válaszd az `Unlisted`-et.
- **Regions:** All regions.
- **Payment:** Free.

## 6. Beküldés ellenőrzésre

1. Kattints jobb fent a **Submit for review** gombra.
2. Ha bent hagyod a pipát a „Publish automatically after review” opciónál, jóváhagyás után azonnal kikerül. Ha kiveszed, te döntöd el, mikor teszed közzé.
3. Az ellenőrzés általában **pár nap**. A `<all_urls>` engedély miatt alaposabb ellenőrzésre is számíthatsz. Az eredményről e-mailt kapsz.

**Ha elutasítják:** az e-mailben benne van az ok, és a hiba kódja (például „Purple Potassium” = túl sok engedély, „Red Argon” = leírás vagy cél nem egyértelmű). Javítsd a leírást vagy az indoklást, emeld a `manifest.json`-ban a verziót (például `1.0.1`), töltsd fel újra (**Package → Upload new package**), és küldd be újra.

## 7. Jóváhagyás után: a weboldal gombjának bekötése

1. A Dashboardon nyisd meg az elemet. A címben és a **Package** fülön látod a 32 betűs **Item ID**-t. A nyilvános link:
   `https://chromewebstore.google.com/detail/<ITEM_ID>`
2. A repóban nyisd meg a `site/config.js` fájlt, és írd be:
   ```js
   CHROME_STORE_URL: "https://chromewebstore.google.com/detail/<ITEM_ID>",
   ```
3. Commit és push. A Vercel automatikusan újratelepíti az oldalt (ha a projekt a GitHub-repóhoz van kötve), vagy szólj nekem, és én deployolom.
   Ettől kezdve a **„Download extension”** gomb egyenesen a Chrome Web Store oldalra dob.

## Frissítés később
1. A `extension/manifest.json`-ban emeld a `"version"`-t.
2. Csomagold újra: `cd extension && zip -r ../site/downloads/meridian-chrome-extension.zip . -x '.*'`
3. Dashboard → az elem → **Package** → **Upload new package** → **Submit for review**.

## Fontos tudnivalók
- Az új fejlesztői fiókok eleinte legfeljebb **2 közzétett bővítményt** tarthatnak fenn.
- A helyhamisító bővítmények megengedettek, ha a leírás őszintén elmondja, mit csinálnak. Ne írj bele olyat, hogy „bypass Snapchat”, „fake location for apps” vagy ehhez hasonlót, mert az elutasításhoz vezethet.
