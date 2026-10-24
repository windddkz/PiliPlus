package com.example.piliplus.official;

import java.nio.file.*;
import java.util.concurrent.atomic.AtomicLong;

public final class OfficialMediaBudgetCheck {
    static String key(int n){return String.format("%064x",n);}
    public static void main(String[] args)throws Exception{
        Path root=Files.createTempDirectory("media-budget-check-");
        AtomicLong clock=new AtomicLong(System.currentTimeMillis());
        long leaseBytes=2*OfficialMediaCache.TRACK_BYTES+1024*1024;
        OfficialMediaCache cache=new OfficialMediaCache(root.toFile(),clock::get,30,1000,k->0,2*leaseBytes);
        var a=cache.acquire(key(1),2,Long.MAX_VALUE);
        var b=cache.reserveIncoming(key(2),2,Long.MAX_VALUE);
        assert a!=null&&b!=null;
        assert cache.acquire(key(3),2,Long.MAX_VALUE)==null : "Incoming reservation escaped the slot budget";
        assert cache.reserveIncoming(key(4),2,Long.MAX_VALUE)==null;
        cache.finishIncoming(key(2),b.directory,false);
        var c=cache.acquire(key(3),2,Long.MAX_VALUE);assert c!=null;
        cache.release(a,false);cache.release(c,false);
        var ladder=cache.acquire(key(5),7,Long.MAX_VALUE);assert ladder==null;
        for(long invalid:new long[]{0,-1,OfficialMediaCache.TOTAL_BYTES+1}){
            try{new OfficialMediaCache(root.toFile(),clock::get,30,1000,k->0,invalid);throw new AssertionError("Invalid budget accepted");}
            catch(IllegalArgumentException expected){}
        }
        cache.clear();Files.delete(root);
        System.out.println("Slot lease/incoming budget, cancellation, overflow and total cap passed");
    }
}
