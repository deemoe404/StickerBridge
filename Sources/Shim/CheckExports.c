#include <dlfcn.h>
#include <stdio.h>
#include <string.h>
int main(void){
 const char *path="/System/Library/PrivateFrameworks/Stickers.framework/Stickers";
 void *lib=dlopen(path,RTLD_LOCAL|RTLD_LAZY);
 if(!lib){puts(dlerror());return 2;}
 char buf[2048];int bad=0,good=0;
 while(fgets(buf,sizeof(buf),stdin)){
   buf[strcspn(buf,"\n")]=0;
   if(buf[0]!='_'||!dlsym(lib,buf+1)){printf("missing %s\n",buf);bad++;}else good++;
 }
 printf("%d symbols validated, %d missing\n",good,bad);return bad!=0;
}
