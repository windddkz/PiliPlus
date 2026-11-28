"""Check retained HDR geometry against the actual layer transaction."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
sources = {
    'android/annotation/TargetApi.java': 'package android.annotation; public @interface TargetApi {int value();}',
    'android/annotation/SuppressLint.java': 'package android.annotation; public @interface SuppressLint {String value();}',
    'android/os/Bundle.java': '''package android.os;
public class Bundle extends java.util.HashMap<String,Object> {
public boolean getBoolean(String k){return getBoolean(k,false);}public boolean getBoolean(String k,boolean d){return containsKey(k)?(Boolean)get(k):d;}
public float getFloat(String k,float d){return containsKey(k)?(Float)get(k):d;}
}''',
    'android/graphics/Rect.java': '''package android.graphics;
public class Rect {public int right,bottom;public Rect(int l,int t,int r,int b){right=r;bottom=b;}}''',
    'android/view/Surface.java': 'package android.view;public class Surface {public Surface(SurfaceControl l){}public void release(){}}',
    'android/view/SurfaceControl.java': '''package android.view;
import android.graphics.Rect;
public class SurfaceControl {
public static final int BUFFER_TRANSFORM_MIRROR_HORIZONTAL=1,BUFFER_TRANSFORM_MIRROR_VERTICAL=2;
public boolean isValid(){return true;}public void release(){}
public static class Builder {public Builder setName(String s){return this;}public Builder setBufferSize(int w,int h){return this;}public SurfaceControl build(){return new SurfaceControl();}}
public interface TransactionCommittedListener {void onTransactionCommitted();}
public static class Transaction implements AutoCloseable {
public static Rect destination;public static int mirror;public static float x,y;
public Transaction reparent(SurfaceControl l,SurfaceControl p){return this;}public Transaction setLayer(SurfaceControl l,int n){return this;}public Transaction setVisibility(SurfaceControl l,boolean b){return this;}
public Transaction setGeometry(SurfaceControl l,Rect s,Rect d,int m){destination=d;mirror=m;return this;}
public Transaction setPosition(SurfaceControl l,float a,float b){x=a;y=b;return this;}
java.util.concurrent.Executor executor; TransactionCommittedListener listener;
public Transaction addTransactionCommittedListener(java.util.concurrent.Executor e,TransactionCommittedListener l){executor=e;listener=l;return this;}
public void apply(){if(listener!=null)executor.execute(listener::onTransactionCommitted);}
public void close(){}
}}''',
    'com/example/piliplus/official/Check.java': '''package com.example.piliplus.official;
import android.view.SurfaceControl;import android.os.Bundle;
public class Check {
static void check(boolean b,String m){if(!b)throw new AssertionError(m);}
static void near(float actual,float expected){check(Math.abs(actual-expected)<.00001,"expected "+expected+" got "+actual);}
static void update(OfficialHdrSurface h,SurfaceControl parent,int width,int vw,int vh,Bundle b){
int[] commits={0};h.update(parent,width,675,vw,vh,b,Runnable::run,()->commits[0]++);
check(commits[0]==1,"Layer transaction must notify after apply");
}
static void verify(OfficialHdrSurface h,Bundle b,int vw,int vh,float...expected){
update(h,new SurfaceControl(),1200,vw,vh,b);float[] t=h.frameTransform;
check(t.length==5,"Retained pixels need the uncropped source aspect");
near(t[4],(float)vw/vh);
for(int i=0;i<4;i++)near(t[i],expected[i]);
near(Math.abs(t[0])*1200,SurfaceControl.Transaction.destination.right);
near(Math.abs(t[1])*675,SurfaceControl.Transaction.destination.bottom);
near(t[2]*1200,SurfaceControl.Transaction.x);near(t[3]*675,SurfaceControl.Transaction.y);
check((t[0]<0)==((SurfaceControl.Transaction.mirror&1)!=0),"X mirror mismatch");
check((t[1]<0)==((SurfaceControl.Transaction.mirror&2)!=0),"Y mirror mismatch");
}
public static void main(String[] args){
var h=new OfficialHdrSurface();var b=new Bundle();
verify(h,b,3840,2160,1,1,0,0);
b.put("flipX",true);verify(h,b,3840,2160,-1,1,1,0);
b.put("flipY",true);verify(h,b,3840,2160,-1,-1,1,1);
b.clear();verify(h,b,1000,1000,.5625f,1,.21875f,0);
b.put("preserveAspect",false);verify(h,b,1000,1000,1,1,0,0);
b.clear();b.put("scaleX",2f);b.put("scaleY",2f);b.put("offsetX",300f);b.put("offsetY",-168.75f);
verify(h,b,3840,2160,2,2,-.25f,-.75f);
update(h,null,1200,3840,2160,b);check(h.frameTransform==null,"Detached geometry retained");
update(h,new SurfaceControl(),0,3840,2160,b);check(h.frameTransform==null,"Zero window accepted");
update(h,new SurfaceControl(),1200,0,2160,b);check(h.frameTransform==null,"Unknown media aspect accepted");
h.close();System.out.println("HDR retained geometry matches layer: fit, stretch, mirrors, crop, offset, invalid windows");
}}''',
}
with tempfile.TemporaryDirectory(prefix='pili-hdr-geometry-') as tmp:
    work = Path(tmp)
    files = []
    for name, text in sources.items():
        p = work / name
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_text(text)
        files.append(str(p))
    actual = root / 'android/app/src/main/java/com/example/piliplus/official/OfficialHdrSurface.java'
    subprocess.run(['javac', '--release', '17', '-d', str(work), *files, str(actual)], check=True)
    subprocess.run(['java', '-ea', '-cp', str(work), 'com.example.piliplus.official.Check'], check=True)
