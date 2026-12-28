#!/bin/sh
# Local candidate build only; does not install or connect to the vehicle.
set -eu
cd "$(dirname "$0")"
: "${NBTEVO_FRAMEWORKS_DIR:?Set NBTEVO_FRAMEWORKS_DIR to the target framework directory}"
export QNX_HOST="${QNX_HOST:-/opt/qnx650/host/linux/x86}"
export QNX_TARGET="${QNX_TARGET:-/opt/qnx650/target/qnx6}"
export QNX_CONFIGURATION="${QNX_CONFIGURATION:-/etc/qnx}"
export PATH="$QNX_HOST/usr/bin:$PATH"
out="${NBTEVO_OUTPUT_DIR:-out/dashboard}"
mkdir -p "$out"
frameworks="$NBTEVO_FRAMEWORKS_DIR"
for lib in libAppFramework.A.so libCoreFramework.A.so; do
    test -f "$frameworks/$lib" || { echo "Missing $lib" >&2; exit 1; }
done
c() { qcc -V4.4.2,gcc_ntoarmv7le -Wc,-std=c99 -D_QNX_SOURCE -Wc,-include -Wc,stddef.h -Wall -Wextra -Werror "$@"; }
cxx() { qcc -V4.4.2,gcc_ntoarmv7le_gpp -lang-c++ -Wc,-std=gnu++98 -D_QNX_SOURCE -Wall -Wextra -Werror "$@"; }
c -DPERF_LAB -DBD_STOCK_DME -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 -fPIC -c src/common/gauge_core.c -o "$out/core.o"
for item in BoostDeck:boost_deck ShiftDeck:shift_deck EngineCodes:engine_codes; do
    app=${item%:*}; src=${item#*:}
    extra=""; if [ "$app" = BoostDeck ]; then extra="-DBD_CONFIGURABLE"; fi
    core="$out/core.o"
    if [ "$app" = BoostDeck ]; then
        c -DPERF_LAB -DBD_CONFIGURABLE -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 -fPIC -c src/common/gauge_core.c -o "$out/configurable-core.o"
        core="$out/configurable-core.o"
    fi
    cxx -DPERF_LAB -DBD_STOCK_DME -DNATIVE_SHIFT_SMOOTH -DBD_NATIVE_CDS $extra -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 \
        -fno-strict-aliasing -fno-exceptions -fPIC -shared "src/plugins/$src.cpp" "$core" \
        "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" -lm -lsocket \
        -Wl,--allow-shlib-undefined "-Wl,-soname,lib$app.so" -o "$out/lib$app.so"
done
most="src/common/most/dsi_bind.c src/common/most/dsi_client.c src/common/most/most_link.c src/common/most/most_proto.c"
# New upstream menus use the upstream core and their published resource layouts.
c -Isrc -Isrc/common -O2 -fPIC -c src/common/gauge_core.c -o "$out/upstream-core.o"
c -Isrc -Isrc/common -O2 -fPIC -c src/common/dpf_core.c -o "$out/dpf-core.o"
for item in SportDeck:sport_deck DPFDeck:dpf_deck DeckAppearance:deck_appearance; do
    app=${item%:*}; src=${item#*:}; extra=""
    if [ "$app" = DPFDeck ]; then extra="$out/dpf-core.o"; fi
    cxx -DID6_NATIVE_APP_ACCENT -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 \
        -fno-strict-aliasing -fno-exceptions -fPIC -shared "src/plugins/$src.cpp" "$out/upstream-core.o" $extra \
        "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" -lm -lsocket \
        -Wl,--allow-shlib-undefined "-Wl,-soname,lib$app.so" -o "$out/lib$app.so"
done
c -Isrc -Isrc/common -Isrc/ipc -O2 src/workers/sport_deck_worker.c src/common/diag_link.c $most "$out/upstream-core.o" -lm -lsocket -o "$out/sportdeck-collector-qnx"
c -Isrc -Isrc/common -Isrc/ipc -O2 src/workers/dpf_deck_worker.c src/common/dpf_core.c src/common/obd_capabilities.c src/common/dpf_regen_capabilities.c src/common/diag_link.c $most "$out/upstream-core.o" -lm -lsocket -o "$out/dpfdeck-collector-qnx"
c -U_QNX_SOURCE -D_QNX_SOURCE= -O2 src/appearance/snow.c -lm -lsocket -o "$out/deck-snow-qnx"
c -U_QNX_SOURCE -D_QNX_SOURCE= -O2 src/appearance/accent_tool.c -lz -lm -o "$out/deck-accent-qnx"
# Standard upstream menus/workers use the validated Evo framework pair too.
# Keep these separate from the custom CDS/MOST BoostDeck and CDS ShiftDeck.
for item in WarmDeck:warm_deck HybridDeck:hybrid_deck MhdMaps:mhd_maps ExhaustFlap:exhaust_flap Bootmod3Suite:bootmod3_suite MgFlasher:mg_flasher; do
    app=${item%:*}; src=${item#*:}
    cxx -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 \
        -fno-strict-aliasing -fno-exceptions -fPIC -shared "src/plugins/$src.cpp" "$out/core.o" \
        "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" -lm -lsocket \
        -Wl,--allow-shlib-undefined "-Wl,-soname,lib$app.so" -o "$out/lib$app.so"
done
for item in warmdeck-collector:warm_deck hybriddeck-collector:hybrid_deck mhd-maps:mhd_maps exhaust-flap-worker:exhaust_flap bootmod3:bootmod3_suite mgflasher:mg_flasher; do
    worker=${item%:*}; src=${item#*:}
    c -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 "src/workers/${src}_worker.c" \
        src/common/diag_link.c $most "$out/core.o" -lm -lsocket -o "$out/$worker-qnx"
done
cxx -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 -fno-exceptions -fPIC -shared src/plugins/beamer.cpp \
    "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" \
    -Wl,--allow-shlib-undefined -Wl,-soname,libBEAMer.so -o "$out/libBEAMer.so"
c -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/workers/beamer_worker.c src/common/diag_link.c $most "$out/core.o" -lm -lsocket -o "$out/beamer-qnx"
cxx -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 -fno-exceptions -fPIC -shared src/plugins/road_jet.cpp "$out/core.o" \
    "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" -lm -lsocket \
    -Wl,--allow-shlib-undefined -Wl,-soname,libRoadJet.so -o "$out/libRoadJet.so"
c -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/workers/road_jet_worker.c src/common/diag_link.c $most "$out/core.o" -lm -lsocket -o "$out/road-jet-qnx"
c -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 -fPIC -c src/common/launch_timer.c -o "$out/launch_timer.o"
cxx -DPERF_LAB -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 -fno-exceptions -fPIC -shared src/plugins/launch_deck.cpp "$out/core.o" "$out/launch_timer.o" \
    "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" -lm -lsocket \
    -Wl,--allow-shlib-undefined -Wl,-soname,libLaunchDeck.so -o "$out/libLaunchDeck.so"
c -DNATIVE_FAST -DPERF_LAB -DSHIFT_DECK_ONLY -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/workers/shift_deck_worker.c src/common/diag_link.c $most "$out/core.o" -lm -lsocket -o "$out/shift-deck-qnx"
c -DENGINE_CODES_ONLY -DPERF_LAB -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/workers/engine_codes_worker.c src/common/diag_link.c $most "$out/core.o" -lm -lsocket -o "$out/engine-codes-qnx"
c -O2 -static fileops.c -o "$out/gaugedeck-fileops"
c -DDIAGNOSTIC_PROBE_ONLY -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/workers/evo_y_collector.c src/common/diag_link.c $most "$out/core.o" -lm -lsocket -o "$out/diagnostic-probe-qnx"
c -DBD_EVO_PROFILE -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/workers/boost_deck_worker.c src/workers/boost_tone.c src/common/diag_link.c $most "$out/configurable-core.o" -lm -lsocket -o "$out/boostdeck-collector-qnx"
c -DPERF_LAB -DBD_STOCK_DME -DBD_HUD_SOURCE -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/boost_most.c $most "$out/core.o" -lm -lsocket -o "$out/hud-boost-most-qnx"
c -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/most_probe.c $most "$out/core.o" -lm -lsocket -o "$out/most-probe-qnx"
c -DXDRIVE_ONLY -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 src/workers/xdrive_control_worker.c src/common/diag_link.c $most "$out/core.o" -lm -lsocket -o "$out/xdrive-control-qnx"
cxx -DXDRIVE_ONLY -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 -fno-exceptions -fPIC -shared src/plugins/xdrive_control.cpp \
    "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" -lsocket \
    -Wl,--allow-shlib-undefined -Wl,-soname,libXDriveControl.so -o "$out/libXDriveControl.so"
cxx -DPERF_LAB -DBD_STOCK_DME -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 -fno-exceptions -fPIC -shared src/hud_app.cpp "$out/core.o" \
    "$frameworks/libAppFramework.A.so" "$frameworks/libCoreFramework.A.so" -lsocket \
    -Wl,--allow-shlib-undefined -Wl,-soname,libHudTest.so -o "$out/libHudTest.so"
c -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 -c src/common/most/dsi_bind.c -o "$out/hud-dsi-bind.o"
c -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 -c src/common/most/dsi_client.c -o "$out/hud-dsi-client.o"
# HUD trace is quarantined after a target exit-time SIGSEGV and HU restart.
# Do not build a runnable observer until offline lifecycle/registration audit.
cxx -DPERF_LAB -DBD_STOCK_DME -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Ivendor/hud -O2 -fexceptions src/hud_display.cpp vendor/hud/hud_core.cpp \
    "$out/hud-dsi-bind.o" "$out/hud-dsi-client.o" "$out/core.o" -lsocket -lm -o "$out/hud-display-qnx"
