#ifndef BOOST_LOG_H
#define BOOST_LOG_H
#include <errno.h>
#include <sys/stat.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdio.h>
#include <string.h>

/* stderr belongs to the collector process, never HmiMain3D. Four files on
 * the HDD, rotated between polling cycles, approximately 1 MiB in total. */
static char bd_log_directory[256];
static int bd_log_active;
static int bd_log_rotate(void) {
    char source[320],destination[320]; int i,fd;
    for(i=2;i>=0;--i){
        if(i)snprintf(source,sizeof source,"%s/collector.%d.log",bd_log_directory,i);
        else snprintf(source,sizeof source,"%s/collector.log",bd_log_directory);
        snprintf(destination,sizeof destination,"%s/collector.%d.log",bd_log_directory,i+1);
        if(rename(source,destination)!=0 && errno!=ENOENT)return 0;
    }
    snprintf(source,sizeof source,"%s/collector.log",bd_log_directory);
    {struct stat st;if(lstat(source,&st)==0 && !S_ISREG(st.st_mode))return 0;}
    fd=open(source,O_WRONLY|O_CREAT|O_TRUNC,0600);
    if(fd<0)return 0;
    if(dup2(fd,2)<0){close(fd);return 0;}
    if(fd!=2)close(fd);
    return 1;
}
static inline int bd_log_open_directory(const char *directory) {
    struct stat st;
    if(strlen(directory)>=sizeof bd_log_directory)return 0;
    if(mkdir(directory,0700)!=0 && errno!=EEXIST)return 0;
    if(lstat(directory,&st)!=0 || !S_ISDIR(st.st_mode))return 0;
    strcpy(bd_log_directory,directory);
    setvbuf(stderr,0,_IONBF,0);
    bd_log_active=bd_log_rotate();
    return bd_log_active;
}
static int bd_log_start(void) {
#ifdef __QNX__
    struct stat hdd,nand,root;
    /* Never create a directory beneath a missing HDD mount on flash. */
    if(lstat("/mnt/share",&hdd)!=0 || !S_ISDIR(hdd.st_mode) ||
       stat("/var",&nand)!=0 || stat("/",&root)!=0 ||
       hdd.st_dev==nand.st_dev || hdd.st_dev==root.st_dev)return 0;
    return bd_log_open_directory("/mnt/share/ID6Apps-BoostDeck-logs");
#else
    return 0;
#endif
}
static void bd_log_tick(void) {
    struct stat st;
    if(!bd_log_active)return;
    flockfile(stderr);
    if(fstat(2,&st)==0 && st.st_size>=256*1024){
        if(!bd_log_rotate()){
            int fd=open("/dev/null",O_WRONLY);
            if(fd>=0){dup2(fd,2);if(fd!=2)close(fd);}
            bd_log_active=0;
        }
    }
    funlockfile(stderr);
}
#endif
