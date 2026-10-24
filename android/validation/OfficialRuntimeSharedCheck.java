package com.example.piliplus.official;

import java.io.*;
import java.nio.channels.*;
import java.nio.file.*;
import java.util.*;

public final class OfficialRuntimeSharedCheck {
    public static void main(String[] args)throws Exception{
        if(args.length>0){
            File root=new File(args[0]);
            for(int i=0;i<12;i++)try(FileChannel channel=OfficialRuntimeCache.openLockChannel(root);FileLock lock=channel.lock()){
                Path value=root.toPath().resolve("counter");
                int n=Files.exists(value)?Integer.parseInt(Files.readString(value)):0;
                Thread.sleep(4);
                Files.writeString(value,Integer.toString(n+1));
                OfficialRuntimeCache.prune(root,"a".repeat(64));
            }
            return;
        }
        Path parent=Files.createTempDirectory("shared-runtime-check-");File root=parent.resolve("runtime").toFile();
        List<Process> workers=new ArrayList<>();
        for(int i=0;i<3;i++)workers.add(new ProcessBuilder(System.getProperty("java.home")+"/bin/java","-ea","-cp",System.getProperty("java.class.path"),OfficialRuntimeSharedCheck.class.getName(),root.toString()).inheritIO().start());
        for(Process worker:workers)if(worker.waitFor()!=0)throw new AssertionError("Shared writer failed");
        assert Files.readString(root.toPath().resolve("counter")).equals("36") : "Concurrent ownership overlapped";
        try(FileChannel channel=OfficialRuntimeCache.openLockChannel(root);FileLock lock=channel.lock()){
            throw new IOException("simulated initialization failure");
        }catch(IOException expected){}
        try(FileChannel channel=OfficialRuntimeCache.openLockChannel(root);FileLock lock=channel.tryLock()){
            assert lock!=null : "Initialization failure leaked the file lock";
        }
        Path outside=Files.writeString(parent.resolve("account"),"keep");
        Files.delete(root.toPath().resolve(".runtime.lock"));Files.createSymbolicLink(root.toPath().resolve(".runtime.lock"),outside);
        try{OfficialRuntimeCache.openLockChannel(root).close();throw new AssertionError("Lock followed a symbolic link");}catch(IOException expected){}
        assert Files.readString(outside).equals("keep");
        Files.delete(root.toPath().resolve(".runtime.lock"));Files.delete(root.toPath().resolve("counter"));Files.delete(root.toPath());
        Files.createSymbolicLink(root.toPath(),parent);
        try{OfficialRuntimeCache.openLockChannel(root).close();throw new AssertionError("Runtime root followed a symbolic link");}catch(IOException expected){}
        Files.delete(root.toPath());Files.delete(outside);Files.delete(parent);
        System.out.println("PASS shared runtime: three concurrent processes, cleanup serialization, failure unlock and symlink rejection");
    }
}
