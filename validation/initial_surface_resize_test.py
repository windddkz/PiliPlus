"""Run the production SurfaceHolder callback against creation/resize ownership cases."""
from pathlib import Path
import subprocess, tempfile
root=Path(__file__).resolve().parents[1]
source=(root/'android/app/src/main/java/com/example/piliplus/official/OfficialPlayerPlugin.java').read_text()
start=source.index('SurfaceHolder.Callback callback = new SurfaceHolder.Callback() {')
end=source.index('\n                        view.getHolder().addCallback(callback);',start)
callback=source[start:end]
fixture=r'''
import java.util.*;
public class Check {
 static class Surface {}
 static class Bundle {void remove(String key){}}
 static class SurfaceHolder {
  interface Callback {void surfaceCreated(SurfaceHolder h);void surfaceChanged(SurfaceHolder h,int f,int w,int y);void surfaceDestroyed(SurfaceHolder h);}
  Surface getSurface(){return new Surface();}
 }
 static class View {int width=1200,height=675;int getWidth(){return width;}int getHeight(){return height;}}
 static class Window {int captureGeneration;}
 View view=new View(),hostView=view; Window window=new Window();
 boolean current=true,closing;long token=3,session=3;int surfaceGeneration;
 Surface surface;Object remote=new Object(),waitingOpen;String frameKey="A";boolean matches=true;
 List<String> sent=new ArrayList<>();
 boolean matchingFrameWindow(String key){return matches;}
 Map<String,Object> values(Object... args){return new HashMap<>();}
 void emit(Object ignored){} void flushWaitingOpen(){sent.add("open");}
 Bundle windowData(Surface s){return new Bundle();}
 void send(String op,Bundle b,Object a,Object c){sent.add(op);}
 SurfaceHolder.Callback make(){CALLBACK return callback;}
 static void check(boolean b,String msg){if(!b)throw new AssertionError(msg);}
 static Check opened(){Check t=new Check();t.cb=t.make();t.cb.surfaceCreated(t.h);return t;}
 SurfaceHolder h=new SurfaceHolder();SurfaceHolder.Callback cb;
 public static void main(String[] args){
  Check t=opened();t.cb.surfaceChanged(t.h,1,1200,675);
  check(t.sent.equals(List.of("surface")),"Initial unchanged size must not rebuild the attached EGL window: "+t.sent);
  t.cb.surfaceChanged(t.h,1,675,1200);check(t.sent.equals(List.of("surface","resize")),"Real rotation must resize");
  t.cb.surfaceChanged(t.h,1,675,1200);check(t.sent.size()==3,"Later callbacks preserve existing resize semantics");
  t.cb.surfaceDestroyed(t.h);t.view.width=675;t.view.height=1200;t.cb.surfaceCreated(t.h);int n=t.sent.size();t.cb.surfaceChanged(t.h,1,675,1200);check(t.sent.size()==n,"Recreated surface starts its own initial size");
  t=opened();t.cb.surfaceChanged(t.h,1,1200,674);check(t.sent.contains("resize"),"First callback with changed dimensions must resize");
  t=new Check();t.view.width=0;t.view.height=0;t.cb=t.make();t.cb.surfaceCreated(t.h);t.cb.surfaceChanged(t.h,1,1200,675);check(t.sent.contains("resize"),"Unknown initial size must resize");
  t=opened();t.session=4;t.cb.surfaceChanged(t.h,1,675,1200);check(!t.sent.contains("resize"),"Old session must not resize");
  t=opened();t.hostView=new View();t.cb.surfaceChanged(t.h,1,675,1200);check(!t.sent.contains("resize"),"Old window must not resize");
  t=opened();t.matches=false;t.cb.surfaceChanged(t.h,1,675,1200);check(!t.sent.contains("resize"),"Unmatched source must not resize");
  t=opened();t.closing=true;t.cb.surfaceChanged(t.h,1,675,1200);check(!t.sent.contains("resize"),"Closing player must not resize");
  System.out.println("Initial surface resize and ownership checks passed");
 }
}
'''.replace('CALLBACK',callback)
with tempfile.TemporaryDirectory(prefix='pili-surface-') as tmp:
 f=Path(tmp)/'Check.java';f.write_text(fixture)
 subprocess.run(['javac','-d',tmp,str(f)],check=True)
 subprocess.run(['java','-ea','-cp',tmp,'Check'],check=True)
