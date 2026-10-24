package com.example.piliplus.official;

import java.io.File;
import java.io.IOException;
import java.nio.file.*;
import java.nio.file.attribute.BasicFileAttributes;
import java.util.*;
import java.util.function.LongSupplier;
import java.util.function.ToIntFunction;

/** Worker-owned cache leases; a native writer has exclusive access until its release completes. */
@android.annotation.TargetApi(26)
final class OfficialMediaCache {
    static final long TRACK_BYTES = 128L * 1024 * 1024;
    static final long ENTRY_BYTES = 21 * TRACK_BYTES + 1024 * 1024;
    static final long MIN_FREE_BYTES = 200L * 1024 * 1024;
    static final int MAX_ENTRIES = 64;
    static final long TOTAL_BYTES = 32L * 1024 * 1024 * 1024;
    static final long TTL_MILLIS = 20 * 60 * 1000L;
    private final Path root;
    private final LongSupplier now;
    private final int capacity;
    private final long ttl;
    private final long totalBytes;
    private final ToIntFunction<String> priority;
    private final Map<String, Entry> entries = new LinkedHashMap<>();
    private final Map<String, Incoming> incoming = new LinkedHashMap<>();

    static final class Incoming {
        final String key;
        final File directory;
        final long reservedBytes, created;
        private Incoming(String key, Path directory, long reservedBytes, long created) {
            this.key = key;
            this.directory = directory.toFile();
            this.reservedBytes = reservedBytes;
            this.created = created;
        }
    }

    private static final class Entry {
        final Path directory;
        long touched;
        Lease lease;
        boolean discard, played;
        boolean reusable = true;
        Entry(Path directory, long touched) {
            this.directory = directory;
            this.touched = touched;
        }
    }
    static final class Lease {
        final File directory;
        final long trackBytes;
        final long reservedBytes;
        final boolean reused;
        private final Entry entry;
        private Lease(Entry entry, int tracks, boolean reused) {
            this.entry = entry;
            this.directory = entry.directory.toFile();
            // Reserve every possible writer without reducing the active track for unused qualities.
            this.trackBytes = TRACK_BYTES;
            this.reservedBytes = tracks * TRACK_BYTES + 1024 * 1024;
            this.reused = reused;
        }
    }

    OfficialMediaCache(File root) throws IOException {
        this(root, System::currentTimeMillis, MAX_ENTRIES, TTL_MILLIS);
    }
    OfficialMediaCache(File root, ToIntFunction<String> priority) throws IOException {
        this(root, System::currentTimeMillis, MAX_ENTRIES, TTL_MILLIS, priority);
    }
    OfficialMediaCache(File root, ToIntFunction<String> priority, long totalBytes) throws IOException {
        this(root, System::currentTimeMillis, MAX_ENTRIES, TTL_MILLIS, priority, totalBytes);
    }
    OfficialMediaCache(File root, LongSupplier now, int capacity, long ttl) throws IOException {
        this(root, now, capacity, ttl, key -> Integer.MAX_VALUE);
    }
    OfficialMediaCache(File root, LongSupplier now, int capacity, long ttl,
            ToIntFunction<String> priority) throws IOException {
        this(root, now, capacity, ttl, priority, TOTAL_BYTES);
    }
    OfficialMediaCache(File root, LongSupplier now, int capacity, long ttl,
            ToIntFunction<String> priority, long totalBytes) throws IOException {
        if (capacity < 1 || capacity > MAX_ENTRIES || ttl <= 0
                || totalBytes < 1 || totalBytes > TOTAL_BYTES)
            throw new IllegalArgumentException("Invalid media cache budget");
        this.root = root.toPath();
        this.now = now;
        this.capacity = capacity;
        this.ttl = ttl;
        this.totalBytes = totalBytes;
        this.priority = priority;
        Files.createDirectories(this.root);
        if (!Files.isDirectory(this.root, LinkOption.NOFOLLOW_LINKS))
            throw new IOException("Invalid media cache root");
        try (DirectoryStream<Path> paths = Files.newDirectoryStream(this.root)) {
            for (Path path : paths) {
                String key = path.getFileName().toString();
                if (key.matches("\\.incoming-[0-9a-f]{32}")) {
                    delete(path);
                    continue;
                }
                if (!key.matches("[0-9a-f]{64}"))
                    continue;
                Path complete = path.resolve(".complete");
                if (Files.isDirectory(path, LinkOption.NOFOLLOW_LINKS)
                        && Files.isRegularFile(complete, LinkOption.NOFOLLOW_LINKS)) {
                    Entry entry = new Entry(path, Files.getLastModifiedTime(complete).toMillis());
                    if (fresh(entry) && bounded(path)) {
                        entry.played = Files.isRegularFile(
                                path.resolve(".played"), LinkOption.NOFOLLOW_LINKS);
                        entries.put(key, entry);
                        continue;
                    }
                }
                delete(path);
            }
        }
        prune();
        while (entries.size() > capacity || reservedBytes(null) > totalBytes)
            evictOldest(null);
    }

    Lease acquire(String key, int tracks, long usableBytes) throws IOException {
        if ((key != null && !key.matches("[0-9a-f]{64}")) || tracks < 1 || tracks > 21)
            throw new IllegalArgumentException("Invalid media cache identity");
        boolean reusable = key != null;
        if (key == null)
            key = (UUID.randomUUID().toString() + UUID.randomUUID()).replace("-", "");
        prune();
        if (incoming.containsKey(key))
            return null;
        Entry entry = entries.get(key);
        if (entry != null && entry.lease != null)
            return null;
        long reservation = tracks * TRACK_BYTES + 1024 * 1024;
        long budget = Math.min(totalBytes, Math.max(0, usableBytes / 2));
        if (usableBytes < MIN_FREE_BYTES || budget < reservation)
            return null;
        while (entries.size() + incoming.size() + (entry == null ? 1 : 0) > capacity
                || reservedBytes(entry) > budget - reservation) {
            if (!evictOldest(entry))
                return null;
            entry = entries.get(key);
        }
        boolean reused = entry != null;
        if (entry == null) {
            Path path = root.resolve(key);
            Files.createDirectory(path);
            entry = new Entry(path, now.getAsLong());
            entry.reusable = reusable;
            entries.put(key, entry);
        }
        // A crash during the lease leaves no completion marker; startup reclaims that directory.
        Files.deleteIfExists(entry.directory.resolve(".complete"));
        Lease lease = new Lease(entry, tracks, reused);
        entry.touched = now.getAsLong();
        entry.lease = lease;
        return lease;
    }

    void markPlayed(Lease lease) {
        Entry entry = lease.entry;
        if (entry.lease != lease || entries.get(entry.directory.getFileName().toString()) != entry)
            throw new IllegalArgumentException("Unowned media cache lease");
        entry.played = true;
        entry.touched = now.getAsLong();
    }

    void release(Lease lease, boolean keep) throws IOException {
        Entry entry = lease.entry;
        if (entry.lease != lease || entries.get(entry.directory.getFileName().toString()) != entry)
            throw new IllegalArgumentException("Unowned media cache lease");
        // Native release has completed; failed filesystem cleanup must remain retryable.
        entry.lease = null;
        try {
            if (keep && entry.reusable && !entry.discard && bounded(entry.directory)) {
                if (entry.played)
                    Files.write(entry.directory.resolve(".played"), new byte[0]);
                Path complete = entry.directory.resolve(".complete");
                Files.write(complete, new byte[0], StandardOpenOption.CREATE_NEW);
                entry.touched = now.getAsLong();
                Files.setLastModifiedTime(
                        complete, java.nio.file.attribute.FileTime.fromMillis(entry.touched));
            } else {
                delete(entry.directory);
                entries.remove(entry.directory.getFileName().toString());
            }
        } catch (IOException | SecurityException error) {
            entry.discard = true;
            throw error;
        }
        prune();
    }

    void clear() throws IOException {
        for (Incoming transfer : new ArrayList<>(incoming.values()))
            cancelIncoming(transfer);
        for (Entry entry : new ArrayList<>(entries.values())) {
            if (entry.lease != null)
                entry.discard = true;
            else
                remove(entry);
        }
    }
    void prune() throws IOException {
        for (Incoming transfer : new ArrayList<>(incoming.values())) {
            long age = now.getAsLong() - transfer.created;
            if (age < 0 || age >= ttl)
                cancelIncoming(transfer);
        }
        for (Entry entry : new ArrayList<>(entries.values()))
            if (entry.lease == null && (entry.discard || !fresh(entry)))
                remove(entry);
    }
    int retained() {
        return entries.size() + incoming.size();
    }
    boolean contains(String key) {
        Entry entry = entries.get(key);
        return readable(entry);
    }
    private boolean readable(Entry entry) {
        if (entry == null || entry.lease != null || entry.discard || !fresh(entry)
                || !Files.isRegularFile(
                        entry.directory.resolve(".complete"), LinkOption.NOFOLLOW_LINKS))
            return false;
        int tracks = 0;
        try (DirectoryStream<Path> files = Files.newDirectoryStream(entry.directory, "*.map")) {
            for (Path map : files) {
                String name = map.getFileName().toString();
                Path data = map.resolveSibling(name.substring(0, name.length() - 4) + ".bin");
                if (Files.isRegularFile(map, LinkOption.NOFOLLOW_LINKS) && Files.size(map) > 0
                        && Files.isRegularFile(data, LinkOption.NOFOLLOW_LINKS)
                        && Files.size(data) > 0)
                    tracks++;
            }
        } catch (IOException | SecurityException unavailable) {
            return false;
        }
        return tracks >= 2;
    }
    private long reservedBytes(Entry exclude) throws IOException {
        long bytes = 0;
        for (Incoming transfer : incoming.values())
            bytes += transfer.reservedBytes;
        for (Entry entry : entries.values()) {
            if (entry == exclude)
                continue;
            if (entry.lease != null) {
                bytes += entry.lease.reservedBytes;
            } else {
                try (DirectoryStream<Path> files = Files.newDirectoryStream(entry.directory)) {
                    for (Path file : files)
                        bytes += Files.readAttributes(file, BasicFileAttributes.class,
                                              LinkOption.NOFOLLOW_LINKS)
                                         .size();
                }
            }
        }
        return bytes;
    }

    Incoming reserveIncoming(String key, int tracks, long usableBytes) throws IOException {
        if (key == null || !key.matches("[0-9a-f]{64}") || tracks < 1 || tracks > 21)
            throw new IllegalArgumentException("Invalid incoming cache identity");
        prune();
        if (entries.containsKey(key) || incoming.containsKey(key)
                || Files.exists(root.resolve(key), LinkOption.NOFOLLOW_LINKS))
            return null;
        long reservation = tracks * TRACK_BYTES + 1024 * 1024;
        long budget = Math.min(totalBytes, Math.max(0, usableBytes / 2));
        if (usableBytes < MIN_FREE_BYTES || budget < reservation)
            return null;
        while (entries.size() + incoming.size() >= capacity
                || reservedBytes(null) > budget - reservation)
            if (!evictOldest(null))
                return null;
        Path directory = root.resolve(".incoming-" + UUID.randomUUID().toString().replace("-", ""));
        Files.createDirectory(directory);
        Incoming transfer = new Incoming(key, directory, reservation, now.getAsLong());
        incoming.put(key, transfer);
        return transfer;
    }

    // The receiving worker owns this reservation until acknowledgement, cancellation or expiry.
    boolean exportTo(String key, File destination) throws IOException {
        if (key == null || !key.matches("[0-9a-f]{64}"))
            throw new IllegalArgumentException("Invalid outgoing cache identity");
        Entry entry = entries.get(key);
        if (!readable(entry))
            return false;
        Path directory = destination.toPath();
        if (!directory.getFileName().toString().matches("\\.incoming-[0-9a-f]{32}")
                || !Files.isDirectory(directory, LinkOption.NOFOLLOW_LINKS)
                || !directory.toAbsolutePath().normalize().equals(directory.toRealPath()))
            throw new IOException("Invalid cache destination");
        Path claim = directory.resolve("claim");
        try {
            Files.createDirectory(claim);
        } catch (FileAlreadyExistsException claimed) {
            return false;
        }
        try {
            Files.move(entry.directory, claim.resolve(key), StandardCopyOption.ATOMIC_MOVE);
        } catch (IOException | SecurityException error) {
            try {
                Files.deleteIfExists(claim);
            } catch (IOException | SecurityException cleanup) {
                error.addSuppressed(cleanup);
            }
            throw error;
        }
        entries.remove(key);
        return true;
    }

    boolean acceptIncoming(Incoming transfer) throws IOException {
        prune();
        if (incoming.get(transfer.key) != transfer)
            return false;
        Path staging = transfer.directory.toPath();
        if (!Files.isDirectory(staging, LinkOption.NOFOLLOW_LINKS)
                || !staging.toAbsolutePath().normalize().equals(staging.toRealPath())
                || !Files.isDirectory(staging.resolve("claim"), LinkOption.NOFOLLOW_LINKS))
            return false;
        Path directory = staging.resolve("claim").resolve(transfer.key);
        Path complete = directory.resolve(".complete");
        if (!Files.isDirectory(directory, LinkOption.NOFOLLOW_LINKS)
                || !Files.isRegularFile(complete, LinkOption.NOFOLLOW_LINKS))
            return false;
        Entry received = new Entry(directory, Files.getLastModifiedTime(complete).toMillis());
        if (!readable(received) || !bounded(directory))
            return false;
        long bytes = 0;
        try (DirectoryStream<Path> paths = Files.newDirectoryStream(directory)) {
            for (Path path : paths)
                bytes += Files.size(path);
        }
        if (bytes > transfer.reservedBytes)
            return false;
        Path target = root.resolve(transfer.key);
        if (entries.containsKey(transfer.key) || Files.exists(target, LinkOption.NOFOLLOW_LINKS))
            return false;
        received = new Entry(target, received.touched);
        received.played = Files.isRegularFile(directory.resolve(".played"), LinkOption.NOFOLLOW_LINKS);
        Files.move(directory, target, StandardCopyOption.ATOMIC_MOVE);
        entries.put(transfer.key, received);
        // Keep the empty reservation registered if cleanup fails, so prune can retry it.
        cancelIncoming(transfer);
        return true;
    }

    void cancelIncoming(Incoming transfer) throws IOException {
        if (incoming.get(transfer.key) != transfer)
            return;
        Path directory = transfer.directory.toPath();
        try {
            delete(directory);
        } catch (NoSuchFileException missing) {
            if (!Files.notExists(directory, LinkOption.NOFOLLOW_LINKS))
                throw missing;
        }
        incoming.remove(transfer.key);
    }

    boolean finishIncoming(String key, File directory, boolean accept) throws IOException {
        Incoming transfer = incoming.get(key);
        if (transfer == null || !transfer.directory.equals(directory))
            return false;
        if (accept)
            return acceptIncoming(transfer);
        cancelIncoming(transfer);
        return true;
    }
    private boolean fresh(Entry entry) {
        long age = now.getAsLong() - entry.touched;
        return age >= 0 && age < ttl;
    }
    private int priority(Entry entry) {
        return Math.min(priority.applyAsInt(entry.directory.getFileName().toString()),
                entry.played ? 100 : Integer.MAX_VALUE);
    }
    private boolean evictOldest(Entry preserve) throws IOException {
        Entry oldest = null;
        for (Entry entry : entries.values())
            if (entry != preserve && entry.lease == null
                    && (oldest == null || priority(entry) > priority(oldest)
                            || (priority(entry) == priority(oldest)
                                    && entry.touched < oldest.touched)))
                oldest = entry;
        if (oldest == null)
            return false;
        remove(oldest);
        return true;
    }
    private void remove(Entry entry) throws IOException {
        delete(entry.directory);
        entries.remove(entry.directory.getFileName().toString());
    }
    private static boolean bounded(Path directory) throws IOException {
        long bytes = 0;
        int count = 0;
        try (DirectoryStream<Path> files = Files.newDirectoryStream(directory)) {
            for (Path file : files) {
                BasicFileAttributes attrs = Files.readAttributes(
                        file, BasicFileAttributes.class, LinkOption.NOFOLLOW_LINKS);
                if (!attrs.isRegularFile() || ++count > 44 || attrs.size() > ENTRY_BYTES - bytes)
                    return false;
                bytes += attrs.size();
            }
        }
        return true;
    }
    private static void delete(Path directory) throws IOException {
        Files.walkFileTree(directory, new SimpleFileVisitor<Path>() {
            @Override
            public FileVisitResult visitFile(Path file, BasicFileAttributes attrs)
                    throws IOException {
                Files.delete(file);
                return FileVisitResult.CONTINUE;
            }
            @Override
            public FileVisitResult postVisitDirectory(Path path, IOException error)
                    throws IOException {
                if (error != null)
                    throw error;
                Files.delete(path);
                return FileVisitResult.CONTINUE;
            }
        });
    }
}
