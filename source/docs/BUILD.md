# Build and deploy

Run commands from `source/`. Host tests use a C compiler, Make, and Python 3. No car or BMW files are needed for these tests.

```sh
make -C native test
python3 tools/test_probe_signals.py
```

Run `make -C native test-launch-records` for the [LaunchDeck file and I/O checks](LAUNCH-RECORDS.md).
The host suite uses [isolated UDP receivers](../native/tests/udp_test_socket.py) to avoid project IPC ports.

## Native payload

### Obtaining the QNX toolchain

The build script selects QNX SDP 6.5 Linux x86 tools and ARM GCC 4.4.2
(`qcc -V4.4.2,gcc_ntoarmv7le`, with the corresponding C++98 compiler). Obtain
the installer and license through QNX or another source authorized to provide
them under the applicable license.

Check your existing entitlement through myQNX and the official
[QNX Download Center](https://www.qnx.com/download/), which lists products,
updates, and legacy products. If the matching legacy installer or entitlement
is unavailable, ask [QNX licensing](https://qnx.software/en/contact) whether
SDP 6.5 and its required compiler can legitimately be supplied for this use.
Customers with a support plan can use the support portal linked on that page.
Availability and permission for this legacy toolchain must be confirmed;
the public catalog alone does not establish either.

The currently advertised [30-day evaluation](https://www.qnx.com/products/evaluation/)
is for SDP 8.0 and commercial projects. It does not establish entitlement to
SDP 6.5 or compatibility with this build. Confirm license terms, compiler
components, and vendor-supported host requirements before installing.
Keep SDK files, license material, and private BMW link inputs outside public
commits. Host tests above remain available without the proprietary toolchain.

### Build with licensed inputs

1. Prepare a licensed QNX SDP 6.5 Linux x86 toolchain with ARM GCC 4.4.2. Set `QNX_HOST`, `QNX_TARGET`, and `QNX_CONFIGURATION` if your installation differs from the paths in `native/build.sh`.

```sh
mkdir -p native/frameworks
ssh root@HEAD_IP 'cat /opt/hmi/ID5/lib/libAppFramework.A.so' > native/frameworks/libAppFramework.A.so
ssh root@HEAD_IP 'cat /opt/hmi/ID5/lib/libCoreFramework.A.so' > native/frameworks/libCoreFramework.A.so
shasum -a 256 native/frameworks/*.so
```

   Replace `HEAD_IP` with the head-unit SSH IP. Use a binary-safe transfer. If the old SSH server needs a legacy algorithm, configure it for that specific ENET connection. On a split-node unit (`uname -a` reports `hu-jacinto`), `/opt/hmi/ID5/lib` is empty on the SSH node; read the libraries over Qnet under `/net/hu-omap/fs/sda0/...` instead (see [Split-node units](PORTING.md#split-node-units)). Use the head unit's existing library copies as link inputs. Where SDK linker versions differ, set `NBTEVO_RUNTIME_DIR` to a private directory with matching `libm.so.2`, `libsocket.so.3`, and `libstdc++.so.6` from the authorized unit or its reference image. The build also accepts `NBTEVO_FRAMEWORKS_DIR`.
3. Generate the RHMI resources with Python and Pillow. The scripts use host fonts, so image bytes can differ across hosts. DejaVu fonts are the fallback on Linux.

```sh
python3 -m pip install Pillow
sh native/build.sh
```

The script builds the native libraries and diagnostic workers. The dashboard diagnostic workers use the [MOST fallback](MOST.md), which loads the DSI library at runtime. The MHD+ Suite package also includes a dedicated Exhaust Flap worker as `MhdMaps/exhaust-flap-worker-qnx`. It uses the PR #29 commands and the shared HSFZ-to-MOST fallback. Use `tools/merge_exhaust_flap_page.py` to assemble the submenu from the original flap artwork and the MHD+ Suite image archive. The packaged XML and matching image archives must be deployed together.

Run `make -C native assets` from the source directory to regenerate the BoostDeck layout and dial artwork. The target uses the base artwork from the dashboard package and stages the matching MHD and ShiftDeck images alongside their manifests. The alert chime is a separate invocation of the BoostDeck worker and uses the
head unit's preferred QNX PCM playback route.
[QNX PCM playback documentation](https://www.qnx.com/developers/docs/6.5.0SP1/neutrino/audio/pcm.html)

## New firmware

Use the [car identification steps](../../AgentReadMe.md#identify-the-car), the [porting workflow](PORTING.md), and the [read-only capture tool](../tools/capture_headunit.py) to collect the platform, display, and framework evidence before building a candidate profile.

Read `/opt/sys/etc/nbt_version.txt`, `uname -a`, and `/opt/sys/bin/LayerManagerControl get screen 0` over SSH. Record the on-screen version and known iDrive pixel resolution if the corresponding automatic query fails. Compare the two framework hashes with the reference table in `AgentReadMe.md`. A firmware code with an exact match for both framework hashes can reuse the existing installer profile. For a different pair, compare static ABI evidence with the already tested reference using `tools/audit_framework_abi.py` with `pyelftools` and `capstone`. Verify all imported symbols, constructor signatures, and vtable slots, then run a parked load and lifecycle test on that firmware. Static similarity alone does not establish runtime compatibility. Add a firmware entry only with matching evidence. Keep firmware approval separate from the vehicle's DME/EGS signal mapping.

The committed [framework fingerprint](../native/framework-fingerprint.json) lets you run this audit with only your own captured pair. It holds the symbol names, sizes, vtable relocation slots, and SHA-256 digests of the NBTevo_N18032I reference pair for the functions the packaged plugins import. It contains no framework code. Install the two Python packages, extract the plugin libraries from [packages/](../../packages/), and audit all of them in one run:

```sh
python3 -m pip install pyelftools capstone
python3 tools/audit_framework_abi.py \
  --fingerprint native/framework-fingerprint.json \
  --installed-dir /private/candidate-frameworks \
  --plugin /private/plugins/lib*.so --report /private/abi-report.json
```

The published ten-build [static comparison](COMPATIBILITY.md#static-framework-checks) used S19221I as its reference. To compare against a reference pair you hold yourself, pass its directory:

```sh
python3 tools/audit_framework_abi.py \
  --reference-dir /private/reference-frameworks \
  --installed-dir /private/candidate-frameworks \
  --plugin native/out/libBoostDeck.so --report /private/boostdeck-abi-report.json
```

After changing a plugin's framework imports, regenerate the fingerprint from the private reference pair with `--reference-dir`, `--plugin` for every packaged plugin, `--emit-fingerprint native/framework-fingerprint.json`, and `--label`. `native/tests/test_fingerprint.py` checks that the fingerprint covers the packaged plugin imports and expected vtables.

Inspect the report's limitations. The tool checks required imports, function instruction prefixes, and expected vtable relocation slots. It does not simulate HMI calls or prove that a matched framework works at runtime.

## Fork-only HUD Gauges (retired upstream)

The optional renderer uses the licensed [NBT-AAD reference source](https://github.com/Sq00ky/Supra-iDrive6-Android-Auto/tree/47ff0ae89712f2b5cbfe743cc8b7ff413ed235cc/milestone-7). Upstream `native/build.sh` no longer builds HUD; use the fork-specific PowerShell helper below. HUD retains the original 6WA handle map and factory-navigation ownership checks. A cluster that rejects the reference handles still requires a parked HUD protocol capture for porting.

Upstream retired HUD Gauges in v0.7.18. This fork retains its source and the
original `packages/hud-gauges.zip` for optional comparisons. For the Evo Y
comparison, run `tools/build-hud-upstream.ps1` and
`tools/check-hud-upstream.ps1` from the repo root with PowerShell. The script
builds against the local Evo framework pair and pins a compatible licensed
NBT-AAD dependency from the neighboring Git repository. It prepares the exact
upstream package and a CDS-RPM version; `native/src/workers/hud_shape.cpp` is unchanged.
See [HUD source notes](HUD-EVO-Y.md) for the dependency revision.

Install explicitly with `Install-Evo.cmd -Apps HudTest -HudVariant UpstreamCds`
(CDS RPM, boost unavailable) or `-HudVariant Upstream` (original HSFZ reader).
The old line renderer remains `-HudVariant Legacy`, the existing default.
These variants use the same plugin folder/connector; install one and restart
HMI manually. Navigation handover remains upstream behavior and needs a vehicle
test. The failed passive observer remains quarantined.

## Evo Y candidate and configurable BoostDeck

`tools/build-dashboard.ps1` builds against the local Evo Y frameworks. ShiftDeck
remains CDS-only. BoostDeck now uses the upstream nine-tile configuration UI,
with the upstream collector forced to MOST, a local N20 calibration adapter and CDS channels. Both read units
from Evo; manual unit actions are removed during staging.

BoostDeck's plugin and core use `BD_CONFIGURABLE`. The upstream worker uses
`BD_EVO_PROFILE` for the local calibration adapter; both exchange NBG8. Rebuild and deploy the plugin and worker together. The historical stock
NBG5 (nine fields, slot 8 is oil temperature) is incompatible with upstream NBG5
(eleven fields). It remains isolated behind `evo_y_*` for legacy tests and tools;
HUD and other existing consumers retain their current data formats.

BoostDeck stages `manifests/BoostDeck.xml` with a caption-free card background.
The renderer supplies the selected caption and value per tile. Layouts are
saved outside Plugins in `BoostDeck.signals`, with separate gasoline/diesel
choices; colors use `BoostDeck.prefs`. The legacy `BoostDeck-EvoY.xml` is no
longer selected by the current staging script.

LaunchDeck, RoadJet and BEAMer are also cross-built and staged with their
matching image archives. Select them using `Install-Evo.cmd -Apps LaunchDeck,RoadJet,BEAMer`
or individual `-Apps` names. Their upstream diagnostic paths remain unchanged.

The same build now includes WarmDeck, HybridDeck, MhdMaps (both its map worker
and independent exhaust worker), Bootmod3Suite and MgFlasher. `-Apps All` selects
all 13 native Evo apps, including the optional HUD and all three tuning menus.
With no parameters the installer selects only BoostDeck. Named groups were
removed; CSV names are supported by the Windows launcher as well as PowerShell.
The shared inventory is `tools/EvoApps.ps1`. Run `tools/test_evo_apps.ps1` with
PowerShell, followed by `tools/test_deploy.ps1` and the host batch-deploy tests
to exercise a complete 13-app install, restore and rollback.


The upstream tree is organized as native/src/{common,ipc,plugins,workers},
with RHMI resources under native/manifests and asset tools under source/tools.
The local dashboard build follows these paths and enables BD_CONFIGURABLE
for the CDS/MOST BoostDeck, including circular dials and fresh-data alerts.
It removes upstream manual unit pages. HUD variants follow the updated
per-session activation and MOST arbitration rules.

The merged ShiftDeck uses 21 shift targets from 6,000 to 8,000 RPM, CDS units,
and 10 RPM display increments. Its regenerated image archive is stored beside
the XML in `native/manifests/ShiftDeck_ALL_Images.zip`; the local builder uses
this archive rather than the older ShiftDeck graphics in `packages/dashboard.zip`.
Regenerate it with Pillow and `python3 tools/make_drive_apps.py` after changing
the layout or target definitions. The custom MOST-only BoostDeck does not expose
the upstream experimental DCT option, which is not implemented by that worker.

The last vehicle-confirmed working build remains commit `1eaeb8e` (20 November).
The fix for a busy optional HUD activity marker (`d2cc090`) has host tests only;
neither it nor this merge is a vehicle-validated replacement. Keep that distinction
when installing or investigating missing BoostDeck data.
