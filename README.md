# Panta: from seed to sale, with proof

Two connected apps on one live database:

| App | For | Address (after GitHub Pages is on) |
| --- | --- | --- |
| **Panta** (`index.html`) | Farmers: Telugu, Hindi and English; voice; AI; sensors; drip; spray log; selling | `https://<user>.github.io/panta/` |
| **Panta Market** (`buyer.html`) | Buyers: browse lots, read crop passports, make offers | `https://<user>.github.io/panta/buyer.html` |

Everything runs on free plans: **Supabase** (database, logins, photos, live updates, AI function), **Gemini** (AI) and **GitHub Pages** (hosting).

## How it connects

```
ESP32 sensor box ──device_sync──▶ Supabase ◀──live──▶ Farmer app (phone)
                                     ▲  │
                         AI function ┘  └──live──▶ Buyer app (laptop)
                         (Gemini key kept on the server)
```

- **Farmer login:** mobile number + 6-digit PIN (no SMS cost).
- **Buyer login:** email + password.
- **Crop passport:** built by the database from the farmer's sensor readings, valve records, fertilizer and spray diary. Readings from the field device can't be typed in by the farmer.
- **Deals:** buyer offers → farmer accepts (others are rejected automatically) → both see each other's phone → farmer marks delivered → buyer marks paid → both rate each other.

## Files

| Path | What |
| --- | --- |
| `index.html`, `buyer.html` | The two apps |
| `config.js` | Supabase address and publishable key (public by design; the security rules protect data) |
| `cloud.js` | Shared code: login, AI, photo upload, crop passport |
| `sw.js`, `manifest.webmanifest`, `icons/` | Installable app and offline use |
| `supabase/schema.sql` | Database: tables, security rules, deal steps, device sync, passport |
| `supabase/functions/ai/index.ts` | AI function (Gemini) |
| `esp32/panta_node/` | ESP32 code + Wokwi simulator files |

## Setup already done for project PANTAX

1. `supabase/schema.sql` run in SQL Editor.
2. Authentication → Sign In / Providers → **Confirm email: off** (needed for mobile + PIN login).
3. Edge Function `ai` deployed; secret `GEMINI_API_KEY` set in Edge Functions → Secrets.
4. `config.js` filled with the project URL and publishable key.

## Turn on hosting (GitHub Pages)

Repository → **Settings → Pages → Deploy from a branch → `main` / root → Save**. After a minute, the apps are live at the addresses above.

## Try the full flow (10 minutes)

1. **Phone:** open the farmer app → choose a language → "I am new here" → mobile number + 6-digit PIN → name and village.
2. In **More → Spray log**, add a spray. In **Fertilizer**, tap "I applied this basal dose".
3. **More → Sell my crop** → fill in the lot, add photos → **List for buyers**.
4. **Laptop:** open the buyer app → create a buyer account → the lot appears live → open it to see the crop passport → **Send offer**.
5. **Phone:** the offer pops up → **Accept** → the buyer's phone number appears.
6. **Laptop:** **My offers** shows "accepted" and the farmer's number → mark paid → rate.

## Connect the ESP32

1. Farmer app → **Settings & device → Add sensor box** → copy the device code.
2. Paste it into `DEVICE_TOKEN` in `esp32/panta_node/panta_node.ino` (the project URL and key are already filled in).
3. **Simulator:** at https://wokwi.com make a new ESP32 project and copy in `panta_node.ino`, `diagram.json` and `libraries.txt`. Press play and turn the knob to change soil moisture.
4. **Real board:** set your Wi-Fi name and password, calibrate `DRY_RAW`/`WET_RAW`, and set `USE_NPK 1` when the RS485 NPK sensor is wired.
5. In the app, set **Data source → Panta cloud sensor box**. Readings arrive live, and "Water now" switches the relay within 30 seconds.

## Make an Android app

https://www.pwabuilder.com → enter the farmer app address → **Package for stores → Android** → install the `.apk` on any phone.

## Free-plan limits to know

- Supabase free projects pause after a week with no activity. Open the app at least weekly, or resume the project from the dashboard.
- Free database: 500 MB; photo storage: 1 GB.
- Gemini's free tier has daily limits, and Google may use free-tier data to improve its products. Turn on billing before real farmers use it.
