#ifndef EVO_HUD_FEED_H
#define EVO_HUD_FEED_H
#include <stdint.h>
#include <string.h>
// Keep the fork's private HUD IPC clear of upstream WarmDeck (42862),
// ShiftDeck (42863), LaunchDeck (42864) and gauge arbitration (42870..42879).
enum { HUD_FEED_PORT=42882,HUD_BOOST_PORT=42883,HUD_STATUS_PORT=42884 };
struct hud_feed {char magic[4];uint64_t sent_ms;int rpm,nav_idle;};
struct hud_status {char magic[4];int state,host;char detail[160];};
inline bool hud_feed_valid(const hud_feed& f,uint64_t now){
    return !memcmp(f.magic,"HUD1",4)&&f.sent_ms&&f.sent_ms<=now&&now-f.sent_ms<1000&&
        f.rpm>=-1&&f.rpm<=10000&&(f.nav_idle==0||f.nav_idle==1);
}
#endif
