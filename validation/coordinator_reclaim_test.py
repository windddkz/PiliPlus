"""Exercise all four slot indices through production pressure and expiry handlers."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlaybackCoordinator.java').read_text()
def method(signature):
 start=source.index(signature);end=source.index('{',start)+1;depth=1
 while depth:
  depth+=(source[end]=='{')-(source[end]=='}');end+=1
 return source[start:end]
fixture='''
import java.util.*;import java.util.concurrent.*;
class Base {public void onTrimMemory(int level){}}
public class Check extends Base {
 static final int TRIM_MEMORY_RUNNING_LOW=10,TRIM_MEMORY_UI_HIDDEN=20;
 static class SystemClock {static long now;static long elapsedRealtime(){return now;}}
 static class OfficialMediaCache {static final long TTL_MILLIS=1200000;}
 static class Handler {void postDelayed(Runnable task,long delay){}}
 static class Slot {boolean retained=true,retired;long touched;}
 Handler main=new Handler();Slot[] slots={new Slot(),new Slot(),new Slot(),new Slot()};Slot active;
 CompletableFuture<Void> tail=CompletableFuture.completedFuture(null);int released,retired;
 CompletableFuture<Void> release(Slot slot){released++;slot.retained=false;return CompletableFuture.completedFuture(null);}
 CompletableFuture<Void> retire(Slot slot){retired++;slot.retired=true;return CompletableFuture.completedFuture(null);}
 METHODS
 static void check(boolean value){if(!value)throw new AssertionError();}
 public static void main(String[] args){
  for(int foreground=0;foreground<4;foreground++){
   Check c=new Check();c.active=c.slots[foreground];c.onTrimMemory(TRIM_MEMORY_UI_HIDDEN);c.tail.join();check(c.retired==0);
   c.onTrimMemory(TRIM_MEMORY_RUNNING_LOW);c.tail.join();check(c.retired==3&&!c.active.retired);
   Check expiry=new Check();expiry.active=expiry.slots[foreground];SystemClock.now=1200000;
   int fresh=(foreground+1)%4;expiry.slots[fresh].touched=SystemClock.now;
   expiry.expire();expiry.tail.join();check(expiry.released==2&&expiry.active.retained&&expiry.slots[fresh].retained);
  }
  Check pending=new Check();CompletableFuture<Void> barrier=new CompletableFuture<>();pending.tail=barrier;
  pending.onTrimMemory(TRIM_MEMORY_RUNNING_LOW);check(pending.retired==0);barrier.completeExceptionally(new RuntimeException("old operation"));pending.tail.join();check(pending.retired==4);
  System.out.println("All active indices protected during pressure and expiry; queued failure still reclaims all idle slots");
 }
}
'''.replace('METHODS',method('    private void expire()')+'\n'+method('    @Override public void onTrimMemory('))
with tempfile.TemporaryDirectory(prefix='coordinator-reclaim-') as temp:
 p=Path(temp);(p/'Check.java').write_text(fixture)
 subprocess.run(['javac','-d',temp,str(p/'Check.java')],check=True)
 subprocess.run(['java','-ea','-cp',temp,'Check'],check=True)
