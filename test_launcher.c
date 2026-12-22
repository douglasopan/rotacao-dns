/* Linux smoke test: execute the actual x64 entry point with mock Windows APIs.
   Does not run PowerShell or change DNS. */
#define _GNU_SOURCE
#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/wait.h>
#include <unistd.h>
#define W __attribute__((ms_abi))
static unsigned callcount, failstart, pathseen, argsseen;
static const char expected[] = "C:\\Windows\\System32\\WindowsPowerShell\\v1.0\\powershell.exe";
static uint32_t W sysdir(uint16_t *b,uint32_t n){
    const char *s="C:\\Windows\\System32"; size_t len=strlen(s);
    assert(n>len && pathseen==1 && argsseen==1); for(size_t i=0;i<=len;i++) b[i]=s[i]; callcount++; return len;
}
static int W launch(const uint16_t *path,uint16_t *cmd,void *a,void *b,int inherit,
                    unsigned flags,void *env,void *cwd,uint32_t *si,uintptr_t *pi){
    assert(callcount++==1 && !a && !b && !inherit && flags==0x08000000 && !env && !cwd && *si==104);
    for(size_t i=0;i<=strlen(expected);i++) assert(path[i]==expected[i]);
    const char *prefix="powershell.exe -NoLogo -NoProfile -NonInteractive -STA -Command ";
    for(size_t i=0;i<strlen(prefix);i++) assert(cmd[i]==prefix[i]);
    assert(cmd[strlen(prefix)] != 0);
    if(failstart) return 0;
    pi[0]=17; pi[1]=19; return 1;
}
static uint32_t W waitprocess(uintptr_t h,uint32_t ms){
    assert(callcount++==2 && h==17 && ms==UINT32_MAX);return 0;
}
static int W getcode(uintptr_t h,uint32_t *code){
    assert(callcount++==3 && h==17); *code=23; return 1;
}
static int W closehandle(uintptr_t h){
    assert((callcount==4 && h==19)||(callcount==5 && h==17));callcount++;return 1;
}
static uintptr_t W stdhandle(uint32_t n){
    assert(failstart && callcount++==2 && n==(uint32_t)-12);return 27;
}
static int W writeout(uintptr_t h,char *s,uint32_t n,uint32_t *w,void *ov){
    assert(callcount++==3 && h==27 && !ov && n>0 && *s=='N');*w=n;return 1;
}
static void W end(uint32_t n){
    assert(callcount==(failstart?4:6));_exit(n);
}
static uint32_t u32(unsigned char *p){uint32_t v;memcpy(&v,p,4);return v;}

static void copywide(uint16_t *d,const char*s) { for(size_t i=0;i<=strlen(s);i++) d[i]=s[i]; }
static int eqwide(const uint16_t *d,const char*s) {
  for(size_t i=0;i<=strlen(s);i++) { if(d[i]!=(unsigned char)s[i]) return 0; }
  return 1;
}
static const char own_name[]="C:\\Tools\\RotacaoDNS-Bandeja.exe";
static const char own_cmd[]="\"C:\\Tools\\RotacaoDNS-Bandeja.exe\" --rotacao-boot";
static uint32_t W getmodule(uintptr_t h,uint16_t *buf,uint32_t len) {
  assert(h==0 && len==2048 && !pathseen);copywide(buf,own_name);return strlen(own_name);
}
static uint16_t * W getargs(void) {
  static uint16_t w[100];assert(pathseen==1);copywide(w,own_cmd);return w;
}
static int W setenvwin(const uint16_t *key,const uint16_t *value) {
  if(eqwide(key,"PANDOT_DNS_IMAGE")) { assert(eqwide(value,own_name) && !pathseen);pathseen++; }
  else { assert(eqwide(key,"PANDOT_DNS_ARGS") && eqwide(value,own_cmd) && !argsseen);argsseen++; }
  return 1;
}
int main(void){
    FILE *f=fopen("RotacaoDNS-Bandeja.exe","rb");assert(f);
    unsigned char raw[131072];size_t n=fread(raw,1,sizeof raw,f);assert(n>512);fclose(f);
    unsigned char *pe=raw+u32(raw+0x3c),*opt=pe+24,*secs=opt+240;
    assert(memcmp(pe,"PE\0\0",4)==0);
    size_t imagesz=u32(opt+56);
    unsigned char *mem=mmap(NULL,imagesz,PROT_READ|PROT_WRITE,
       MAP_PRIVATE|MAP_ANONYMOUS,-1,0);assert(mem!=MAP_FAILED);
    for(int i=0;i<4;i++){
        unsigned char *s=secs+i*40;uint32_t size=u32(s+16),rva=u32(s+12),off=u32(s+20);
        assert(off+size<=n && rva+size<=imagesz);memcpy(mem+rva,raw+off,size);
    }
    uintptr_t *iat=(uintptr_t*)(mem+u32(opt+112+12*8));
    uintptr_t mocks[]={(uintptr_t)sysdir,(uintptr_t)launch,(uintptr_t)waitprocess,(uintptr_t)getcode,
       (uintptr_t)closehandle,(uintptr_t)stdhandle,(uintptr_t)writeout,(uintptr_t)end,(uintptr_t)getmodule,(uintptr_t)getargs,(uintptr_t)setenvwin};
    memcpy(iat,mocks,sizeof mocks);
    assert(mprotect(mem+4096,4096,PROT_READ|PROT_EXEC)==0);
    void (W *entry)(void)=(void*)(mem+u32(opt+16));
    for(unsigned k=0;k<2;k++){
        pid_t pid=fork();assert(pid>=0);
        if(pid==0){failstart=k;entry();abort();}
        int st;assert(waitpid(pid,&st,0)==pid && WIFEXITED(st) && WEXITSTATUS(st)==(k?1:23));
    }
    puts("PASS: PE entry point forwarded child exit code and handled launch failure.");
}
