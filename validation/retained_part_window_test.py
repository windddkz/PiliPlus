"""Exercise the actual plugin open dispatch for retained multi-part handoff."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlayerPlugin.java').read_text()
a=s.index('        if (call.method.equals("open") && data.getBoolean("preserveOutput")');b=s.index('\n    private static Bundle streamBundle',a)
method=s[a:b]
fixture=r'''
import java.util.*;
public class Check {
 static class Bundle extends HashMap<String,Object> {boolean getBoolean(String k){return Boolean.TRUE.equals(get(k));}void putBoolean(String k,boolean v){put(k,v);}}
 static class Call {String method="open";}
 static class Surface {boolean isValid(){return true;}}
 static class OfficialRuntime {static boolean canPrepareWithoutSurface(Bundle b){return true;}}
 class WaitingOpen {Runnable timeout=()->{};WaitingOpen(Bundle b,Object r){}}
 static class Handler {void postDelayed(Runnable r,int delay){}}
 Handler ui=new Handler();Surface surface=new Surface();String frameKey="new-part";WaitingOpen waitingOpen;List<String> sent=new ArrayList<>();
 boolean matchingFrameWindow(String s){return true;}
 void flushWaitingOpen(){sent.add("surface-then-open");}
 void send(String op,Bundle b,Object result,Object cb){sent.add(op);}
 void dispatch(Call call,Bundle data,Object result){METHOD
 static void check(boolean b,String message){if(!b)throw new AssertionError(message);}
 public static void main(String[] args){
  Check c=new Check();Bundle request=new Bundle();request.putBoolean("preserveOutput",true);request.putBoolean("retainPrevious",true);c.dispatch(new Call(),request,null);
  check(c.sent.equals(List.of("surface-then-open")),"Retaining old part must attach window to new load before open: "+c.sent);
  c=new Check();request.putBoolean("retainPrevious",false);c.dispatch(new Call(),request,null);check(c.sent.equals(List.of("open")),"In-place replacement must preserve its existing output");
  c=new Check();request.putBoolean("preserveOutput",false);c.dispatch(new Call(),request,null);check(c.sent.equals(List.of("surface-then-open")),"Normal video still attaches window");
  c=new Check();request.putBoolean("audioOnly",true);c.dispatch(new Call(),request,null);check(c.sent.equals(List.of("open")),"Audio only should not wait for a window");
  System.out.println("Retained part window, in-place replacement and audio-only checks passed");
 }
}
'''.replace('METHOD',method)
with tempfile.TemporaryDirectory(prefix='retained-part-window-') as tmp:
 p=Path(tmp);(p/'Check.java').write_text(fixture)
 subprocess.run(['javac','-d',tmp,str(p/'Check.java')],check=True)
 subprocess.run(['java','-ea','-cp',tmp,'Check'],check=True)
