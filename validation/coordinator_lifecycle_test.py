"""Run production worker-death ordering against synchronous CompletableFuture callbacks."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlaybackCoordinator.java').read_text()
a=s.index('        void died() {');opening=s.index('{',a);depth=1;b=opening+1
while depth:
 depth+=(s[b]=='{')-(s[b]=='}');b+=1
method=s[a:b]
a=s.index('    private boolean sameSource(');opening=s.index('{',a);depth=1;b=opening+1
while depth:
 depth+=(s[b]=='{')-(s[b]=='}');b+=1
source_method=s[a:b]
a=s.index('    private CompletableFuture<Slot> select(');opening=s.index('{',a);depth=1;b=opening+1
while depth:
 depth+=(s[b]=='{')-(s[b]=='}');b+=1
select_method=s[a:b]
fixture='''
import java.io.IOException;
import java.util.*;
import java.util.concurrent.*;
public class Check {
 static class Bundle extends HashMap<String,Object> {String getString(String key){return (String)get(key);} long getLong(String k){return getLong(k,0);} long getLong(String k,long v){return containsKey(k)?(Long)get(k):v;} boolean getBoolean(String k){return Boolean.TRUE.equals(get(k));}}
 Slot[] slots=new Slot[4];Slot active;int stopped,unbound,releases,allocations;
 void terminate(){stopped++;}void unbindService(Object ignored){unbound++;}
 class Slot {
  int index=0;long epoch,exitPosition;CompletableFuture<Bundle> stable;boolean retired,retained=true,bound=true;
  Bundle source=new Bundle(),checkpoint=new Bundle();Object connection=new Object();
  CompletableFuture<Void> ready=new CompletableFuture<>(),gone=new CompletableFuture<>();
  Map<Integer,CompletableFuture<Bundle>> pending=new HashMap<>();
  METHOD
 }
 SOURCE_METHOD
 SELECT_METHOD
 CompletableFuture<Slot> selectPreloadOwner(Bundle request){return freeSlot();}
 CompletableFuture<Slot> freeSlot(){allocations++;return CompletableFuture.completedFuture(new Slot());}
 CompletableFuture<Void> release(Slot slot){releases++;slot.retained=false;return CompletableFuture.completedFuture(null);}
 static void check(boolean yes,String reason){if(!yes)throw new AssertionError(reason);}
 public static void main(String[] args){
  Check c=new Check();Slot dead=c.new Slot();c.slots[0]=dead;dead.retired=true;
  CompletableFuture<Bundle> pendingRequest=new CompletableFuture<>();dead.pending.put(1,pendingRequest);
  CompletableFuture<Bundle> observed=pendingRequest.whenComplete((reply,error)->check(c.slots[0]==null&&dead.retired&&dead.source==null,"Request callback saw dead worker as reusable")).handle((r,e)->{check(e instanceof CompletionException&&e.getCause() instanceof IOException,"Request callback rejected ordering");return null;});
  CompletableFuture<Void> observer=dead.gone.thenRun(()->{
   check(c.slots[0]==null,"Death acknowledgement exposed stale slot to synchronous selection");
   Slot replacement=c.new Slot();c.slots[0]=replacement;
  });
  dead.died();observed.join();observer.join();
  check(c.slots[0]!=null&&c.slots[0]!=dead,"Old callback removed replacement worker");
  check(c.stopped==0&&c.unbound==1&&dead.epoch==1&&!dead.retained&&dead.checkpoint==null,"Retirement cleanup changed");
  dead.died();check(c.unbound==1&&dead.epoch==1,"Death notification was not idempotent");
  Slot playing=c.new Slot();c.slots[0]=playing;c.active=playing;
  CompletableFuture<Bundle> activeRequest=new CompletableFuture<>();playing.pending.put(1,activeRequest);
  CompletableFuture<Boolean> stoppedFirst=activeRequest.handle((r,e)->c.stopped==1);
  playing.died();check(stoppedFirst.join(),"Active error replied before termination began");
  check(c.stopped==1&&c.slots[0]==null,"Unexpected active death did not stop the owner");
  Check fourth=new Check();Slot last=fourth.new Slot();last.index=3;fourth.slots[3]=last;last.died();
  check(fourth.slots[3]==null&&last.gone.isDone()&&!last.retained,"Fourth worker death leaked ownership");
  Check fresh=new Check();Slot held=fresh.new Slot();Bundle request=new Bundle();
  for(String name:new String[]{"cacheScope","preloadScope","source","audio"}){held.source.put(name,name);request.put(name,name);}
  held.source.put("frameKey","old-page");request.put("frameKey","new-page");
  check(fresh.sameSource(held,request),"A replacement page window invalidated the same media");
  request.put("cacheScope","other-account");check(!fresh.sameSource(held,request),"Another account reused retained media");
  request.put("cacheScope","cacheScope");request.put("source","other-video");check(!fresh.sameSource(held,request),"Another video reused retained media");
  request.put("source","source");request.put("position",300L);Bundle checkpoint=new Bundle();checkpoint.put("position",500L);
  fresh.slots[0]=held;held.stable=CompletableFuture.completedFuture(checkpoint);
  check(fresh.select(request).join()==held&&fresh.releases==1&&fresh.allocations==0,"Changed seek unnecessarily allocated a cold worker for the same media");
  System.out.println("Worker death, synchronous reuse, replacement ownership and duplicate death passed");
 }
}
'''.replace('SOURCE_METHOD',source_method).replace('SELECT_METHOD',select_method).replace('METHOD',method)
with tempfile.TemporaryDirectory(prefix='coordinator-lifecycle-') as d:
 p=Path(d);(p/'Check.java').write_text(fixture)
 subprocess.run(['javac','-d',d,str(p/'Check.java')],check=True)
 subprocess.run(['java','-ea','-cp',d,'Check'],check=True)
