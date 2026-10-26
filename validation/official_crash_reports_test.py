#!/usr/bin/env python3
"""Run the production private recorder/exporter against Android filesystem/exit stubs."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
java=root/'android/app/src/main/java/com/example/piliplus/official'
files={
'android/content/Context.java':'''package android.content;
import java.io.*;import android.app.ActivityManager;
public class Context {public static final String ACTIVITY_SERVICE="activity";public File root;public ActivityManager manager=new ActivityManager();public Context(File r){root=r;}public Context getApplicationContext(){return this;}public File getFilesDir(){return root;}public File getCacheDir(){return root;}public Object getSystemService(String n){return manager;}public String getPackageName(){return "test";}public Assets getAssets(){return new Assets();}public static class Assets{public InputStream open(String n){return new ByteArrayInputStream("{\\"library\\":\\"fixed\\"}".getBytes());}}}
''',
'android/app/ActivityManager.java':'''package android.app;import java.util.*;public class ActivityManager {public List<ApplicationExitInfo> records=List.of();public List<ApplicationExitInfo> getHistoricalProcessExitReasons(String n,int p,int c){return records;}}''',
'android/app/ApplicationExitInfo.java':'''package android.app;import java.io.*;public class ApplicationExitInfo {public static final int REASON_CRASH_NATIVE=5;public int pid=42;public long timestamp=2000;public String name="test:official_player1";public int getPid(){return pid;}public long getTimestamp(){return timestamp;}public String getProcessName(){return name;}public int getReason(){return 5;}public int getStatus(){return 6;}public InputStream getTraceInputStream(){return new ByteArrayInputStream(new byte[0]);}}''',
'android/os/Build.java':'''package android.os;public class Build {public static String MANUFACTURER="test",MODEL="phone";public static class VERSION {public static int SDK_INT=36;public static String RELEASE="16";}}''',
'android/os/SystemClock.java':'''package android.os;public class SystemClock{public static long elapsedRealtime(){return 100;}}''',
'android/os/Looper.java':'''package android.os;public class Looper{public static Looper getMainLooper(){return new Looper();}}''',
'android/os/Handler.java':'''package android.os;public class Handler{public Handler(Looper l){}public void post(Runnable r){r.run();}}''',
'com/example/piliplus/BuildConfig.java':'''package com.example.piliplus;public class BuildConfig {public static String VERSION_NAME="test";public static int VERSION_CODE=442;}''',
'io/flutter/plugin/common/MethodChannel.java':'''package io.flutter.plugin.common;public class MethodChannel{public interface Result{void success(Object v);void error(String c,String m,Object d);}}''',
'com/example/piliplus/official/ReportsTest.java':r'''package com.example.piliplus.official;
import java.io.*;import java.nio.file.*;import java.util.*;import java.util.concurrent.*;import java.util.zip.*;import android.content.Context;import android.app.ApplicationExitInfo;import io.flutter.plugin.common.MethodChannel;
public class ReportsTest{
 static void check(boolean ok,String why){if(!ok)throw new AssertionError(why);}
 static class Result implements MethodChannel.Result{CountDownLatch done=new CountDownLatch(1);Object value;String error;public void success(Object v){value=v;done.countDown();}public void error(String c,String m,Object d){error=c;done.countDown();}Object waitValue()throws Exception{check(done.await(12,TimeUnit.SECONDS),"timed out");check(error==null,"export error "+error);return value;}}
 static Object export(OfficialCrashReports r,boolean clear)throws Exception{Result result=new Result();r.exportOrClear(clear,result);return result.waitValue();}
 public static void main(String[] args)throws Exception{
  Context context=new Context(new File(args[0]));OfficialCrashReports r=new OfficialCrashReports(context);
  check(export(r,false)==null,"empty export");ApplicationExitInfo exit=new ApplicationExitInfo();context.manager.records=List.of(exit);
  for(int i=0;i<100;i++)r.event("event",Map.of("position",i,"event","state","source","https://secret/?access_key=private","headers","Cookie: secret","error","https://private/"));
  for(int i=0;i<12;i++){r.record(42,1000,100+i,7,"native_process_died/https://secret/");export(r,false);}
  File dir=new File(context.root,"official_crashes");File[] reports=dir.listFiles();check(reports.length==10,"retention count");
  for(File file:reports){check(file.length()<=256*1024,"file limit");String text=Files.readString(file.toPath());check(!text.contains("secret")&&!text.contains("https://")&&!text.contains("Cookie")&&!text.contains("private"),"sensitive values retained");check(text.contains("reason: 5 status: 6")&&text.contains("crashing_thread_unavailable"),"exit/trace fields missing");check(!text.contains("position=19 ")&&text.contains("position=20 ")&&text.contains("position=99 "),"timeline retention");}
  String path=(String)export(r,false);try(ZipFile zip=new ZipFile(path)){check(zip.size()==11,"archive entries");check(zip.getEntry("runtime-manifest.json")!=null,"runtime identity missing");}
  // A stale or unrelated PID must not be attached to the current crash.
  exit.pid=43;r.record(42,1000,999,8,"native_process_died");export(r,false);
  String latest=Files.readString(Arrays.stream(dir.listFiles()).filter(f->f.getName().endsWith("-999.txt")).findFirst().orElseThrow().toPath());
  check(latest.contains("exit_record_unavailable")&&!latest.contains("reason: 5"),"unrelated exit accepted");
  File shared=new File(context.root,"share_plus");shared.mkdir();Files.writeString(new File(shared,"official-player-diagnostics.zip").toPath(),"test");Files.writeString(new File(shared,"unrelated").toPath(),"keep");
  export(r,true);check(dir.listFiles().length==0&&!new File(path).exists()&&!new File(shared,"official-player-diagnostics.zip").exists()&&new File(shared,"unrelated").exists(),"clear incomplete or unrelated share deleted");
  // Corrupt/oversized local files remain bounded during export, and unrelated files stay untouched.
  Files.writeString(new File(dir,"1000-1000.txt").toPath(),"x".repeat(300000));Files.writeString(new File(dir,"unrelated").toPath(),"keep");
  path=(String)export(r,false);try(ZipFile zip=new ZipFile(path)){check(zip.getEntry("1000-1000.txt").getSize()==256*1024,"oversized export");check(zip.getEntry("unrelated")==null,"unrelated export");}
  export(r,true);check(new File(dir,"unrelated").isFile(),"unrelated deletion");
  System.out.println("PASS: bounded reports/timeline/archive, exit identity, missing trace, sensitive-field exclusion, runtime manifest, empty export and clear");System.exit(0);
 }
}'''
}
with tempfile.TemporaryDirectory(prefix='pili-crash-reports-') as temp:
 p=Path(temp)
 for name,body in files.items():
  f=p/name;f.parent.mkdir(parents=True,exist_ok=True);f.write_text(body)
 sources=[str(p/name) for name in files]+[str(java/name) for name in ['OfficialCrashReports.java','OfficialCrashTrace.java']]
 subprocess.run(['javac','-d',temp,*sources],check=True)
 data=p/'data';data.mkdir()
 subprocess.run(['java','-ea','-cp',temp,'com.example.piliplus.official.ReportsTest',str(data)],check=True,timeout=30)
