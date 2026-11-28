"""Check runtime admission against the real preload ownership state machine."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
java = root / 'android/app/src/main/java/com/example/piliplus/official'
source = (java / 'OfficialRuntime.java').read_text()
start = source.index('    boolean preloadAvailable(')
opening = source.index('{', start)
end, depth = opening + 1, 1
while depth:
    depth += (source[end] == '{') - (source[end] == '}')
    end += 1

fixture = r'''
package com.example.piliplus.official;
import java.util.*;
public final class Check {
 static final class Bundle {String key; boolean requireAccepted; boolean getBoolean(String name){return name.equals("requireAccepted") && requireAccepted;} Bundle(String key){this.key=key;}}
 static final class NativeMedia {boolean preloadComplete;}
 OfficialPreloadCache<NativeMedia> preloads;
 String preloadKey(Bundle request){return request.key;}
 METHOD
 static final class Backend implements OfficialPreloadCache.Backend<NativeMedia> {
  long request,task;int released;
  public void add(long r,long t,NativeMedia m){request=r;task=t;}
  public void detach(long r,long t,NativeMedia m){request=r;task=t;}
  public void remove(long r,long t,NativeMedia m){request=r;task=t;}
  public void interrupt(NativeMedia m){}
  public void release(NativeMedia m){released++;}
  public void failed(Exception error){}
 }
 static void check(boolean ok,String why){if(!ok)throw new AssertionError(why);}
 public static void main(String[] args)throws Exception {
  Check runtime=new Check();Bundle request=new Bundle("exact-source-position");
  check(!runtime.preloadAvailable(request),"Uninitialized pool claimed a hit");
  long[] now={0};Backend backend=new Backend();
  runtime.preloads=new OfficialPreloadCache<>(backend,(delay,action)->{},()->now[0],3,30000);
  NativeMedia media=new NativeMedia();runtime.preloads.add(request.key,media);
  long added=backend.request,task=backend.task;
  check(runtime.preloadAvailable(request),"In-progress media rejected despite transferable ownership");
  request.requireAccepted=true;
  runtime.preloads.event(added+1,task,"ADDED",0);
  check(!runtime.preloadAvailable(request),"List hint admitted an unacknowledged item");
  runtime.preloads.event(added,task,"ADDED",0);
  check(runtime.preloadAvailable(request),"ADDED media forced to await buffer target");
  check(!runtime.preloadAvailable(new Bundle("another-position")),"Wrong position matched");
  List<NativeMedia> consumed=new ArrayList<>();
  check(runtime.preloads.take(request.key,consumed::add),"Pending item could not detach");
  long detach=backend.request;
  check(!runtime.preloadAvailable(request)&&consumed.isEmpty(),"Detaching item is reusable or consumed early");
  runtime.preloads.event(added,task,"DETACHED",0);
  check(consumed.isEmpty(),"Stale acknowledgement transferred ownership");
  runtime.preloads.event(detach,task,"DETACHED",0);
  check(consumed.equals(List.of(media))&&backend.released==0,"Exact same item was not transferred");
  runtime.preloads.add("complete",media);media.preloadComplete=true;
  runtime.preloads.event(0,backend.task,"READY",0);
  Bundle complete=new Bundle("complete");complete.requireAccepted=true;
  check(runtime.preloadAvailable(complete),"READY before ADDED should admit the list hint");
  long completeAdd=backend.request;runtime.preloads.discard("complete");
  runtime.preloads.event(completeAdd,backend.task,"ADDED",0);
  check(!runtime.preloadAvailable(complete),"Removing item admitted");
  NativeMedia expired=new NativeMedia();runtime.preloads.add("expired",expired);now[0]=30000;
  check(!runtime.preloadAvailable(new Bundle("expired")),"Expired item admitted");
  System.out.println("Pending/completed admission, exact detach, removal and expiry passed");
 }
}
'''.replace('METHOD', source[start:end])
with tempfile.TemporaryDirectory(prefix='preload-available-') as temp:
    path = Path(temp) / 'Check.java'
    path.write_text(fixture)
    subprocess.run(['javac', '-d', temp, str(java/'OfficialPreloadCache.java'), str(path)], check=True)
    subprocess.run(['java', '-ea', '-cp', temp, 'com.example.piliplus.official.Check'], check=True)
