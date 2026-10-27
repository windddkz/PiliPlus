"""Exercise production slot selection with retained and prepared-media ownership."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
source = (root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlaybackCoordinator.java').read_text()
def method(signature):
    start=source.index(signature); opening=source.index('{',start); end=opening+1; depth=1
    while depth:
        depth+=(source[end]=='{')-(source[end]=='}');end+=1
    return source[start:end]
methods='\n'.join(method(s) for s in ['    private boolean sameSource(', '    private CompletableFuture<Slot> select(']+(['    private CompletableFuture<Slot> selectPreloadOwner('] if '    private CompletableFuture<Slot> selectPreloadOwner(' in source else []))
fixture=r'''
import java.util.*;
import java.util.concurrent.*;
public class Check {
 static class Bundle extends HashMap<String,Object>{String getString(String k){return (String)get(k);}long getLong(String k,long d){return containsKey(k)?(Long)get(k):d;}long getLong(String k){return getLong(k,0);}boolean getBoolean(String k){return Boolean.TRUE.equals(get(k));}}
 class Slot {int index;long epoch,exitPosition;boolean retired,retained=true;Bundle source=new Bundle(),checkpoint=new Bundle();CompletableFuture<Bundle> stable=CompletableFuture.completedFuture(checkpoint),probe=new CompletableFuture<>();CompletableFuture<Bundle> call(String op,Bundle data){probes++;return probe;}}
 Slot[] slots=new Slot[3];int releases,allocations,probes;boolean releaseFails;
 void trace(String s){}
 CompletableFuture<Slot> freeSlot(){allocations++;Slot fresh=new Slot();fresh.index=1;return CompletableFuture.completedFuture(fresh);}
 CompletableFuture<Void> release(Slot s){releases++;if(releaseFails)return CompletableFuture.failedFuture(new IllegalStateException("release"));s.retained=false;s.epoch++;return CompletableFuture.completedFuture(null);}
 METHODS
 static void check(boolean v,String why){if(!v)throw new AssertionError(why);}
 static Bundle request(){Bundle b=new Bundle();for(String k:new String[]{"cacheScope","preloadScope","source","audio"})b.put(k,k);b.put("preloadToken","prepared");b.put("position",50L);return b;}
 Slot old(){Slot s=new Slot();s.source.put("source","previous");slots[0]=s;return s;}
 static Bundle hit(boolean value){Bundle b=new Bundle();b.put("preloadAvailable",value);return b;}
 public static void main(String[] args){
  Check c=new Check();Slot owner=c.old();owner.probe.complete(hit(true));check(c.select(request()).join()==owner,"Prepared media was routed away from its owning process");check(c.releases==1&&c.allocations==0,"Direct handoff must release only the old player");
  Check miss=new Check();Slot m=miss.old();m.probe.complete(hit(false));check(miss.select(request()).join()!=m&&miss.releases==0,"Cache miss evicted retained playback");
  Check pending=new Check();Slot p=pending.old();p.stable=new CompletableFuture<>();p.probe.complete(hit(true));check(pending.select(request()).join()!=p&&pending.releases==0&&pending.probes==0,"Unsettled checkpoint discarded or waited on");
  Check failed=new Check();Slot f=failed.old();f.probe.completeExceptionally(new IllegalStateException("probe"));check(failed.select(request()).join()!=f&&failed.releases==0,"Probe failure evicted retained playback");
  Check late=new Check();Slot l=late.old();CompletableFuture<Slot> result=late.select(request());l.retired=true;l.probe.complete(hit(true));check(result.join()!=l&&late.releases==0,"Late probe reused retired worker");
  Check changed=new Check();Slot x=changed.old();CompletableFuture<Slot> changedResult=changed.select(request());x.epoch++;x.probe.complete(hit(true));check(changedResult.join()!=x&&changed.releases==0,"Probe result crossed slot generation");
  Check stop=new Check();Slot s=stop.old();stop.releaseFails=true;s.probe.complete(hit(true));try{stop.select(request()).join();throw new AssertionError("Release failure was hidden");}catch(CompletionException expected){}check(stop.allocations==0,"Failed release opened another worker");
  Check same=new Check();Slot held=same.old();held.source=request();held.checkpoint.put("position",50L);check(same.select(request()).join()==held&&same.probes==0&&same.releases==0,"Same-video restore lost priority");
  Check noToken=new Check();Slot nt=noToken.old();Bundle no=request();no.remove("preloadToken");check(noToken.select(no).join()!=nt&&noToken.probes==0,"Unidentified source probed native media");
  Check cold=new Check();check(cold.select(request()).join().index==1&&cold.probes==0,"Empty owner gained extra lookup");
  System.out.println("Direct preload ownership, miss, restore, checkpoint and async failure boundaries passed");
 }
}
'''.replace('METHODS',methods)
with tempfile.TemporaryDirectory(prefix='coordinator-preload-') as temp:
 p=Path(temp);(p/'Check.java').write_text(fixture);subprocess.run(['javac','-d',temp,str(p/'Check.java')],check=True);subprocess.run(['java','-ea','-cp',temp,'Check'],check=True)
