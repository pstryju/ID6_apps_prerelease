#ifndef BOOST_ENGINE_PROFILE_H
#define BOOST_ENGINE_PROFILE_H
/* Local calibration adapter for the upstream collector. Transport, scheduling,
 * arbitration and publication stay in boost_deck_worker.c / diag_link.c. */
#include "engine_profiles.h"

static const bd_engine_profile *evo_profile;

static int evo_profile_init(const char *executable, const char *selected) {
    char setting[16];
    if (!selected) {
        if (!bd_engine_profile_setting(executable,setting)) return 0;
        selected=setting;
    }
    if (!strcmp(selected,"auto")) return 1;
    evo_profile=bd_engine_profile_find(selected);
    return evo_profile && evo_profile->count;
}

static int evo_profile_apply(struct diag_link *link, struct dme_signal_slot *scale, int diesel,
                             unsigned *periods,unsigned *first_delay) {
    if (!evo_profile) {
        const unsigned dids[]={0xf150,0xf187,0xf189};
        unsigned i; int identity=0;
        for (i=0;i<3 && diag_running;++i) {
            unsigned char req[]={0x22,(unsigned char)(dids[i]>>8),(unsigned char)dids[i]};
            unsigned char ack[]={0x62,req[1],req[2]},reply[128]; unsigned negative;
            int n=diag_link_request(link,0x12,req,3,ack,3,reply,sizeof reply,2000,&negative);
            int match=n>=3 ? bd_engine_identification(reply+3,(size_t)n-3) : 0;
            if (match<0 || (match && identity && match!=identity)) return 0;
            if (match) identity=match;
        }
        if (!identity || !diag_running) return 0;
        evo_profile=&bd_engine_profiles[identity-1];
        if (!evo_profile->count) return 0;
    }
    memset(scale,0,10*sizeof *scale);
    if (!diesel) {
        unsigned i;
        for (i=0;i<evo_profile->count;++i) {
            const bd_profile_read *read=&evo_profile->reads[i];
            const bd_signal *s=&read->signal;
            unsigned at=read->slot==BD_COUNT ? 0 : read->slot+1;
            if (s->service!=0x22 || at>=10) continue;
            if(at<9){periods[at]=read->period_ms;first_delay[at]=read->period_ms;}
            scale[at].present=1; scale[at].did=s->identifier;
            scale[at].width=s->width; scale[at].is_signed=s->signed_value;
            scale[at].mul=s->scale; scale[at].div=1; scale[at].add=s->offset;
            scale[at].lo=s->minimum; scale[at].hi=s->maximum;
        }
    }
    return 1;
}

/* Preserve the captured invalid sentinels as well as exact N20 scaling. */
static int evo_profile_decode(unsigned did,const unsigned char *payload,size_t size,double *value) {
    unsigned i;
    if (!evo_profile) return -1;
    for (i=0;i<evo_profile->count;++i) {
        const bd_signal *s=&evo_profile->reads[i].signal;
        if (s->service==0x22 && s->identifier==did)
            return bd_signal_decode(s,payload,size,value);
    }
    return -1;
}
#endif
