# iPhone Shortcut — hourly battery posts to CleanBattery

The iPhone only answers the Mac's battery queries while it is charging or
awake. When it is locked and on battery, it goes quiet on Wi-Fi, and the
Mac cannot read it live. This Shortcut closes that gap: the iPhone itself
sends its battery level to the Mac, on a schedule, over the home Wi-Fi.

## How it works

- The Mac app listens on port **48151** for a POST to `/battery`
  (see `ShortcutListener` in `CleanBattery/CleanBatteryApp.swift`).
  The address is shown in the menu, e.g.
  `http://Abhisheks-Mac.local:48151/battery`.
- The listener is LAN-only: it accepts connections only from private LAN
  addresses (10/8, 172.16/12, 192.168/16), IPv6 link-local /
  unique-local, or loopback. It makes no outbound connection and talks
  to no internet host.
- Every post must carry the **token** shown in the menu (tap "Copy
  token"). A sender on the same Wi-Fi without the token cannot inject
  readings. The token is generated once on first launch and stored in
  UserDefaults on the Mac; it never leaves the Mac except when you paste
  it into the Shortcut.
- A post is JSON: `{"token": "<token>", "kind": "iPhone",
  "name": "Abhishek's iPhone", "level": 77}`. `charging` is optional.
- A received reading appears in the menu with its "Last seen" time,
  exactly like the cached readings. A live ideviceinfo reading still
  wins whenever the phone is reachable.

## iPhone setup (Shortcuts app, no new app to install)

### Recommended: two event automations

These cover the moments that matter, and need no hourly schedule:

1. **When the charger is disconnected** — the moment the Mac loses live
   readings, the phone sends its level once.
   - Shortcuts → Automation → + → Charger → Is Disconnected →
     Run Immediately → Next → New Blank Automation.
   - Add action **Get Battery Level**.
   - Add action **Get Contents of URL**: URL = the address from the
     menu, Method = POST, Request Body = JSON (see below).
2. **When joining the home Wi-Fi** — the phone sends its level whenever
   it comes back onto the network.
   - Same as above, but the trigger is Wi-Fi → Network = your home
     Wi-Fi → Run Immediately.

### Optional: hourly posts

Shortcuts time-of-day automations repeat daily at one time, so an hourly
schedule needs one automation per hour — duplicate the automation above
for each hour you want (9 AM, 10 AM, …). The actions are identical.

### The "Get Contents of URL" action

- URL: the address shown in the CleanBattery menu
  (`http://<your-mac>.local:48151/battery`).
- Method: POST.
- Request Body: JSON. Tap into the JSON and type:
  `{"token": "PASTE_TOKEN_HERE", "kind": "iPhone", "name": "Abhishek's iPhone", "level": 0}`
  then replace the `0` after `"level"` with the **Battery Level** magic
  variable (tap it, choose the Get Battery Level output). Leave
  `charging` out — Shortcuts has no simple "is charging" value here;
  the level is the part that matters.
- Run the automation once by hand (tap it → Run) to check the iPhone
  row in CleanBattery updates with a fresh "Last seen" time.

## Troubleshooting

- **Row doesn't update after a post:** the Mac must be awake and on the
  same Wi-Fi; the token must match the one in the menu (it changes only
  if UserDefaults is reset); the URL must be the Mac's current Bonjour
  hostname (it changes only if the Mac is renamed).
- **Mac asleep:** posts sent while the Mac sleeps are missed; the next
  post (or the next live read) fills the gap.
- **Wrong token:** the listener answers 403 and ignores the post. Copy
  the token again from the menu — do not retype it by hand.
- The listener never affects the normal polling: if it fails to start
  (e.g. port 48151 is taken), the app logs it and keeps working.
