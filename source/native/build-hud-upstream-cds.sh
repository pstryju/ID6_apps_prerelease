#!/bin/sh
# Offline: preserve upstream hud_shape.cpp; replace only its data reader.
set -eu
cd "$(dirname "$0")"
: "${NBTEVO_FRAMEWORKS_DIR:?Missing local frameworks}"
: "${NBTAAD_SOURCE:?Missing licensed NBT-AAD source}"
export QNX_HOST="${QNX_HOST:-/opt/qnx650/host/linux/x86}"
export QNX_TARGET="${QNX_TARGET:-/opt/qnx650/target/qnx6}"
export QNX_CONFIGURATION="${QNX_CONFIGURATION:-/etc/qnx}"
export PATH="$QNX_HOST/usr/bin:$PATH"
out=out/hud-upstream-cds
mkdir -p "$out"
c() { qcc -V4.4.2,gcc_ntoarmv7le -Wc,-std=c99 -Wall -Wextra -Werror "$@"; }
cxx() { qcc -V4.4.2,gcc_ntoarmv7le_gpp -lang-c++ -Wc,-std=gnu++98 -Wall -Wextra -Werror "$@"; }
c -DPERF_LAB -DBD_STOCK_DME -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -O2 -fPIC -c src/common/gauge_core.c -o "$out/core.o"
qcc -V4.4.2,gcc_ntoarmv7le_gpp -lang-c++ -Wc,-std=gnu++0x -O2 -D_QNX_SOURCE \
    -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Ihud -I"$NBTAAD_SOURCE" src/workers/hud_shape.cpp src/workers/cds_reader.cpp \
    "$NBTAAD_SOURCE/cluster/hud_terminal.cpp" "$NBTAAD_SOURCE/most/client.cpp" "$NBTAAD_SOURCE/dsi_client.cpp" \
    "$out/core.o" -lsocket -lm -o "$out/hud-shape-qnx"
cxx -DHUD_CDS_SOURCE -DPERF_LAB -DBD_STOCK_DME -Isrc -Isrc/common -Isrc/ipc -Isrc/plugins -Isrc/workers -Isdk -O2 -fno-exceptions -fPIC -shared src/plugins/hud_menu.cpp "$out/core.o" \
    "$NBTEVO_FRAMEWORKS_DIR/libAppFramework.A.so" "$NBTEVO_FRAMEWORKS_DIR/libCoreFramework.A.so" -lsocket \
    -Wl,--allow-shlib-undefined -Wl,-soname,libHudTest.so -o "$out/libHudTest.so"
