# OneTap Transit

An Apple Watch app (with an iPhone carrier app) for Munich public transport, using MVG's trip planner.
One tap on the watch-face complication opens it; it finds you and asks MVG at once for trips to your stops.

It shows the fastest trip to your base stop first: a live "leave in" countdown, the line badges, leave → arrive,
and live delays. Below that: more options, your fallback stops, and Refresh. Tap a trip for its steps
(walks, lines, platforms). Text uses the system text styles, so it follows the watch's text-size setting.

Turn the Digital Crown past the end for the second page, **Near you**: the closest station, with one row per
line and direction (next departure in large type, the two after it, the platform), a link to every departure by
time, and the next stations nearby (tap one for its board). Both pages load with the same tap.

## How it picks the trip

Stops are listed in order in `local/config.json`: the base stop first, then fallbacks (useful at night,
when the base stop has no buses).

1. For each stop MVG returns about 10 routes from your location. A route counts if it isn't cancelled, leaves
   within `maxWaitMinutes` (60) and ends at the stop by ride, with at most `maxFinalWalkMinutes` (8) of walking at the end.
2. A stop's fastest route is the one that arrives first (on a tie: later departure, then fewer changes).
3. Its ETA at your final address = that arrival + the stop's `walk` minutes.
4. The base stop wins unless its ETA is more than `fallbackMinutes` (10) later than the best stop's; then the first
   stop in the list within those 10 minutes wins. If no stop has service soon, the earliest ETA wins.

## Data

MVG's trip planner, `https://www.mvg.de/api/bgw-pt/v3/routes`: one request per stop per tap, no polling.
MVG's imprint tolerates moderate private, non-commercial use. Not affiliated with MVG.

Stop ids: `https://www.mvg.de/api/bgw-pt/v3/locations?query=<name>&locationTypes=STATION` (field `globalId`).

## Layout

| Path | What |
|---|---|
| `Shared/` | MVG client, trip planner, location, store, all screens (used by both apps) |
| `WatchApp/`, `iOSApp/` | app entry points and icons |
| `WatchWidget/` | the complication: a launcher that shows no times, so it never polls |
| `project.yml` | XcodeGen spec (placeholder bundle ids `com.example.onetaptransit…`) |
| `.github/workflows/build.yml` | unsigned build on GitHub's `xcode-27` runner; artifact `OneTapTransit-unsigned` |
| `tools/package.py` | writes your stops and bundle ids into the IPA, signs it (zsign), installs it |
| `config.example.json` | format of `local/config.json` (stops, repo, signing paths; kept out of git) |

The build holds no stops, addresses or signing data: `package.py` adds them on your computer.
Changing a stop needs `python tools/package.py` only, not a new build.

## Build, sign, install

1. Build: Actions > Build > Run workflow (or `gh workflow run build.yml`), about 3 minutes.
2. `python tools/package.py` downloads the newest build, adds your stops and ids, signs, installs on the iPhone.
3. iPhone: Watch app > My Watch > Transit > Install (if it doesn't install by itself).
4. Watch, first time: Settings > Privacy & Security > Developer Mode on (restart). Allow location on first start.
5. Complication: touch and hold the watch face > Edit > Complications > Transit.

On Windows, sign with a Linux build of zsign in WSL (`"zsign": "wsl:<distro>:<path>"`): the Windows build signs
the complication (nested inside the watch app) in the wrong order and the watch refuses the app. Without WSL,
`python tools/package.py --no-complication` signs the app without the complication. package.py checks every
seal before it installs anything.
