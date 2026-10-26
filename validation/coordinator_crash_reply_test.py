"""Creation/open worker death must wait for owner death, not report a generic command error."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlaybackCoordinator.java').read_text()
methods=s[s.index('    private static boolean workerDied('):s.index('    private CompletableFuture<Bundle> dispatch(')]
fixture='''import java.io.*;import java.util.*;import java.util.concurrent.*;
public class Check {
 static class Bundle extends HashMap<String,Object>{Bundle(){}Bundle(Bundle v){super(v);}void putBoolean(String k,boolean v){put(k,v);}void putString(String k,String v){put(k,v);}void putInt(String k,int v){put(k,v);}}
 static class Messenger{} static class OfficialPlaybackService{static int REPLY=1;}static class Slot{int pid=42;}
 static class Owner{void unlinkToDeath(Object d,int flags){}}
 boolean terminating;int sent,stopped;Slot active=new Slot();Slot[] slots={new Slot()};long session=1;Owner owner=new Owner();Object ownerDeath=new Object();Messenger client=new Messenger();Bundle last;
 void terminate(){terminating=true;stopped++;}void send(Messenger m,int what,int id,long token,Bundle data){sent++;last=data;}
 METHODS
 static void check(boolean ok,String why){if(!ok)throw new AssertionError(why);}
 static CompletableFuture<Bundle> failed(Throwable e){CompletableFuture<Bundle> f=new CompletableFuture<>();f.completeExceptionally(e);return f;}
 public static void main(String[] args){
  for(String op:List.of("create","open")){
   Check c=new Check();c.reply(c.client,1,1,failed(new CompletionException(new IOException("worker_process_died"))),op).join();
   check(c.stopped==1&&c.sent==0,"Worker death escaped as ordinary error: "+op);
  }
  Check c=new Check();c.terminating=true;c.reply(c.client,1,1,failed(new IOException("worker_process_died")),"speed").join();check(c.sent==0,"Terminating owner replied before death");
  for(String op:List.of("create","open","preload")){
   Check x=new Check();x.reply(x.client,1,1,failed(new IOException("network_failed")),op).join();check(x.stopped==0&&x.sent==1&&Boolean.FALSE.equals(x.last.get("ok")),"Ordinary error terminated player");
  }
  Check background=new Check();background.reply(background.client,1,1,failed(new IOException("worker_process_died")),"preload").join();check(background.stopped==0&&background.sent==1,"Background preload failure killed active video");
  Check close=new Check();close.reply(close.client,1,1,CompletableFuture.completedFuture(new Bundle()),"close").join();check(close.sent==1&&close.owner==null&&close.session==0,"Close ownership cleanup regressed");
  System.out.println("PASS: create/open death waits for Binder, terminating replies suppressed, ordinary/preload errors and close preserved");
 }
}'''.replace('METHODS',methods)
with tempfile.TemporaryDirectory(prefix='coordinator-reply-') as temp:
 p=Path(temp)/'Check.java';p.write_text(fixture)
 subprocess.run(['javac','-d',temp,str(p)],check=True)
 subprocess.run(['java','-ea','-cp',temp,'Check'],check=True)
