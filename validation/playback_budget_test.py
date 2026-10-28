"""Check memory eligibility and conservation of the shared cache budget."""
from pathlib import Path
import subprocess, tempfile, xml.etree.ElementTree as ET
root = Path(__file__).resolve().parents[1]
base = root/'android/app/src/main/java/com/example/piliplus/official'
fixtures = {
 'android/content/Context.java': '''package android.content; public class Context { public android.app.ActivityManager manager; public <T>T getSystemService(Class<T> type){return type.cast(manager);} }''',
 'android/app/ActivityManager.java': '''package android.app; public class ActivityManager {public long total;public boolean low;public static class MemoryInfo{public long totalMem;}public void getMemoryInfo(MemoryInfo value){value.totalMem=total;}public boolean isLowRamDevice(){return low;}}''',
 'com/example/piliplus/official/OfficialPreloadCache.java': 'package com.example.piliplus.official;class OfficialPreloadCache {static final int MAX_ENTRIES=30;}',
 'android/annotation/TargetApi.java': 'package android.annotation;public @interface TargetApi {int value();}',
 'com/example/piliplus/official/Check.java': '''package com.example.piliplus.official;
public class Check {
 static void check(boolean result){if(!result)throw new AssertionError();}
 public static void main(String[] args) throws Exception {
  android.content.Context context=new android.content.Context();check(OfficialPlaybackBudget.slots(context)==3);
  android.app.ActivityManager manager=new android.app.ActivityManager();context.manager=manager;
  for(long total:new long[]{0,8L<<30,(12L<<30)-1}){manager.total=total;check(OfficialPlaybackBudget.slots(context)==3);}
  for(long total:new long[]{12L<<30,16L<<30,24L<<30}){manager.total=total;check(OfficialPlaybackBudget.slots(context)==4);}
  manager.low=true;check(OfficialPlaybackBudget.slots(context)==3);
  for(int count:new int[]{3,4}){int entries=0;long bytes=0;for(int slot=0;slot<count;slot++){
   int n=OfficialPlaybackBudget.preloads(slot,count);long b=OfficialPlaybackBudget.diskBytes(slot,count);
   check(n>=7 && n<=10 && b>0);entries+=n;bytes+=b;
   java.nio.file.Path dir=java.nio.file.Files.createTempDirectory("playback-slot-cache-");
   OfficialMediaCache cache=new OfficialMediaCache(dir.toFile(), key->0, b);
   java.util.List<OfficialMediaCache.Lease> leases=new java.util.ArrayList<>();
   try {
    for(int i=0;i<=n;i++) {
     OfficialMediaCache.Lease lease=cache.acquire(String.format("%064x", i+1),7,Long.MAX_VALUE);
     if(lease==null)throw new AssertionError("Preloads plus foreground cannot cache: slots="+count+" slot="+slot+" acquired="+i+" required="+(n+1));
     leases.add(lease);
    }
   } finally {
    for(OfficialMediaCache.Lease lease:leases)cache.release(lease,false);
    cache.clear();java.nio.file.Files.delete(dir);
   }
  }check(entries==30);check(bytes==(32L<<30));}
  for(int[] pair:new int[][]{{-1,3},{3,3},{4,4},{0,2},{0,5}}){
   try{OfficialPlaybackBudget.preloads(pair[0],pair[1]);throw new AssertionError();}catch(IllegalArgumentException expected){}
   try{OfficialPlaybackBudget.diskBytes(pair[0],pair[1]);throw new AssertionError();}catch(IllegalArgumentException expected){}
  }
  System.out.println("Memory eligibility, slot cache leases, 30 entries and 32GiB conservation passed");
 }
}'''
}
assert 'MAX_ENTRIES = 30' in (base/'OfficialPreloadCache.java').read_text()
assert 'TOTAL_BYTES = 32L * 1024 * 1024 * 1024' in (base/'OfficialMediaCache.java').read_text()
manifest=ET.parse(root/'android/app/src/main/AndroidManifest.xml');key='{http://schemas.android.com/apk/res/android}'
workers=[node for node in manifest.findall('.//service') if 'OfficialPlaybackWorker$' in node.get(key+'name','')]
assert len(workers)==4 and len({node.get(key+'process') for node in workers})==4
assert all(node.get(key+'exported')=='false' for node in workers)
with tempfile.TemporaryDirectory(prefix='playback-budget-') as temp:
 p=Path(temp)
 for name,source in fixtures.items():
  path=p/name;path.parent.mkdir(parents=True,exist_ok=True);path.write_text(source)
 subprocess.run(['javac','--release','17','-d',temp,str(base/'OfficialPlaybackBudget.java'),str(base/'OfficialMediaCache.java'),*map(str,p.rglob('*.java'))],check=True)
 subprocess.run(['java','-ea','-cp',temp,'com.example.piliplus.official.Check'],check=True)
