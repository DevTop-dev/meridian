# Third-party app compatibility testing

Meridian never claims an app "works". The Verification Lab records what **you observe** in each app, along with the iOS version, app version and backend.

## Protocol
1. **Baseline:** clear simulation. Open the app and note where it shows you.
2. **Set & verify:** set a location at least 5 km away. On the Dashboard, wait for **"iOS reports this location"**. If it says mismatch, stop and fix the setup first.
3. **Fresh start:** force-quit the target app, then open it.
4. **Observe for 60 s:**
   - *Self view:* where does the app put you?
   - *Others' view* (Snapchat, Bump, Find My, Life360): ask a friend, or use a second account or device. Server-published positions can lag.
5. **Record** the verdict in Meridian › Lab: *Follows simulated*, *Shows real location*, *Detected / blocked*, or *Inconclusive*. Add notes, such as warnings shown or how long it took to update.
6. **Reset** to your real location and confirm the app returns to it.

Repeat after app updates and iOS updates. Results go stale. Export the CSV to keep a history.

## Pre-filled starting matrix (all unverified)

| App | Reads location via | What's known publicly | Your result |
|---|---|---|---|
| Apple Maps | CoreLocation | Follows DVT simulation (Apple's own developer tooling path) | ☐ |
| Google Maps | CoreLocation | — | ☐ |
| Snapchat (Snap Map) | CoreLocation + server | ToS prohibits faked location. User reports of temporary locks and bans | ☐ |
| Bump | CoreLocation + server | Not verified | ☐ |
| "Locator" (record exact app) | CoreLocation + server | Name is shared by several apps. Not verified | ☐ |
| Find My | locationd + Apple servers | Not verified. Apple's developer forums carry open questions about this | ☐ |
| Pokémon GO | Own checks | Known to reject developer simulation ("Failed to detect location") | ☐ |

## Interpreting results
- **Self view moved, friends still see the real location:** the app's server rejected or ignored the update, or hasn't refreshed yet. Re-check after 10 minutes.
- **Warning or "location unavailable":** the app likely flags simulation or impossible travel. Moving gradually (Route mode) can avoid impossible-travel triggers but won't defeat Developer Mode or other integrity checks.
- **Jumps back and forth:** Wi-Fi/cell positioning is competing, or the session dropped. Check the Dashboard verification and the backend status.
