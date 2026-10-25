"""Exercise the production exit-record filter; Android records are supplied by a fixture."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
java = root / 'android/app/src/main/java/com/example/piliplus/official'
source = (java / 'OfficialPlayerPlugin.java').read_text()
start = source.index('    private String exitDiagnostic() {')
end = source.index('    private void died(', start)
method = source[start:end]

record = '''package android.app;
public record ApplicationExitInfo(int pid, long timestamp, String processName,
        int reason, int status, String description) {
 public static final int REASON_LOW_MEMORY=3, REASON_OTHER=13;
 public int getPid(){return pid;} public long getTimestamp(){return timestamp;}
 public String getProcessName(){return processName;} public int getReason(){return reason;}
 public int getStatus(){return status;} public String getDescription(){return description;}
}
'''
fixture = '''package com.example.piliplus.official;
import android.app.ApplicationExitInfo;
import java.util.*;
public class ExitDiagnosticTest {
 static final String PKG="com.example.piliplus.audio.dev";
 static class Build {static class VERSION {static int SDK_INT=30;}}
 static class ActivityManager {
  List<ApplicationExitInfo> records=List.of(); boolean denied;
  List<ApplicationExitInfo> getHistoricalProcessExitReasons(String pkg,int pid,int count){
   check(PKG.equals(pkg)&&pid==42&&count==4,"Incorrect history query");
   if(denied)throw new SecurityException(); return records;
  }
 }
 static class Context {
  static final String ACTIVITY_SERVICE="activity"; ActivityManager manager=new ActivityManager();
  Object getSystemService(String name){return manager;} String getPackageName(){return PKG;}
 }
 Context context=new Context(); int nativePid=42; long sessionStarted=1000;
 String terminationReason, lastStage="playback"; boolean processReclaimed;
 METHOD
 static void check(boolean yes,String why){if(!yes)throw new AssertionError(why);}
 void expect(ApplicationExitInfo info,boolean recovered,boolean found,String why){
  context.manager.records=List.of(info); processReclaimed=!recovered;
  String result=exitDiagnostic();
  check(processReclaimed==recovered,why+": "+result);
  check(result.contains("/reason_")==found,why+": record filtering "+result);
 }
 static ApplicationExitInfo info(String name,int reason){
  return new ApplicationExitInfo(42,1001,name,reason,0,"kill_bg_proc");
 }
 public static void main(String[] args){
  ExitDiagnosticTest t=new ExitDiagnosticTest();
  for(String suffix:List.of("", "0", "1", "2")){
   String name=PKG+":official_player"+suffix;
   t.expect(info(name,3),true,true,"Low-memory worker "+suffix);
   t.expect(info(name,13),true,true,"OEM reclaimed worker "+suffix);
   for(int reason:new int[]{0,1,2,4,5,6,9,10,11,12,14,15})
    t.expect(info(name,reason),false,true,"Non-reclaim reason "+reason);
  }
  String worker=PKG+":official_player1";
  for(String name:new String[]{PKG,PKG+":official_coordinator",PKG+":official_player3",
          PKG+":official_player10",PKG+":official_player0_extra","other:official_player1",null})
   t.expect(info(name,3),false,false,"Unrelated process "+name);
  t.expect(new ApplicationExitInfo(41,1001,worker,3,0,null),false,false,"Wrong PID");
  t.expect(new ApplicationExitInfo(42,999,worker,3,0,null),false,false,"Old session");
  t.expect(new ApplicationExitInfo(42,1001,worker,13,9,"kill_bg_proc"),false,true,"Signal exit");
  t.expect(new ApplicationExitInfo(42,1001,worker,13,0,null),false,true,"Missing cause");
  t.terminationReason="timeout_open";
  t.expect(info(worker,3),false,true,"Requested termination"); t.terminationReason=null;
  t.lastStage="graph_adapter";
  t.expect(info(worker,3),false,true,"Not yet playing"); t.lastStage="playback";
  t.context.manager.records=List.of(info("other:official_player1",3),info(worker,3));
  check(t.exitDiagnostic().contains("/reason_3")&&t.processReclaimed,"Skip unrelated records");
  t.context.manager.records=List.of();
  check(t.exitDiagnostic().endsWith("/exit_record_unavailable")&&!t.processReclaimed,"Missing record");
  t.context.manager.denied=true;
  t.expect(info(worker,3),false,false,"History denied"); t.context.manager.denied=false;
  Build.VERSION.SDK_INT=29;
  t.expect(info(worker,3),false,false,"Old Android"); Build.VERSION.SDK_INT=30;
  t.nativePid=0; t.expect(info(worker,3),false,false,"No worker identity");
  System.out.println("Production exit-record filter: worker identities, reclaim/crash and stale records passed");
 }
}
'''.replace('METHOD', method)

with tempfile.TemporaryDirectory(prefix='process-exit-') as folder:
    path = Path(folder)
    (path / 'ApplicationExitInfo.java').write_text(record)
    (path / 'ExitDiagnosticTest.java').write_text(fixture)
    subprocess.run(['javac', '-d', folder, str(path / 'ApplicationExitInfo.java'),
                    str(java / 'ProcessReclaimPolicy.java'),
                    str(root / 'validation/ProcessReclaimPolicyTest.java'),
                    str(path / 'ExitDiagnosticTest.java')], check=True)
    for name in ['ProcessReclaimPolicyTest', 'ExitDiagnosticTest']:
        subprocess.run(['java', '-ea', '-cp', folder,
                        'com.example.piliplus.official.' + name], check=True)
