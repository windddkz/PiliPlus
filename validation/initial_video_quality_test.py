"""Initial native media info must populate actual quality even without a switch callback."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
java=root/'android/app/src/main/java/com/example/piliplus/official'
s=(java/'OfficialRuntime.java').read_text();start=s.index('    private void updateDisplaySize()');end=s.index('    private void deliverFirstVideoFrame()',start);method=s[start:end]
fixture=r'''
package com.example.piliplus.official;
import java.util.*;
public class InitialQualityTest {
 static class Bundle extends HashMap<String,Object> {
  void putInt(String k,int v){put(k,v);} void putString(String k,String v){put(k,v);}
 }
 Object item=new Object(),media=new Object();int width=1280,height=736,displayWidth,displayHeight;
 int actualVideoQuality,qn=64;OfficialVideoTracks videoPolicy;
 Object invoke(Object owner,String name,Object... args) {
  return switch(name) {case "getMediaInfo" -> media;case "getWidth" -> 1280;
    case "getHeight" -> 720;case "getVideoQn" -> qn;default -> throw new AssertionError(name);};
 }
 void emit(Bundle b){} void updateHdrSurface(){}
 METHOD
 static OfficialStream track(int qn){String url="https://example.invalid/"+qn;return new OfficialStream(url,url,qn,1000,List.of(),"av01.0.13M.08");}
 public static void main(String[] args)throws Exception {
  InitialQualityTest t=new InitialQualityTest();OfficialStream high=track(120);
  t.videoPolicy=new OfficialVideoTracks(high,List.of(high,track(64)),true,64);
  t.updateDisplaySize();
  if(t.actualVideoQuality!=64)throw new AssertionError("Initial actual quality absent without a switch event");
  if(t.displayWidth!=1280||t.displayHeight!=720)throw new AssertionError("Lost display geometry");
  t.qn=0;t.updateDisplaySize();if(t.actualVideoQuality!=64)throw new AssertionError("Unknown native qn cleared known quality");
  t.qn=999;t.displayWidth=0;t.updateDisplaySize();
  if(t.actualVideoQuality!=64||t.displayWidth!=1280)throw new AssertionError("Unknown ladder qn broke geometry");
  t.videoPolicy=null;t.qn=999;t.updateDisplaySize();
  if(t.actualVideoQuality!=64)throw new AssertionError("Non-ladder media changed DASH quality");
  System.out.println("Initial native quality, unknown value and existing display geometry passed");
 }
}
'''.replace('METHOD',method)
with tempfile.TemporaryDirectory(prefix='pili-initial-quality-') as tmp:
 p=Path(tmp);(p/'InitialQualityTest.java').write_text(fixture)
 subprocess.run(['javac','--release','17','-d',tmp,str(java/'OfficialStream.java'),str(java/'OfficialVideoTracks.java'),str(p/'InitialQualityTest.java')],check=True)
 subprocess.run(['java','-ea','-cp',tmp,'com.example.piliplus.official.InitialQualityTest'],check=True)
