"""Exercise the production preview bridge and its private data-slot ownership."""
from pathlib import Path
import os,subprocess,tempfile
root=Path(__file__).resolve().parents[1]
source=r'''
#define _GNU_SOURCE
#include <assert.h>
#include <stdint.h>
#include <stddef.h>
#include <sys/mman.h>
static uintptr_t base;
#define FIELD(p,o,T) (*(T *)((char *)(p)+(o)))
#include "initial_preview.h"
static int duration_calls,message_calls;
static void *expected_receiver;
static void duration(int64_t *out,int64_t value,int unit) {
 assert(value==0 && unit==2);duration_calls++;*out=19;
}
static void message(void *receiver,int command,int64_t delay) {
 assert(receiver==expected_receiver && command==4 && delay==19);message_calls++;
}
int main(void) {
 size_t size=0x2d9000;void *mapping=mmap(0,size,PROT_READ|PROT_WRITE,MAP_PRIVATE|MAP_ANONYMOUS,-1,0);
 assert(mapping!=MAP_FAILED);base=(uintptr_t)mapping;
 uintptr_t *slot=(uintptr_t *)(base+0x2d8ac8);
 initial_preview_deferred=1;
 assert(replace_initial_preview(1)==0 && *slot==(uintptr_t)initial_preview && !initial_preview_deferred);
 assert(replace_initial_preview(1)==-1);
 preview_duration=duration;preview_message=message;
 uintptr_t vt[4]={8,0,0,0},looper[16]={0},owner[4]={0};
 looper[0]=(uintptr_t)&vt[3];owner[2]=(uintptr_t)looper;expected_receiver=(char *)looper+8;
 request_preview(owner,base+0x11c76c);assert(duration_calls==1 && message_calls==1);
 initial_preview_deferred=1;
 request_preview(owner,base+0x11c76c);assert(message_calls==1 && duration_calls==1);
 request_preview(owner,base+0x11e000);assert(message_calls==2);
 request_preview(owner,base+0x11c768);assert(message_calls==3);
 initial_preview_deferred=0;request_preview(owner,base+0x11c76c);assert(message_calls==4);
 owner[2]=0;request_preview(owner,0);assert(message_calls==4);
 initial_preview_deferred=1;assert(replace_initial_preview(0)==0 && *slot==0 && !initial_preview_deferred);
 *slot=1;assert(replace_initial_preview(1)==-1 && *slot==1);
 assert(replace_initial_preview(0)==-1 && *slot==1);
 *slot=0;assert(replace_initial_preview(1)==0);
 *slot=1;assert(replace_initial_preview(0)==-1 && *slot==1);
 *slot=(uintptr_t)initial_preview;assert(replace_initial_preview(0)==0 && *slot==0);
 assert(!munmap(mapping,size));
}
'''
with tempfile.TemporaryDirectory(prefix='initial-preview-',dir=os.environ.get('TMPDIR')) as d:
 p=Path(d);(p/'test.c').write_text(source)
 subprocess.run(['cc','-std=c11','-Wall','-Wextra','-Werror','-I',str(root/'android/official_audio'),str(p/'test.c'),'-o',str(p/'test')],check=True)
 subprocess.run([str(p/'test')],check=True)
print('Initial preview: caller scoping, reset, original dispatch, null looper and data-slot ownership passed')
