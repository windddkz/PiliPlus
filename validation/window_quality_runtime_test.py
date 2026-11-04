"""Exercise actual Runtime window control and initial-range code with native calls recorded."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
java = root / 'android/app/src/main/java/com/example/piliplus/official'
source = (java / 'OfficialRuntime.java').read_text()

def method(signature):
    start = source.index(signature)
    body = source.index('{', start)
    depth = 1
    end = body + 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]

fixture = r'''
package com.example.piliplus.official;
import java.util.*;
public class WindowRuntimeTest {
  static class Bundle extends HashMap<String,Object> {
    int getInt(String k) {return (Integer)getOrDefault(k, 0);}
    int getInt(String k,int d) {return (Integer)getOrDefault(k,d);}
    long getLong(String k,long d) {return ((Number)getOrDefault(k,d)).longValue();}
    boolean getBoolean(String k) {return Boolean.TRUE.equals(get(k));}
    void putInt(String k,int v) {put(k,v);}
  }
  long load=7, lastVideoControlRequest, videoControlRequest;
  int videoControlTarget;
  boolean prepared=true, automaticVideoActive=true, videoControlPreviousAuto;
  Object player=new Object(), item=new Object();
  OfficialVideoTracks videoPolicy;
  Bundle openRequest=new Bundle();
  List<String> calls=new ArrayList<>();
  boolean failRange;
  Object invoke(Object owner,String op,Object... args) throws Exception {
    if(op.equals("updateDashAutoQnRange") && failRange) throw new Exception("injected");
    calls.add(op+Arrays.toString(args)); return 0;
  }
  Object bridge(String op,Object... args) {
    calls.add(op+":"+args[1]+":"+args[2]); return args[2];
  }
  void emitQuality() {}
  void emitVideoControl(long id,boolean success) {}
  void finishVideoControl(boolean success) {}
  METHODS
  static OfficialStream track(int qn) {
    String url="https://example.invalid/"+qn;
    return new OfficialStream(url,url,qn,qn*10000,List.of(),"hev1.1.6.L120.90");
  }
  static OfficialVideoTracks policy(int cap,boolean automatic) {
    List<OfficialStream> tracks=List.of(track(120),track(116),track(80),track(64),track(32));
    return new OfficialVideoTracks(tracks.get(0),tracks,automatic,cap);
  }
  static Bundle window(long load,int cap) {
    Bundle b=new Bundle();b.put("load",load);b.putInt("windowMaxQuality",cap);return b;
  }
  static void check(boolean b,String reason) {if(!b)throw new AssertionError(reason);}
  public static void main(String[] args) throws Exception {
    WindowRuntimeTest t=new WindowRuntimeTest();
    for(int cap:new int[]{32,64,80,116}) {
      OfficialVideoTracks p=policy(cap,true);
      check(t.initialQuality(p,p.origin)==cap,"startup ignored cap "+cap);
      check(t.calls.remove(0).equals("chooseStartup:32:"+cap),"wrong startup range");
    }
    OfficialVideoTracks manual=policy(64,false);
    check(t.initialQuality(manual,manual.origin)==120 && t.calls.isEmpty(),"manual start changed");
    OfficialVideoTracks legacy=policy(0,true);
    check(t.initialQuality(legacy,legacy.origin)==116,"legacy changed");t.calls.clear();
    for(int special:new int[]{125,126,129}) {
      for(int cap:new int[]{0,32,64,80,116}) {
        OfficialStream origin=track(special);
        OfficialVideoTracks p=new OfficialVideoTracks(origin,List.of(origin),true,cap);
        check(t.initialQuality(p,origin)==special,"special startup was downgraded");
        check(t.calls.equals(List.of("chooseStartup:"+special+":"+special)),
            "special startup received an SDR range");
        t.calls.clear();
        t.videoPolicy=p;t.automaticVideoActive=true;
        t.windowQuality(window(7,116));
        check(t.videoPolicy.rangeMin()==special && t.videoPolicy.rangeMax()==special,
            "window growth changed color family");
        check(t.calls.isEmpty() || t.calls.equals(
            List.of("updateDashAutoQnRange["+special+", "+special+"]")),
            "window growth sent an SDR range for special video");
        t.calls.clear();
        OfficialVideoTracks fixed=new OfficialVideoTracks(origin,List.of(origin),false,cap);
        check(t.initialQuality(fixed,origin)==special && t.calls.isEmpty(),
            "manual special video entered automatic startup");
        try {
          new OfficialVideoTracks(origin,List.of(origin,track(80)),true,cap);
          throw new AssertionError("accepted cross-color automatic ladder");
        } catch(IllegalArgumentException expected) {}
      }
    }
    t.videoPolicy=policy(64,true);
    try {t.windowQuality(window(6,116));throw new AssertionError("accepted obsolete load");}
    catch(IllegalStateException expected) {}
    t.prepared=false;
    try {t.windowQuality(window(7,116));throw new AssertionError("accepted unprepared load");}
    catch(IllegalStateException expected) {}
    t.prepared=true;
    t.failRange=true;
    try {t.windowQuality(window(7,116));throw new AssertionError("lost native failure");}
    catch(Exception expected) {check(t.videoPolicy.windowMaxQuality==64,"committed failed range");}
    t.failRange=false;t.windowQuality(window(7,116));
    check(t.calls.equals(List.of("updateDashAutoQnRange[32, 116]")),"wrong native range");
    check(t.openRequest.getInt("windowMaxQuality")==116,"lost retained metadata");
    t.windowQuality(window(7,64));check(t.calls.size()==1,"range shrunk");
    t.calls.clear();t.videoPolicy=policy(64,true);t.automaticVideoActive=false;
    t.windowQuality(window(7,116));
    check(t.calls.isEmpty(),"manual video switched during layout");
    Bundle auto=new Bundle();auto.put("load",7L);auto.put("requestId",1L);auto.put("automatic",true);
    t.videoControl(auto);
    check(t.calls.equals(List.of("updateDashAutoQnRange[32, 116]","setDashAutoEnable[true]")),"auto resumed old range");
    policy(64,true).validateRefresh(policy(116,true));
    try {policy(64,true).validateRefresh(policy(0,true));throw new AssertionError("refresh disabled policy");}
    catch(IllegalArgumentException expected) {}
    System.out.println("Production startup, window control, manual range, failure and refresh checks passed");
  }
}
'''.replace('METHODS', '\n'.join(method(x) for x in [
    '    void windowQuality(', '    void videoControl(', '    private int initialQuality(']))
with tempfile.TemporaryDirectory(prefix='pili-window-runtime-') as temp:
    path = Path(temp)/'WindowRuntimeTest.java'
    path.write_text(fixture)
    subprocess.run(['javac', '--release', '17', '-d', temp,
                    str(java/'OfficialStream.java'), str(java/'OfficialVideoTracks.java'), str(path)], check=True)
    subprocess.run(['java', '-ea', '-cp', temp, 'com.example.piliplus.official.WindowRuntimeTest'], check=True)
