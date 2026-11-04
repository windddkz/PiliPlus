"""Exercise production command deadlines without sleeping or killing a process."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'android/app/src/main/java/com/example/piliplus/official/OfficialPlayerPlugin.java').read_text()
start = source.index('    private void send(String op, Bundle data,')
method = source[start:source.index('    private boolean receive(', start)]
fixture = r'''
import java.util.*;
public class CommandTimeoutTest {
 static class Bundle extends HashMap<String,Object> {
  void putString(String k,String v){put(k,v);} void putLong(String k,long v){put(k,v);}
 }
 static class MethodChannel {interface Result {void success(Object v);void error(String c,String m,Object d);}}
 static class Result implements MethodChannel.Result {
  int successes,errors;String code;Object value;
  public void success(Object v){successes++;value=v;}
  public void error(String c,String m,Object d){errors++;code=c;}
 }
 static class Handler {
  List<Runnable> tasks=new ArrayList<>();List<Integer> delays=new ArrayList<>();
  void postDelayed(Runnable r,int ms){tasks.add(r);delays.add(ms);}
 }
 static class Pending {
  final String op;final MethodChannel.Result result;final Runnable success,timeout;
  Pending(String o,MethodChannel.Result r,Runnable s,Runnable t){op=o;result=r;success=s;timeout=t;}
 }
 static class RemoteException extends Exception {}
 static class Remote {
  boolean fail;Message sent;
  void send(Message m)throws RemoteException{if(fail)throw new RemoteException();sent=m;}
 }
 static class Message {
  Object replyTo;Bundle data;int arg1;
  static Message obtain(Object h,int what,int id,int arg2){Message m=new Message();m.arg1=id;return m;}
  void setData(Bundle b){data=b;}
 }
 static class OfficialPlaybackService {static int COMMAND=1;}
 static class Reports {void event(String name,Map<String,Object> data){}}
 Remote remote=new Remote();Object receiver=new Object();Reports crashReports=new Reports();
 Handler ui=new Handler();Map<Integer,Pending> pending=new HashMap<>();
 long session=7;int request,terminations;String terminationReason,death;
 List<Map<String,Object>> events=new ArrayList<>();
 void terminate(){terminations++;}void died(String reason){death=reason;}
 void emit(Map<String,Object> event){events.add(event);}
 static Map<String,Object> values(Object... a){Map<String,Object> m=new HashMap<>();for(int i=0;i<a.length;i+=2)m.put((String)a[i],a[i+1]);return m;}
 // METHOD
 static void check(boolean v,String m){if(!v)throw new AssertionError(m);}
 public static void main(String[] args){
  for(String op:List.of("open","warmUp","play")){
   CommandTimeoutTest c=new CommandTimeoutTest();Result r=new Result();c.send(op,new Bundle(),r,null);
   check(c.ui.delays.equals(List.of(op.equals("play")?8000:45000)),"wrong command deadline");
   check(c.remote.sent.data.get("session").equals(7L),"session missing from command");
   c.ui.tasks.get(0).run();check(c.terminations==1&&r.errors==0&&c.pending.size()==1,"timeout did not wait for termination");
   check(c.ui.delays.get(1)==3000&&c.terminationReason.equals("timeout_"+op),"termination deadline or diagnostic missing");
   c.ui.tasks.get(1).run();check(r.errors==1&&r.code.equals("stop_unconfirmed")&&c.pending.isEmpty(),"unconfirmed stop incorrectly succeeded");
   check(c.events.size()==1&&c.events.get(0).get("error").equals("stop_unconfirmed"),"unconfirmed stop event missing");
   c.ui.tasks.get(1).run();check(r.errors==1&&c.events.size()==1,"duplicate timeout completion");
  }
  CommandTimeoutTest c=new CommandTimeoutTest();Result r=new Result();c.send("screenshot",new Bundle(),r,null);c.ui.tasks.get(0).run();
  check(c.terminations==0&&r.successes==1&&r.value==null&&c.pending.isEmpty(),"optional capture terminated playback");
  c=new CommandTimeoutTest();r=new Result();c.send("open",new Bundle(),r,null);c.pending.clear();c.ui.tasks.get(0).run();
  check(c.terminations==0&&r.errors==0,"acknowledged command timed out");
  c=new CommandTimeoutTest();r=new Result();c.send("open",new Bundle(),r,null);c.session++;c.ui.tasks.get(0).run();
  check(c.terminations==0&&r.errors==0,"old deadline killed the new session");
  c=new CommandTimeoutTest();r=new Result();c.send("open",new Bundle(),r,null);c.ui.tasks.get(0).run();c.session++;c.ui.tasks.get(1).run();
  check(r.errors==0&&c.events.isEmpty(),"old stop deadline affected the new session");
  c=new CommandTimeoutTest();r=new Result();c.remote=null;c.send("play",new Bundle(),r,null);
  check("disconnected".equals(r.code)&&c.ui.tasks.isEmpty(),"disconnected command was queued");
  c=new CommandTimeoutTest();c.remote.fail=true;c.send("open",new Bundle(),new Result(),null);
  check("native_process_died".equals(c.death),"Binder exception lost death handling");
  System.out.println("PASS command deadlines, confirmed-stop barrier, stale sessions, capture exception and Binder failure");
 }
}
'''.replace('// METHOD', method)
with tempfile.TemporaryDirectory(prefix='pili-command-timeout-') as tmp:
    java = Path(tmp) / 'CommandTimeoutTest.java'
    java.write_text(fixture)
    subprocess.run(['javac', '--release', '17', '-d', tmp, str(java)], check=True, timeout=30)
    subprocess.run(['java', '-ea', '-cp', tmp, 'CommandTimeoutTest'], check=True, timeout=10)
