#include "plugin_factory.h"
#include "diagnostic_worker.h"
#include "diagnostic_gateway.h"
#include <sys/wait.h>
#include <stdio.h>

namespace { const unsigned kFlapPoll=0x464c4150u; }

class ExhaustFlap : public bmw::PluginApp {
    pid_t child_;
    int pipe_;
    unsigned generation_, ticks_, requested_;
    int accepted_;
    size_t used_;
    char result_[256];
    bool overflow_;

    void selection() {
        for(unsigned i=0;i<3;++i) updateModel(60u+i,accepted_==static_cast<int>(i));
    }
    void status(const char* text) { updateModel(50u,bmw::BasicString<char>(text)); }
    void error(const char* text) {
        updateModel(72u,bmw::BasicString<char>(text));
        bmw::Parcel show(true); triggerEvent(71u,show);
    }
    bool dismiss(const bmw::Parcel&) {
        bmw::Parcel hide(false); triggerEvent(71u,hide); return true;
    }
    void reap() {
        if(child_<=0) return;
        pid_t ended=waitpid(child_,0,WNOHANG);
        if(ended==child_ || (ended<0 && errno==ECHILD && kill(child_,0)!=0 && errno==ESRCH)) child_=-1;
    }
    void stopWorker() {
        ++generation_;
        if(pipe_>=0){close(pipe_);pipe_=-1;}
        reap();
        if(child_>0) kill(child_,SIGTERM);
    }
    void postPoll() {
        bmw::Parcel data; data.writeUInt32(kFlapPoll);data.writeUInt32(generation_);
        post(bmw::Message(0x40000003u,data),100u);
    }
    void finishResult() {
        while(used_ && (result_[used_-1]=='\n' || result_[used_-1]=='\r')) --used_;
        result_[used_]=0;
        const char* confirmed[]={"Confirmed: Exhaust auto","Confirmed: Exhaust open","Confirmed: Exhaust closed"};
        if(!overflow_ && !strcmp(result_,confirmed[requested_])) {
            accepted_=static_cast<int>(requested_);
            status(result_);
        }else{
            status("Request failed. Previous confirmation retained.");
            error(overflow_ ? "Invalid response from the diagnostic worker." :
                  used_ ? result_ : "No result received from the diagnostic worker.");
        }
        selection();
    }
    template<unsigned Mode> bool select(const bmw::Parcel&) {
        selection(); // A request alone does not confirm the actuator state.
        reap();
        if(pipe_>=0 || child_>0) return true;
        int channel[2];
        if(pipe(channel)<0){error("Could not start exhaust request.");return true;}
        ++generation_;requested_=Mode;ticks_=0;used_=0;overflow_=false;
        const char value[]={static_cast<char>('0'+Mode),0};
        const DiagnosticGateway gateway("/var/opt/hmi/data/ID5/Plugins/ExhaustFlap/gateway-ip.txt");
        const char* args[]={"/var/opt/hmi/data/ID5/Plugins/ExhaustFlap/exhaust-flap-worker-qnx",
                            "--host",gateway.host(),"--flap",value,0};
        if(fcntl(channel[0],F_SETFL,O_NONBLOCK)>=0 &&
           fcntl(channel[0],F_SETFD,FD_CLOEXEC)>=0 && fcntl(channel[1],F_SETFD,FD_CLOEXEC)>=0)
            child_=launch(args,channel[1]);
        close(channel[1]);
        if(child_<0){close(channel[0]);error("Could not start exhaust request.");return true;}
        pipe_=channel[0];status("Sending request...");postPoll();return true;
    }
public:
    ExhaustFlap(bmw::IDispatcher& d,bmw::BasicString<char> name,unsigned maj,unsigned min,
                bmw::RHMIInterfaceVersion version,const bmw::Bundle& cfg,const bmw::Bundle& res)
        : PluginApp(d,name,maj,min,version,cfg,res),child_(-1),pipe_(-1),generation_(0),
          ticks_(0),requested_(0),accepted_(-1),used_(0),overflow_(false) {}
    virtual ~ExhaustFlap(){stopWorker();}
    virtual bool onFinalize(){stopWorker();return true;}
    virtual bool onInit(){
        stopWorker();accepted_=-1;
        typedef bmw::Delegate<bool,const bmw::Parcel&> Action;
        Action action;action.m_obj=this;
        action.m_exec=&Action::execImpl<ExhaustFlap,&ExhaustFlap::select<0> >;addHandler(21u,action);
        action.m_exec=&Action::execImpl<ExhaustFlap,&ExhaustFlap::select<1> >;addHandler(22u,action);
        action.m_exec=&Action::execImpl<ExhaustFlap,&ExhaustFlap::select<2> >;addHandler(23u,action);
        action.m_exec=&Action::execImpl<ExhaustFlap,&ExhaustFlap::dismiss>;addHandler(73u,action);
        selection();status("No command confirmed in this session.");return true;
    }
    virtual bool invokeDataUpdate(unsigned key,const bmw::Parcel& data){
        if(key!=kFlapPoll) return PluginApp::invokeDataUpdate(key,data);
        unsigned generation;
        if(!data.readUInt32(generation)) return false;
        if(generation!=generation_) return true;
        if(pipe_>=0){
            char buffer[128];ssize_t n=read(pipe_,buffer,sizeof buffer);
            if(n>0){
                size_t room=sizeof result_-1-used_;
                size_t count=static_cast<size_t>(n);
                if(count>room){count=room;overflow_=true;}
                memcpy(result_+used_,buffer,count);used_+=count;
            }else if(n==0 || (errno!=EINTR && errno!=EAGAIN && errno!=EWOULDBLOCK)){
                close(pipe_);pipe_=-1;finishResult();
            }
        }
        reap();
        if((pipe_>=0 || child_>0) && ++ticks_>=300){
            stopWorker();status("Request timed out. Previous confirmation retained.");
            selection();error("Exhaust request timed out. Try again.");
        }else if(pipe_>=0 || child_>0) postPoll();
        return true;
    }
};
extern "C" {
PluginAppInfo pluginAppInfo={1,"ExhaustFlap","owner-development",1,create_app<ExhaustFlap>,destroy_app};
}
