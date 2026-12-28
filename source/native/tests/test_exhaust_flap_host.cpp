#include "fake_bmw.h"
#include "diagnostic_worker.h"
#include <string>
#include <vector>
static std::vector<std::string> launched_args;
static pid_t capture_launch(const char* const* args,int){
    launched_args.clear();
    for(unsigned i=0;args[i];++i)launched_args.push_back(args[i]);
    return -1; // Exercise launch failure without starting any process.
}
#define launch capture_launch
#include "../src/plugins/exhaust_flap.cpp"
#undef launch
#include <assert.h>

static bmw::IDispatcher& dispatcher(){static char storage[16];return *reinterpret_cast<bmw::IDispatcher*>(storage);}
static const bmw::Bundle& bundle(){static char storage[16];return *reinterpret_cast<const bmw::Bundle*>(storage);}
static void deliver(ExhaustFlap& app,unsigned generation){bmw::Parcel data;data.writeUInt32(generation);app.invokeDataUpdate(kFlapPoll,data);}
static void reply(ExhaustFlap& app,unsigned mode,const char* text){
    int channel[2];assert(pipe(channel)==0);
    assert(write(channel[1],text,strlen(text))==static_cast<ssize_t>(strlen(text)));
    close(channel[1]);
    app.pipe_=channel[0];app.used_=0;app.overflow_=false;app.requested_=mode;app.ticks_=0;
    for(unsigned i=0;i<8 && app.pipe_>=0;++i)deliver(app,app.generation_);
    assert(app.pipe_<0);
}
int main(){
    bmw::RHMIInterfaceVersion version={1};
    ExhaustFlap app(dispatcher(),bmw::BasicString<char>("ExhaustFlap"),1,0,version,bundle(),bundle());
    fake_reset();assert(app.onInit());
    assert(app.accepted_==-1 && app.pipe_==-1 && app.child_==-1 && fake_posts.empty());
    bmw::Parcel event;
    for(unsigned mode=0;mode<3;++mode){
        assert(fake_fire(0,21+mode,event));
        assert(launched_args.size()==5 && launched_args[0]=="/var/opt/hmi/data/ID5/Plugins/ExhaustFlap/exhaust-flap-worker-qnx");
        assert(launched_args[1]=="--host" && launched_args[3]=="--flap" && launched_args[4]==std::string(1,'0'+mode));
        assert(app.accepted_==-1 && app.pipe_==-1 && fake_events.back().visible);
        assert(fake_fire(0,73,event));
    }
    fake_events.clear();
    reply(app,1,"Confirmed: Exhaust open\n");assert(app.accepted_==1 && fake_events.empty());
    reply(app,2,"Exhaust closed refused by DME (NRC 22)\n");
    assert(app.accepted_==1 && fake_events.back().id==71 && fake_events.back().visible);
    const size_t count=fake_events.size();deliver(app,app.generation_);assert(fake_events.size()==count);
    assert(fake_fire(0,73,event));assert(!fake_events.back().visible);
    reply(app,2,"Confirmed: Exhaust open\n");assert(app.accepted_==1 && fake_events.back().visible);
    reply(app,0,"");assert(app.accepted_==1);
    char oversized[400];memset(oversized,'x',sizeof oversized-1);oversized[399]=0;
    reply(app,2,oversized);assert(app.accepted_==1 && app.overflow_);
    reply(app,0,"Confirmed: Exhaust auto\n");assert(app.accepted_==0);
    // A reply from a previous generation cannot alter the current request.
    app.requested_=2;unsigned ticks=app.ticks_;deliver(app,app.generation_-1);assert(app.ticks_==ticks && app.accepted_==0);
    int channel[2];assert(pipe(channel)==0);fcntl(channel[0],F_SETFL,O_NONBLOCK);
    app.pipe_=channel[0];app.ticks_=299;deliver(app,app.generation_);close(channel[1]);
    assert(app.pipe_<0 && app.accepted_==0 && fake_events.back().visible);
    app.onFinalize();assert(app.pipe_<0);
    puts("PASS ExhaustFlap: no automatic command, confirmed selection, failure retains state, modal OK, overflow, stale timer and timeout");
}
