package com.example.piliplus.official;

import java.nio.file.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.AtomicLong;

public final class OfficialMediaTransferCheck {
    private static final long SPACE = Long.MAX_VALUE;
    private static String key(int value) {
        return String.format("%064x", value);
    }
    private static void media(OfficialMediaCache cache, String key, String contents) throws Exception {
        var lease = cache.acquire(key, 2, SPACE);
        assert lease != null;
        for (String name : new String[] {"80.bin", "80.map", "30280.bin", "30280.map"})
            Files.writeString(lease.directory.toPath().resolve(name), contents);
        cache.markPlayed(lease);
        cache.release(lease, true);
    }
    public static void main(String[] args) throws Exception {
        boolean assertions = false;
        assert assertions = true;
        if (!assertions)
            throw new IllegalStateException("Run with assertions enabled");
        Path base = Files.createTempDirectory("piliplus-cache-transfer-");
        AtomicLong now = new AtomicLong(System.currentTimeMillis());
        var source = new OfficialMediaCache(base.resolve("source").toFile(), now::get, 3, 1000);
        var other = new OfficialMediaCache(base.resolve("other").toFile(), now::get, 3, 1000);
        var target = new OfficialMediaCache(base.resolve("target").toFile(), now::get, 2, 1000);
        try {
            media(source, key(1), "first");
            var original = source.acquire(key(1), 2, SPACE);
            Object inode = Files.getAttribute(original.directory.toPath().resolve("80.bin"), "unix:ino");
            var incoming = target.reserveIncoming(key(1), 2, SPACE);
            assert incoming != null && target.retained() == 1;
            assert !source.exportTo(key(1), incoming.directory) : "Active writer exported";
            assert !target.acceptIncoming(incoming) && source.retained() == 1;
            assert target.acquire(key(1), 2, SPACE) == null;
            assert target.reserveIncoming(key(1), 2, SPACE) == null;
            source.release(original, true);
            assert source.exportTo(key(1), incoming.directory);
            assert source.retained() == 0 && !source.contains(key(1));
            assert !original.directory.exists();
            assert !target.finishIncoming(key(2), incoming.directory, true);
            assert target.finishIncoming(key(1), incoming.directory, true) && target.contains(key(1));
            assert !incoming.directory.exists() && target.retained() == 1;
            assert !target.acceptIncoming(incoming) : "Late acknowledgement accepted";
            target.cancelIncoming(incoming);
            var acquired = target.acquire(key(1), 2, SPACE);
            assert acquired.reused && Files.readString(acquired.directory.toPath().resolve("80.bin")).equals("first");
            assert inode.equals(Files.getAttribute(acquired.directory.toPath().resolve("80.bin"), "unix:ino"));
            assert Files.exists(acquired.directory.toPath().resolve(".played"));
            assert target.reserveIncoming(key(1), 2, SPACE) == null : "Active destination overwritten";
            var second = target.reserveIncoming(key(2), 2, SPACE);
            assert second != null && target.retained() == 2;
            assert target.reserveIncoming(key(3), 2, SPACE) == null;
            assert target.acquire(key(3), 2, SPACE) == null : "Incoming reservation ignored";
            target.cancelIncoming(second);
            target.release(acquired, false);

            media(source, key(2), "cancel-before");
            var cancelled = target.reserveIncoming(key(2), 2, SPACE);
            target.cancelIncoming(cancelled);
            try {
                source.exportTo(key(2), cancelled.directory);
                throw new AssertionError("Cancelled destination accepted");
            } catch (java.io.IOException expected) {
                assert source.contains(key(2));
            }
            var discarded = target.reserveIncoming(key(2), 2, SPACE);
            assert source.exportTo(key(2), discarded.directory);
            target.cancelIncoming(discarded);
            assert !target.acceptIncoming(discarded) && !discarded.directory.exists();
            assert !source.contains(key(2)) && target.retained() == 0;

            // Each producer has its own worker and root; the incoming directory permits one claim.
            media(source, key(3), "source");
            media(other, key(3), "other");
            var contested = target.reserveIncoming(key(3), 2, SPACE);
            var executor = Executors.newFixedThreadPool(2);
            var start = new CyclicBarrier(2);
            boolean a, b;
            try {
                var one = executor.submit(() -> {start.await(); return source.exportTo(key(3), contested.directory);});
                var two = executor.submit(() -> {start.await(); return other.exportTo(key(3), contested.directory);});
                a = one.get(5, TimeUnit.SECONDS);
                b = two.get(5, TimeUnit.SECONDS);
            } finally {
                executor.shutdownNow();
            }
            assert a != b && target.acceptIncoming(contested);
            assert source.contains(key(3)) == !a && other.contains(key(3)) == !b;
            var winner = target.acquire(key(3), 2, SPACE);
            assert Files.readString(winner.directory.toPath().resolve("80.bin")).equals(a ? "source" : "other");
            target.release(winner, false);
            source.clear();other.clear();

            media(source, key(4), "expired");
            var expired = target.reserveIncoming(key(4), 2, SPACE);
            assert source.exportTo(key(4), expired.directory);
            now.addAndGet(1000);
            target.prune();
            assert !expired.directory.exists() && !target.acceptIncoming(expired);
            var empty = target.reserveIncoming(key(5), 2, SPACE);
            now.addAndGet(1000);
            target.prune();
            assert !empty.directory.exists() && target.retained() == 0;
            var renewed = target.reserveIncoming(key(5), 2, SPACE);
            assert !target.finishIncoming(key(5), empty.directory, false);
            assert renewed.directory.exists();
            target.cancelIncoming(renewed);
            var reclaimed = target.reserveIncoming(key(5), 2, SPACE);
            Files.delete(reclaimed.directory.toPath());
            target.cancelIncoming(reclaimed);
            assert target.retained() == 0 : "Externally reclaimed reservation remains occupied";

            media(source, key(6), "restart");
            var restart = target.reserveIncoming(key(6), 2, SPACE);
            assert source.exportTo(key(6), restart.directory);
            var restarted = new OfficialMediaCache(base.resolve("target").toFile(), now::get, 2, 1000);
            assert !restart.directory.exists() && restarted.retained() == 0;
            // The old manager is stopped at a process restart; it is deliberately not reused here.

            var budget = new OfficialMediaCache(base.resolve("budget").toFile(), now::get, 2, 1000);
            long oneReservation = 2 * OfficialMediaCache.TRACK_BYTES + 1024 * 1024;
            assert budget.reserveIncoming(key(7), 2, oneReservation * 2 - 1) == null;
            var reserved = budget.reserveIncoming(key(7), 2, oneReservation * 2);
            assert reserved != null;
            assert budget.reserveIncoming(key(8), 2, oneReservation * 2) == null;
            assert budget.acquire(key(8), 2, oneReservation * 2) == null;
            budget.clear();
            assert !reserved.directory.exists();

            media(source, key(9), "linked");
            var bad = restarted.reserveIncoming(key(9), 2, SPACE);
            Path external = Files.createDirectory(base.resolve("external"));
            Files.createSymbolicLink(bad.directory.toPath().resolve("claim"), external);
            assert !source.exportTo(key(9), bad.directory);
            assert !restarted.acceptIncoming(bad);
            restarted.cancelIncoming(bad);
            assert Files.isDirectory(external) && source.contains(key(9));
            var corrupted = restarted.reserveIncoming(key(9), 2, SPACE);
            assert source.exportTo(key(9), corrupted.directory);
            Files.createSymbolicLink(corrupted.directory.toPath().resolve("claim").resolve(key(9)).resolve("link"), external);
            assert !restarted.acceptIncoming(corrupted);
            restarted.cancelIncoming(corrupted);
            assert Files.isDirectory(external);
            source.clear();other.clear();restarted.clear();
            System.out.println("PASS: atomic move, exclusive lease/claim, budgets, cancellation, expiry, restart, late reply, links and retained metadata");
        } finally {
            try (var paths = Files.walk(base)) {
                for (Path path : paths.sorted(java.util.Comparator.reverseOrder()).toList())
                    Files.delete(path);
            }
        }
    }
}
