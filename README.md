<p align="center"><img src="docs/images/lift-coach-icon.png" alt="Lift Coach app icon" width="128"></p>

<h1 align="center">Lift Coach</h1>

<p align="center">My gym log for iPhone that also coaches: the next set, the week's volume and when to back off.<br>
<b>Successor to <a href="https://github.com/yugbathla30/workouts">Workouts</a></b></p>

<p align="center">SwiftUI · SwiftData · Swift Charts · iOS 17+ · no third-party packages</p>

<table>
<tr>
<td width="25%" align="center"><img src="docs/images/today.png" alt="Today screen with the next workout, weekly muscle volume and last record" width="240"></td>
<td width="25%" align="center"><img src="docs/images/session.png" alt="Workout screen with the current set, its target and the rest timer" width="240"></td>
<td width="25%" align="center"><img src="docs/images/progress.png" alt="Estimated one-rep max chart for one lift with records marked" width="240"></td>
<td width="25%" align="center"><img src="docs/images/report.png" alt="Weekly report with sessions, suggestions, volume and records" width="240"></td>
</tr>
<tr>
<td align="center"><b>Today</b><br>What to train next</td>
<td align="center"><b>Session</b><br>One set at a time</td>
<td align="center"><b>Progress</b><br>Every lift over time</td>
<td align="center"><b>Weekly report</b><br>What to change next week</td>
</tr>
</table>

<sub>Illustrations drawn from the app's own layout and colours, with sample data.</sub>

## Overview

Lift Coach is a personal iOS app I built strictly for my own training and growth. It logs my 5-day split and works out what the next set, the next session and the next week should look like.

**No login, no accounts, no cloud backend.** Open it and log. The app makes no network requests, and everything stays in a local database on the phone. If I want a copy elsewhere, I choose a folder and it writes a JSON backup there.

- **Coaching between sets:** each target adjusts to the reps and reps in reserve (RIR) I just logged.
- **In the gym:** rest timer with alerts, supersets, warm-up ramps, a plate calculator and swaps from a 117-exercise library.
- **Volume:** weekly sets per muscle against target ranges. My feedback on pump, soreness and joint pain moves next week's sets up or down.
- **Recovery:** a quick check-in for sleep, energy and soreness, plateau detection and deload weeks.
- **Progress:** estimated one-rep max, personal records, bodyweight, relative strength and a weekly report.
- **Planning:** put workouts on dates and see the next 7 days.
- **Backup:** export, restore, and an automatic copy to a folder I choose.

### How the next set is chosen

```mermaid
flowchart LR
    A[Log a set] --> B{Reps against the target range}
    B -->|Above it| C[Add weight,<br>back to the lowest reps]
    B -->|Inside it| D[Hold the weight]
    B -->|Below it, or failed too early| E[Take weight off]
    C --> F[Rest timer<br>shows the next target]
    D --> F
    E --> F
```

## Two Iterations (Workouts vs Lift Coach)

<table>
<tr>
<td align="center" width="50%"><a href="https://github.com/yugbathla30/workouts"><img src="docs/images/workouts-icon.png" alt="" width="72"></a><br><b><a href="https://github.com/yugbathla30/workouts">Workouts</a></b><br>Predecessor</td>
<td align="center" width="50%"><img src="docs/images/lift-coach-icon.png" alt="" width="72"><br><b>Lift Coach</b> (this repo)<br>Successor</td>
</tr>
</table>

[Workouts](https://github.com/yugbathla30/workouts) came first. Lift Coach grew out of its code and replaced it as the app I use.

| | Workouts (predecessor) | Lift Coach (successor) |
|---|---|---|
| **Tabs** | Calendar, Home, Workouts | Adds Progress |
| **Plan** | Editable 5-day split, in order or by weekday | Adds planned dates, supersets and an exercise library with swaps |
| **Logging** | List of sets, on-screen rest timer | One current set at a time, rest alerts, warm-up ramps, plate calculator |
| **Progression** | Target set from the last session | Also adjusts after every set |
| **Recovery** | Lighter load after two stalled sessions | Check-ins, plateau detection and deload weeks |
| **Volume** | Total per exercise | Weekly sets per muscle against targets |
| **Finished workouts** | Read-only | Can be edited, continued or deleted |
| **Size** | about 3,300 lines, 23 tests | about 11,900 lines, 147 tests |

Both can be on the same phone, each with its own data. To bring history over, use **Workouts → Backup → Export backup file…** in Workouts, then **Workouts → Backup → Restore from backup…** here. Restoring replaces whatever is already in Lift Coach.

## Why It's Not on the App Store

I'm broke. Shipping on the App Store needs a paid Apple Developer membership at 99 USD a year, and I'm not paying that to put a personal app on my own phone. A free Apple ID does the job, with the limits listed below.

## How to Put It on an iPhone (Free Apple ID)

You need a Mac with Xcode 16 or later and an iPhone on iOS 17 or later.

### 1. Xcode (Direct from MacBook)

1. Open `WorkoutTracker.xcodeproj`. The project, target and scheme are all called WorkoutTracker; the app on the phone is called **Lift Coach**.
2. In **Xcode → Settings → Accounts**, add your Apple ID. A free one shows up as a **Personal Team**.
3. Connect the iPhone by cable, unlock it and tap **Trust**.
4. Select the **WorkoutTracker** target, open **Signing & Capabilities** and turn on **Automatically manage signing**. Choose your Personal Team; the repo leaves this empty on purpose.
5. Change the **Bundle Identifier** to something only you would use, such as `com.yourname.liftcoach`. Keep it the same from then on, because it decides which data the app opens.
6. On the iPhone, turn on **Settings > Privacy & Security > Developer Mode** and restart when asked. If the option is missing, press Run once from Xcode with the phone connected and look again.
7. Choose the iPhone as the run destination and press **Cmd + R**.
8. If iOS says the developer is untrusted, go to **Settings > General > VPN & Device Management**, tap your Apple ID and trust it.

To renew the app, connect the phone and press **Cmd + R** again. The logs stay.

### 2. SideStore (On-Device / Wireless Refresh)

SideStore re-signs apps on the phone itself, so the weekly renewal doesn't need the Mac.

**Build the `.ipa`.** Run this from the root of the repo. The file is unsigned, because SideStore signs it with your Apple ID when it installs it.

```bash
xcodebuild -project WorkoutTracker.xcodeproj -scheme WorkoutTracker \
  -configuration Release -destination 'generic/platform=iOS' \
  -derivedDataPath build/derived CODE_SIGNING_ALLOWED=NO build

mkdir -p build/ipa/Payload
cp -R build/derived/Build/Products/Release-iphoneos/WorkoutTracker.app build/ipa/Payload/
(cd build/ipa && zip -qry ../LiftCoach.ipa Payload)
```

**Set up SideStore (once, with a computer).** The tools change often, so follow the [official guide](https://docs.sidestore.io/docs/installation/prerequisites). In short:

1. Install the VPN app the guide names on the iPhone. It only connects the phone to itself.
2. Install iloader on the Mac, connect the iPhone and use it to install SideStore.
3. Trust the developer profile and turn on Developer Mode, as in the Xcode steps above.
4. Open SideStore, sign in with the same Apple ID and refresh SideStore itself once.

**Install the app.** Copy `build/LiftCoach.ipa` to the phone with AirDrop or iCloud Drive. With the VPN on, open **My Apps** in SideStore, tap **+** and pick the file.

**Refresh before the 7 days are up.** With Wi-Fi and the VPN on, open SideStore and refresh all apps. SideStore also tries in the background, but don't rely on that. Refresh SideStore along with everything else, because it expires too.

## Free Apple ID, Xcode & SideStore Limits / Common Fuckups

| What goes wrong | Why | What to do |
|---|---|---|
| **7-day expiration** | Free provisioning profiles last 7 days. After that the app refuses to launch until it is signed again. | Press **Cmd + R** or refresh in SideStore every week. After an Xcode install the app warns when it is close to expiring. It can't see SideStore refreshes, so check the date there. |
| **3 active app limit** | A free Apple ID allows 3 sideloaded apps per phone, and **SideStore itself takes 1 of the 3**. | Plan on 2 apps next to SideStore. Remove one before adding another. |
| **10 App IDs per 7 days** | Each new bundle identifier uses one, and every widget, extension or watch target needs its own. | Don't keep renaming the bundle identifier. Used ones free up after 7 days. |
| **Bundle ID collisions** | An identifier can belong to only one team, so a generic or already used one fails to sign. | Use your own prefix. The `com.yug.*` identifiers in this repo are mine. |
| **Untrusted or expired certificate** | Trust lasts until the last app from that developer is deleted. iOS can also ask to verify again after a reboot or once signing has lapsed. | Go online, then trust or verify in **Settings > General > VPN & Device Management**. |
| **SideStore and Xcode fighting over the certificate** | A free account gets 1 active signing certificate. When SideStore creates a new one, the old one is revoked and Xcode installs can stop opening. | Pick one method per Apple ID and stick with it. |
| **Lapsed refresh** | Once SideStore has expired it can't refresh anything, itself included. | You're back to plugging into a computer: reinstall it over the top, then refresh. |
| **Data loss on bad reinstalls** | Deleting the app deletes its local database, and every workout with it. | Never delete an expired app. Install over it with the same bundle identifier. |
| **Empty app after switching methods** | SideStore adds your Team ID to the bundle identifier, so iOS sees a different app with its own data. | Export a backup first, then restore it in the new install. |

The best insurance is **Workouts → Backup**: choose a folder in iCloud Drive and the app saves a copy after every workout.

## License & Rights

**All Rights Reserved — Copyright (c) 2026 Yug Bathla.**

This project exists for my personal growth. No one may copy, modify or redistribute it, in whole or in part, without my permission. See [LICENSE](LICENSE).

The icons inside the illustrations come from [Lucide](https://lucide.dev) (ISC licence).
