# BoostDeck MOST candidate / F30 N20 / Evo Y

## Startup regression after the 20 November build

Merge 792c8b5 added gauge/HUD arbitration to the profile-driven worker.
It accidentally made activity marker UDP 42871 a mandatory startup lock.
The upstream `boost_deck_worker.c` already handles EADDRINUSE on this marker
by collecting gauges without HUD sharing. Our adapted worker instead exited
with code 1 and empty stderr before opening MOST. This predates popup commit
1c70087. Vehicle captures show the marker occupied; its owner is unknown.

A controlled old/new worker comparison with the same fake DME reproduces it:
1eaeb8e returns valid telemetry when 42871 is occupied, while 792c8b5 exits 1
without opening MOST. Both versions work when the port is free. The owner
also confirmed that installing 1eaeb8e restored readings on the vehicle.

The fix matches the upstream activity-marker fallback for EADDRINUSE only.
Other socket failures still stop startup. The actual BoostDeck MOST lock
(42875), HUD exclusion/yield (42874), and per-request diagnostic lease (42861)
remain mandatory and unchanged. No SO_REUSEADDR or forced process termination
is used. Tests cover valid data with a busy marker, refusal with a busy MOST
lock (including a simultaneously busy marker), and refusal when HUD does not
yield. ARM compilation and local package verification pass; the fixed build
has not yet been validated on the vehicle.

## Result of the parked test

Two temporary probes ran on the owner's Evo Y with the engine idling and HMI
home visible. The second read eight explicit DME measurements and closed the
DSI client successfully. No plugin installation, restart, DME coding, clearing
or tuning command was performed. Full logs remain private under .local/diagnostics.
De-identified raw replies: native/tests/fixtures/n20-most-readings.json.

Ambient 98.535156 kPa and charge 98.601563 kPa differ by 0.066406 kPa:
approximately 0.000664 bar gauge boost, appropriately displayed as 0.00 bar
at idle. AFR candidate lambda was 1.005631 (gasoline-equivalent AFR 14.783),
timing -2 degrees, intake temperature 33 C, oil pressure candidate 2.517 bar.
BMW rail 2256D7 was rejected (7F2231); standard OBD 0123 returned 102.6 bar.

These are observed replies with existing decoders, not independent calibration
across engine load. The original probe log incorrectly labelled every decoded
DID as kPa; only 4201/4205 are kPa. Units above and in the fixture are corrected;
subsequent probe builds print a per-channel unit. The raw replies are unchanged.

The OBD cable was attached for SSH during the test. MOST was explicitly used,
without connecting to the ENET diagnostic gateway. Standalone operation after
sleep/wake with no OBD cable is still a required owner test. The source PR author
reports that mode on an N20, but that is not proof for this car.

## Candidate implementation

ShiftDeck remains CDS-only. BoostDeck has these cards:

| Field | Source | Display unit |
| --- | --- | --- |
| Boost | MOST 224205 minus 224201 | bar gauge |
| AFR | MOST 225889, lambda times 14.7 | gasoline-equivalent AFR |
| Timing | MOST 224A49 | degrees |
| Intake air | MOST 22580F | Evo C/F setting |
| RPM | CDS engine.RPMSpeed | rpm |
| Rail pressure | MOST OBD 0123 | bar |
| Oil pressure | MOST 22586F | bar |
| Engine temperature | CDS engine.temperature.engine | Evo C/F setting |
| Oil temperature | CDS engine.temperature.oil | Evo C/F setting |

RPM replaces the transmission-temperature card because this verified tunnel
targets DME 12 only, not EGS 18. There is no invented gearbox temperature or
EGS fallback. Pressure is explicitly in bar; no guessed airPressure enum
mapping or C/F-based pressure-unit inference is used. Manual units remain
removed; temperature follows vehicle.units.temperature independently.

The local build now uses upstream boostdeck-collector-qnx with --transport most and --no-trans. The separate boostdeck-most-qnx dashboard worker is retired. The validated N20 table is supplied by boost_engine_profile.h; transport, arbitration and polling use the shared upstream code. Slow PIDs retain the upstream initial delay. The historical capture below remains the calibration evidence.
It never connects to HSFZ, never sends the rejected rail DID, and accepts no
arbitrary service, target or request argument. The DSI tunnel itself uses
routine 31 01 0F0B as its transport envelope. It sends no inner DME write,
session change, tune/map command, DTC clear or tester-present keep-alive.
Its only sockets are loopback UDP for UI IPC and the shared diagnostic lease.

Each reply is decoded with exact length, prefix, sentinel and range checks.
The worker publishes after each read. Boost requires a measured ambient sample
less than 1.8 seconds old. UI freshness uses sender/sample times, not UDP arrival;
failed reads invalidate their channel. RPM/temperatures can continue through
CDS if MOST is unavailable. Pre-open queued frames are rejected when reopening.
Leaving the gauge screen stops the child and CDS subscriptions. MOST open and
requests are bounded; watchdogs bound a stuck native DSI send/close. SIGTERM
requests cleanup and final publication invalidates all diagnostic fields.

## Build, install and rollback

Build locally with source/tools/build-dashboard.ps1. The BoostDeck folder has
five files, including its MOST worker. ShiftDeck still has four and no worker.
The installer transfers the verified bundle in two SSH sessions and preserves
the prior app folder. It adds no gateway-ip.txt to BoostDeck.

From the repository root while parked:

```powershell
.\Install-Evo.cmd -Apps BoostDeck
```

Restart iDrive manually. No need to replace ShiftDeck for this change. Preserve
the deployment ID; `Uninstall-Evo.cmd -RunId ID` restores that previous app.
`Test-Evo-MOST.cmd` runs the bounded temporary probe, without app installation.

Initial checks: idle values, close/reopen the screen, and retained Evo C/F.
Then allow real sleep and reopen without OBD. Boost across load remains to be
compared against a trusted logger; idle alone cannot validate boost under load.
If MOST cannot open, engine measurements show dashes while CDS fields can work.

## Provenance and offline verification

MOST transport adapted from 0x424D57's PR #9, pinned to
e05b5d334e19eb78ebf1163d7f55e7968db1c572:
https://github.com/inotbarnacle/ID6_apps_prerelease/pull/9
Attribution: third-party/most-pr9-NOTICE; MIT license in source/LICENSE.
The copied DSI library exports all 14 imported functions, and the temporary
probe exercised the same ABI successfully on this Evo.

Host tests run the upstream 130 MOST checks plus new worker cases using the
captured N20 payloads: decoded values, no fabricated boost on missing ambient,
rail rejection, missing service/library, link loss, slow-tunnel SIGTERM and
cleanup. Existing reference transport, CDS and signal tests remain in make test.
Static checks retain ShiftDeck's no-network requirement and verify the exact
BoostDeck worker, BMW imports, resources and absence of manual unit menus.
The integrated plugin still needs its owner runtime and cable-free wake tests.
# Engine mapping selection

The N20 query/decoder table now lives in `native/src/profiles/n20.inc` and is
used by BoostDeck; the HUD repair candidate is CDS RPM-only. The installer keeps explicit `n20` by default;
experimental `auto` and the unfilled B48/N13 entries are described in
[ENGINE-PROFILES.md](ENGINE-PROFILES.md).

## Configurable nine-tile Evo Y build

The current candidate exposes OPTIONS -> BoostDeck settings -> Configure gauges -> Gauge 1..9.
Each position selects a signal independently, including repeated signals.
Gasoline and Diesel have separate persistent layouts in
`/var/opt/hmi/data/ID5/BoostDeck.signals`; selection and color survive replacing
the plugin folder. Default gasoline tiles retain boost, AFR, timing, intake air,
RPM, rail pressure, oil pressure, coolant and oil temperature.

The configurable plugin and MOST worker use NBG7 with distinct oil-temperature
and ethanol slots. They must be deployed together. The worker polls only the
selected diagnostic channels. It retains the extracted N20 DID definitions,
OBD rail pressure and the independent ambient/charge subtraction for boost.
Additional standard OBD choices use Mode 01 and remain blank after rejection or
invalid data; the menu does not establish support on this engine.

RPM, speed, coolant, oil temperature, accelerator-pedal position and exterior
temperature use CDS exclusively. Fuel level uses its percentage PID: CDS tank
content in litres is not a percentage. Temperature and speed units are read
independently from Evo; pressures keep bar/kPa. Missing unit data leaves the
corresponding value blank. Transmission temperature and active ethanol are not
available through this DME tunnel and remain blank if selected.

Diesel skips gasoline-specific BMW DIDs, using standard OBD intake temperature,
rail pressure and MAP minus barometer for boost. This is a candidate profile,
not validation on a DDE. The engine-profile.txt mapping guard remains in force.
No new vehicle calibration or runtime validation is claimed by host tests.
## Shared popup picker (feature/boostdeck-popup-picker)

The gauge configuration page now opens popupEvent 551 / popupHmiState 550
from any of its nine rows. The shared popup contains the 31 signal choices
and a Cancel action. Successful selection (including the current signal)
closes the popup; save failure restores the checked selection and displays an
error inside the popup. Visibility loss clears the edited slot, so dismissed
popups cannot apply a later selection. Telemetry, units and settings files
retain their existing behavior. There are no new image IDs or bitmaps.

This uses the proven RHMI popup mechanism, not an unverified native DropDownBox
XML tag. Layout/event consistency and target compilation are checked offline;
viewport size, scrolling and Back/focus behavior still need a parked HMI test.
