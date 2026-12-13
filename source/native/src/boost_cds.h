#ifndef BD_BOOST_CDS_H
#define BD_BOOST_CDS_H
#include "gauge_core.h"

/* Build a display snapshot without renewing diagnostic timestamps from CDS.
 * The same snapshot drives tiles and alerts, including temperatures from CDS. */
template<class Telemetry>
inline bd_frame bd_cds_snapshot(const bd_frame& diagnostic,Telemetry& cds,uint64_t now,bool visible) {
    bd_frame view=diagnostic;
    for(unsigned i=0;i<BD_COUNT;++i){
        const uint64_t elapsed=diagnostic.sent_ms&&now>=diagnostic.sent_ms?now-diagnostic.sent_ms:999999;
        const uint64_t age=elapsed+diagnostic.age_ms[i];
        view.age_ms[i]=age>999999?999999:static_cast<unsigned>(age);
    }
    const unsigned signals[]={BD_RPM,BD_SPEED,BD_COOLANT,BD_OIL_TEMP,BD_ACCELERATOR,BD_AMBIENT};
    const unsigned channels[]={0,1,2,3,5,8};
    for(unsigned i=0;i<sizeof signals/sizeof signals[0];++i){
        double value=0;uint64_t sampled=0;const unsigned slot=signals[i];
        view.valid&=~(1u<<slot);
        if(cds.getSample(channels[i],now,value,sampled)&&sampled&&sampled<=now){
            view.value[slot]=value;view.age_ms[slot]=static_cast<unsigned>(now-sampled);view.valid|=1u<<slot;
        }
    }
    view.sent_ms=now;
    if(!visible)view.valid=0;
    return view;
}

/* CDS channels are canonical values, not diagnostic wire slots. */
inline int bd_cds_slot(unsigned signal) {
    switch (signal) {
    case BD_RPM: return 0;
    case BD_SPEED: return 1;
    case BD_COOLANT: return 2;
    case BD_OIL_TEMP: return 3;
    case BD_ACCELERATOR: return 5;
    case BD_AMBIENT: return 8;
    default: return -1;
    }
}
inline unsigned bd_diagnostic_mask(unsigned selected) {
    for (unsigned i=0;i<BD_COUNT;++i)
        if (bd_cds_slot(i)>=0 || i==BD_TRANS || i==BD_ETHANOL) selected &= ~(1u<<i);
    return selected;
}
/* Pressure keeps the validated bar/kPa convention; Evo exposes temperature
 * and speed units independently. Never infer one from the other. */
inline bool bd_evo_reading(unsigned signal, double raw, unsigned temperature,
                           unsigned speed, double& value, const char*& unit) {
    value=bd_display_value(signal,raw,1);
    unit=bd_unit(signal,1);
    if (signal==BD_IAT || signal==BD_TRANS || signal==BD_COOLANT ||
        signal==BD_OIL_TEMP || signal==BD_AMBIENT || signal==BD_CAT_TEMP || signal==BD_IC_COOLANT) {
        if (temperature!=1 && temperature!=2) return false;
        value=temperature==2 ? raw*1.8+32 : raw;
        unit=temperature==2 ? "\260F" : "\260C";
    } else if (signal==BD_SPEED) {
        if (speed!=1 && speed!=2) return false;
        value=speed==2 ? raw/1.609344 : raw;
        unit=speed==2 ? "mph" : "km/h";
    }
    return true;
}
#endif
