package com.example.piliplus.official;

import android.app.Service;
import android.content.*;
import android.os.*;
import android.view.Surface;
import android.view.SurfaceControl;
import java.io.IOException;
import java.util.*;
import java.util.concurrent.CompletableFuture;
import java.util.function.Predicate;

/** One frontend with bounded, independently clocked playback slots and media preloads. */
public final class OfficialPlaybackCoordinator extends Service {
    static final int SLOT_COUNT = OfficialPlaybackBudget.MAX_SLOTS;
    private int slotCount = 3;
    private static final Class<?>[] WORKERS = {OfficialPlaybackWorker.First.class,
            OfficialPlaybackWorker.Second.class, OfficialPlaybackWorker.Third.class,
            OfficialPlaybackWorker.Fourth.class};
    private final Handler main = new Handler(Looper.getMainLooper());
    private final Slot[] slots = new Slot[SLOT_COUNT];
    private CompletableFuture<Void> tail = CompletableFuture.completedFuture(null);
    private CompletableFuture<Void> entryReset = CompletableFuture.completedFuture(null);
    private Messenger client;
    private IBinder owner;
    private long session;
    private Slot active;
    private Bundle window;
    private boolean opening, terminating, gateAllowed = true;
    private int gateParallelism = OfficialRuntime.PRELOAD_PARALLELISM;
    private String scope;
    private final Map<String, Integer> preloadOwners = new LinkedHashMap<>();
    private final Map<String, String> preloadCandidates = new HashMap<>();
    private List<String> playbackCandidates = Collections.emptyList();
    private final Map<String, Bundle> listPreloads = new LinkedHashMap<>();
    private int nextPreloadOwner, preloadTurn, visibleCount;
    private String nextListCandidate;
    private long nextPreloadTurn;
    private Bundle preloadControl;
    private final IBinder.DeathRecipient ownerDeath = () -> main.post(this::terminate);
    private final Messenger inbox = new Messenger(new Handler(Looper.getMainLooper(), this::receive));

    private static <T> CompletableFuture<T> failed(String reason) {
        CompletableFuture<T> future = new CompletableFuture<>();
        future.completeExceptionally(new IOException(reason));
        return future;
    }
    private static Bundle success() {
        Bundle result = new Bundle(); result.putBoolean("ok", true); return result;
    }
    private static void trace(String value) {
        if (android.util.Log.isLoggable("PiliPreload", android.util.Log.DEBUG))
            android.util.Log.d("PiliPool", value);
    }
    @Override public IBinder onBind(Intent intent) { return inbox.getBinder(); }
    @Override public void onCreate() {
        super.onCreate();
        slotCount = OfficialPlaybackBudget.slots(this);
        main.postDelayed(this::expire, 30000);
    }
    private void kill() { android.os.Process.killProcess(android.os.Process.myPid()); }
    private void terminate() {
        if (terminating) return;
        terminating = true; active = null;
        List<CompletableFuture<Void>> stops = new ArrayList<>();
        for (Slot slot : slots.clone()) if (slot != null) stops.add(retire(slot));
        CompletableFuture.allOf(stops.toArray(new CompletableFuture<?>[0])).whenComplete((ignored, error) -> kill());
    }

    private final class Slot {
        final int index;
        final long identity = SystemClock.elapsedRealtimeNanos();
        final CompletableFuture<Void> ready = new CompletableFuture<>(), gone = new CompletableFuture<>();
        final Map<Integer, CompletableFuture<Bundle>> pending = new HashMap<>();
        final Messenger replies = new Messenger(new Handler(Looper.getMainLooper(), this::receive));
        final IBinder.DeathRecipient death = () -> main.post(this::died);
        Messenger remote;
        IBinder binder;
        int serial, pid;
        boolean bound, retired, retained, preloadConfigured;
        long epoch, touched, exitPosition = -1;
        Bundle source, checkpoint;
        CompletableFuture<Bundle> stable;
        long returnTarget = -1;
        final ServiceConnection connection = new ServiceConnection() {
            @Override public void onServiceConnected(ComponentName name, IBinder service) {
                if (retired) return;
                binder = service; remote = new Messenger(service);
                try { service.linkToDeath(death, 0); }
                catch (RemoteException error) { died(); return; }
                raw("create", new Bundle()).whenComplete((reply, error) -> {
                    if (error != null) ready.completeExceptionally(error);
                    else ready.complete(null);
                });
            }
            @Override public void onServiceDisconnected(ComponentName name) { died(); }
            @Override public void onBindingDied(ComponentName name) { died(); }
            @Override public void onNullBinding(ComponentName name) { died(); }
        };
        Slot(int index) {
            this.index = index;
            bound = bindService(new Intent(OfficialPlaybackCoordinator.this, WORKERS[index]),
                    connection, Context.BIND_AUTO_CREATE);
            if (!bound) {
                ready.completeExceptionally(new IOException("worker_bind_failed"));
                main.post(() -> retire(this));
            }
            main.postDelayed(() -> {
                if (!ready.isDone() && !retired) {
                    ready.completeExceptionally(new IOException("worker_bind_timeout"));
                    retire(this);
                }
            }, 12000);
        }
        CompletableFuture<Bundle> call(String op, Bundle data) {
            return ready.thenCompose(ignored -> raw(op, data));
        }
        CompletableFuture<Bundle> raw(String op, Bundle data) {
            if (retired || remote == null) return failed("worker_unavailable");
            int id = ++serial;
            CompletableFuture<Bundle> future = new CompletableFuture<>();
            pending.put(id, future);
            Bundle copy = new Bundle(data);
            copy.putString("op", op); copy.putLong("session", identity);
            Message message = Message.obtain(null, OfficialPlaybackService.COMMAND, id, 0);
            message.replyTo = replies; message.setData(copy);
            try { remote.send(message); }
            catch (RemoteException error) { died(); }
            main.postDelayed(() -> {
                if (pending.remove(id) == future) {
                    future.completeExceptionally(new IOException("worker_timeout_" + op));
                    if (active == this) terminate(); else retire(this);
                }
            }, op.equals("open") || op.equals("warmUp") ? 45000 : 8000);
            return future;
        }
        boolean receive(Message message) {
            Bundle data = message.getData(); data.setClassLoader(getClassLoader());
            if (data.getLong("session") != identity || retired) {
                releaseFrame(data); return true;
            }
            if (message.what == OfficialPlaybackService.REPLY) {
                if (data.getInt("pid") > 0) pid = data.getInt("pid");
                CompletableFuture<Bundle> future = pending.remove(message.arg1);
                if (future != null) {
                    if (data.getBoolean("ok")) future.complete(data);
                    else future.completeExceptionally(new IOException(data.getString("error", "worker_failed")));
                } else if (data.getString("screenshot") != null) {
                    new java.io.File(data.getString("screenshot")).delete();
                }
            } else if (message.what == OfficialPlaybackService.EVENT) {
                event(this, data);
            }
            return true;
        }
        void died() {
            if (gone.isDone()) return;
            boolean activeFailure = !retired && active == this;
            retired = true; ++epoch; retained = false; source = checkpoint = null;
            if (slots[index] == this) slots[index] = null;
            if (bound) { unbindService(connection); bound = false; }
            // Suppress command failures until Binder death confirms the whole owner stopped.
            if (activeFailure) terminate();
            // Completion callbacks may synchronously select a replacement slot.
            IOException error = new IOException("worker_process_died");
            ready.completeExceptionally(error);
            for (CompletableFuture<Bundle> future : new ArrayList<>(pending.values()))
                future.completeExceptionally(error);
            pending.clear();
            gone.complete(null);
        }
    }
    private Slot slot(int index) {
        Slot result = slots[index];
        if (result == null) slots[index] = result = new Slot(index);
        return result;
    }
    private CompletableFuture<Void> retire(Slot slot) {
        if (slot.retired) return slot.gone;
        slot.retired = true; ++slot.epoch; slot.retained = false;
        trace("RETIRE slot=" + slot.index + " pid=" + slot.pid);
        if (slot.remote != null) {
            Message stop = Message.obtain(null, OfficialPlaybackService.TERMINATE);
            stop.replyTo = slot.replies;
            try { slot.remote.send(stop); } catch (RemoteException ignored) {}
        }
        if (slot.bound) { unbindService(slot.connection); slot.bound = false; }
        if (slot.binder == null || !slot.binder.isBinderAlive()) slot.died();
        main.postDelayed(() -> { if (!slot.gone.isDone()) kill(); }, 3000);
        return slot.gone;
    }
    private static void releaseFrame(Bundle data) {
        Surface frame = data.getParcelable("frameSurface");
        if (frame != null) frame.release();
    }
    private void send(Messenger target, int what, int id, long token, Bundle data) {
        Bundle copy = new Bundle(data); copy.putLong("session", token);
        Message message = Message.obtain(null, what, id, 0); message.setData(copy);
        try { target.send(message); } catch (RemoteException error) { terminate(); }
    }
    private void emit(Bundle data) {
        if (client != null) send(client, OfficialPlaybackService.EVENT, 0, session, data);
    }
    private void event(Slot slot, Bundle data) {
        try {
            if (slot != active || slot.source == null
                    || data.getLong("load", -1) != slot.source.getLong("load", -2)) {
                if (slot.retained && ("error".equals(data.getString("event"))
                        || "resource_error".equals(data.getString("event")))) retire(slot);
                return;
            }
            String event = data.getString("event");
            if ("retained_prepared".equals(event) && slot.returnTarget >= 0) {
                data.putLong("target", slot.returnTarget); slot.returnTarget = -1;
            }
            if ("state".equals(event)) {
                gate(!data.getBoolean("preloadBuffering") && data.getLong("preloadBuffered") >= 5000, 1);
            } else if ("buffering".equals(event) && data.getBoolean("buffering")) gate(false, 1);
            emit(data);
        } finally { releaseFrame(data); }
    }
    private boolean receive(Message message) {
        if (message.what == OfficialPlaybackService.PREPARE_LIST_ENTRY) {
            if (!terminating && message.sendingUid == android.os.Process.myUid()
                    && message.replyTo != null && (owner == null || owner.equals(message.replyTo.getBinder()))
                    && tail.isDone() && entryReset.isDone() && active == null) {
                Bundle hint = message.getData();
                entryReset = prepareListEntry(hint).exceptionally(error -> null);
            }
            return true;
        }
        if (message.what == OfficialPlaybackService.TERMINATE_IDLE) {
            if (owner == null) terminate(); return true;
        }
        if (message.what == OfficialPlaybackService.TERMINATE) {
            if (owner != null && message.replyTo != null && owner.equals(message.replyTo.getBinder())) terminate();
            return true;
        }
        if (terminating || message.what != OfficialPlaybackService.COMMAND || message.replyTo == null) return true;
        Bundle data = new Bundle(message.getData()); data.setClassLoader(getClassLoader());
        Messenger caller = message.replyTo; int id = message.arg1;
        long token = data.getLong("session"); String op = data.getString("op", "");
        if (token == 0 && op.equals("pauseIdlePreloads")
                && message.sendingUid == android.os.Process.myUid()) {
            Bundle pause = new Bundle();
            pause.putBoolean("enabled", false);
            pause.putInt("priorityCount", 0);
            pause.putStringArrayList("candidates", new ArrayList<>());
            tail = tail.handle((done, error) -> null).thenCompose(done ->
                    reply(caller, id, token, owner == null && active == null && !terminating
                            ? dispatch("preloadControl", pause) : failed("session_changed"), op));
            return true;
        }
        try {
            if (owner == null) {
                if (!op.equals("create") || token <= 0) throw new IOException("create_first");
                client = caller; owner = caller.getBinder(); session = token; owner.linkToDeath(ownerDeath, 0);
            } else if (!owner.equals(caller.getBinder()) || session != token) throw new IOException("stale_session");
        } catch (Exception error) {
            Bundle reply = new Bundle(); reply.putString("error", "stale_session");
            send(caller, OfficialPlaybackService.REPLY, id, token, reply); releaseWindow(data); return true;
        }
        // A native pause/release may be waiting for a resource reply from the departing page.
        if ((op.equals("close") || op.equals("open")) && active != null)
            active.call("cancelResourceRefresh", new Bundle()).exceptionally(error -> null);
        if (op.equals("resourceUpdate")) {
            reply(caller, id, token, active == null ? failed("stale_resource_request") : active.call(op, data), op);
            return true;
        }
        tail = tail.handle((ignored, error) -> null).thenCompose(ignored -> {
            if (owner == null || session != token || !owner.equals(caller.getBinder())) {
                releaseWindow(data);
                reply(caller, id, token, failed("stale_session"), op);
                return CompletableFuture.completedFuture(null);
            }
            CompletableFuture<Bundle> operation;
            try { operation = dispatch(op, data); }
            catch (Exception error) { operation = failed("invalid_coordinator_command"); }
            return reply(caller, id, token, operation, op);
        });
        return true;
    }
    private static boolean workerDied(Throwable error) {
        for (int depth = 0; error != null && depth < 8; depth++, error = error.getCause())
            if (error instanceof IOException && "worker_process_died".equals(error.getMessage())) return true;
        return false;
    }
    private CompletableFuture<Void> reply(Messenger caller, int id, long token,
            CompletableFuture<Bundle> future, String op) {
        return future.handle((result, error) -> {
            if (terminating) return null;
            if ((op.equals("create") || op.equals("open")) && workerDied(error)) {
                terminate();
                return null;
            }
            Bundle data = result == null ? new Bundle() : new Bundle(result);
            data.putBoolean("ok", error == null);
            if (error != null) data.putString("error", "coordinator_command_failed");
            data.putInt("pid", active != null ? active.pid : slots[0] == null ? 0 : slots[0].pid);
            send(caller, OfficialPlaybackService.REPLY, id, token, data);
            if (op.equals("close") && error == null && token == session) {
                owner.unlinkToDeath(ownerDeath, 0); owner = null; client = null; session = 0;
            }
            return null;
        });
    }
    private CompletableFuture<Bundle> dispatch(String op, Bundle data) {
        switch (op) {
            case "create": return slot(0).ready.thenApply(ignored -> success());
            case "warmUp":
                return slot(0).call(op, data).thenApply(reply -> {
                    slot(1).call("warmUp", new Bundle()).exceptionally(error -> null); return reply;
                });
            case "preload": return syncScope(data).thenCompose(ignored -> {
                int index = preloadOwnerIndex(data, true);
                if (holdsPreloadPosition(data)) {
                    listPreloads.remove(data.getString("preloadCandidate"));
                    trace("PRELOAD_HELD position=" + data.getLong("position"));
                    Bundle reply = success();
                    reply.putString("preloadState", "deferred");
                    return CompletableFuture.completedFuture(reply);
                }
                Slot target = slot(index);
                return configurePreloads(target).thenCompose(done -> target.call(op, data)).thenApply(reply -> {
                    String candidate = data.getString("preloadCandidate");
                    if (candidate != null) {
                        listPreloads.remove(candidate);
                        data.putString("preloadKey", reply.getString("preloadKey"));
                        listPreloads.put(candidate, data);
                        if (listPreloads.size() > OfficialPreloadCache.MAX_ENTRIES)
                            listPreloads.remove(listPreloads.keySet().iterator().next());
                    }
                    return reply;
                });
            });
            case "preloadControl":
                rememberPlaybackWindow(data);
                preloadControl = new Bundle(data);
                List<CompletableFuture<Bundle>> controls = new ArrayList<>();
                for (Slot target : slots) if (target != null && !target.retired) {
                    target.preloadConfigured = false;
                    controls.add(configurePreloads(target));
                }
                return CompletableFuture.allOf(controls.toArray(new CompletableFuture<?>[0]))
                        .thenApply(ignored -> success());
            case "surface": case "resize":
                if (!rememberWindow(data, op.equals("resize")))
                    return CompletableFuture.completedFuture(success());
                return active != null && windowFor(active.source)
                        ? attach(active, op) : CompletableFuture.completedFuture(success());
            case "volume": case "speed":
                return (active == null ? slot(0) : active).call(op, data);
            case "open":
                // The new session and surface can be set up while the parked player stops.
                return entryReset.thenCompose(done -> syncScope(data)).thenCompose(done -> open(data));
            case "close":
                nextListCandidate = null;
                return depart(data.getBoolean("retain"), data.getLong("load", -1), data.getLong("position", -1))
                        .thenApply(ignored -> { releaseWindow(window); window = null; gate(true, 4); return success(); });
            default:
                return active == null ? failed("no_active_media") : active.call(op, data);
        }
    }
    private int preloadOwnerIndex(Bundle request, boolean create) {
        String token = request.getString("preloadToken");
        if (token == null || !token.matches("[A-Za-z0-9_-]{1,80}")) {
            if (create) throw new IllegalArgumentException("Invalid preload token");
            return -1;
        }
        if (create) {
            String candidate = request.getString("preloadCandidate");
            if (candidate != null) {
                if (!candidate.matches("BV[0-9A-Za-z]{10}:[1-9][0-9]{0,18}"))
                    throw new IllegalArgumentException("Invalid preload candidate");
                preloadCandidates.put(token, candidate);
                for (Slot slot : slots) if (slot != null && slot.source != null
                        && token.equals(slot.source.getString("preloadToken")))
                    slot.source.putString("preloadCandidate", candidate);
            }
        }
        Integer index = preloadOwners.get(token);
        if (index != null || !create) return index == null ? -1 : index;
        index = nextPreloadOwner;
        if (preloadControl != null && preloadControl.getBoolean("enabled")) {
            String candidate = request.getString("preloadCandidate");
            int rank = playbackCandidates.indexOf(candidate);
            long position = request.getLong("position", -1);
            if (position == 0 && rank >= 0 && rank < slotCount) {
                // Keep neighboring cards on distinct idle workers even when their URLs arrive out of order.
                Slot preferred = slots[rank];
                if (preferred == null || (!preferred.retired && preferred != active && preferred.source == null))
                    index = rank;
                if (active == null && rank < visibleCount)
                    index = distinctVisibleOwner(index, rank);
            }
            if (rank > 0 && rank < visibleCount && ((position > 0 && rank < slotCount)
                    || (position == 0 && active == null && rank >= slotCount))) {
                // Taking an item interrupts unfinished preparations on its worker.
                Bundle previous = listPreloads.get(playbackCandidates.get(rank - 1));
                Integer previousOwner = previous != null && previous.getLong("position") == 0
                        ? preloadOwners.get(previous.getString("preloadToken")) : null;
                Slot assigned = slots[index];
                // Prepare a revisit where it can open without releasing the parked video.
                boolean parkedOther = position > 0 && active == null && assigned != null
                        && assigned.retained && assigned.source != null && !sameSource(assigned, request);
                if (index.equals(previousOwner) || parkedOther) {
                    int first = parkedOther ? rank : index + 1;
                    int alternatives = position > 0 ? slotCount : 1;
                    for (int offset = 0; offset < alternatives; offset++) {
                        int next = (first + offset) % slotCount;
                        Slot other = slots[next];
                        if (Objects.equals(next, previousOwner) || (parkedOther && other == null)) continue;
                        if (other != null && (other.retired || (position > 0
                                && (other == active || other.source != null)))) continue;
                        index = next;
                        break;
                    }
                }
                // After a refresh the following card can already own a worker from the old list.
                Bundle following = position == 0 && rank + 1 < visibleCount
                        ? listPreloads.get(playbackCandidates.get(rank + 1)) : null;
                if (following != null && following.getLong("position", -1) == 0
                        && index.equals(preloadOwners.get(following.getString("preloadToken")))) {
                    for (int offset = 1; offset < slotCount; offset++) {
                        int next = (index + offset) % slotCount;
                        Slot idle = slots[next];
                        if (idle != null && !idle.retired && idle.source == null && !Objects.equals(previousOwner, next)) {
                            index = next;
                            break;
                        }
                    }
                }
            }
            boolean preferIdle = rank == 0 || (rank > 0 && position == 0);
            Slot assigned = slots[index];
            // After a refresh, keep parked checkpoints and place the first new card where it can open.
            boolean freshFirst = active == null && rank == 0 && position == 0
                    && assigned != null && assigned.retained && assigned.source != null;
            boolean playingOther = preferIdle && active != null && assigned == active && active.source != null
                    && !candidate.equals(active.source.getString("preloadCandidate"));
            Bundle next = active != null && rank == 0 && !candidate.equals(nextListCandidate)
                    ? listPreloads.get(nextListCandidate) : null;
            Integer nextListOwner = next != null && next.getLong("position", -1) >= 0
                    && scope != null && scope.equals(next.getString("preloadScope"))
                    ? preloadOwners.get(next.getString("preloadToken")) : null;
            if (visibleCount > 0 && (freshFirst || playingOther || index.equals(nextListOwner))) {
                // A detail recommendation can preempt the next list video's unfinished read on the same worker.
                int fallback = index;
                for (int offset = 1; offset < slotCount; offset++) {
                    int other = (index + offset) % slotCount;
                    Slot idle = slots[other];
                    if (idle == null || idle.retired || idle == active || idle.source != null) continue;
                    fallback = other;
                    if (!Objects.equals(nextListOwner, other)) break;
                }
                index = fallback;
            }
        }
        nextPreloadOwner = (nextPreloadOwner + 1) % slotCount;
        preloadOwners.put(token, index);
        if (preloadOwners.size() > 128) {
            String oldest = preloadOwners.keySet().iterator().next();
            preloadOwners.remove(oldest); preloadCandidates.remove(oldest);
        }
        return index;
    }
    private void rememberPlaybackWindow(Bundle data) {
        ArrayList<String> candidates = data.getStringArrayList("candidates");
        if (candidates == null || candidates.size() > 64)
            throw new IllegalArgumentException("Invalid playback window");
        for (String candidate : candidates)
            if (candidate == null || !candidate.matches("BV[0-9A-Za-z]{10}:[1-9][0-9]{0,18}"))
                throw new IllegalArgumentException("Invalid playback candidate");
        // Route entry pauses IO before open; keep its page ranking until the next page update.
        if (data.getBoolean("enabled") || !candidates.isEmpty()) {
            playbackCandidates = new ArrayList<>(new LinkedHashSet<>(candidates));
            visibleCount = Math.min(data.getInt("priorityCount"), playbackCandidates.size());
        }
    }
    private int distinctVisibleOwner(int preferred, int rank) {
        // Cards carried over from another page can already own a different worker from their rank.
        Set<Integer> owners = new HashSet<>();
        for (int i = 0; i < Math.min(visibleCount, slotCount); i++) {
            if (i == rank) continue;
            Bundle other = listPreloads.get(playbackCandidates.get(i));
            Integer owner = other != null && scope != null && scope.equals(other.getString("preloadScope"))
                    ? preloadOwners.get(other.getString("preloadToken")) : null;
            owners.add(owner == null ? i : owner);
        }
        if (owners.contains(preferred)) {
            for (int i = 0; i < slotCount; i++) {
                Slot idle = slots[i];
                if (idle != null && !idle.retired && idle.source == null && !owners.contains(i)) return i;
            }
        }
        return preferred;
    }
    private int playbackPriority(Slot slot) {
        String candidate = slot.source == null ? null : slot.source.getString("preloadCandidate");
        if (candidate == null && slot.source != null)
            candidate = preloadCandidates.get(slot.source.getString("preloadToken"));
        int rank = candidate == null || !slot.retained ? -1 : playbackCandidates.indexOf(candidate);
        return rank < 0 ? Integer.MAX_VALUE : rank;
    }
    private Slot evictionSlot(boolean preferRecentVisible) {
        return Arrays.stream(slots).filter(slot -> slot != null && slot != active && !slot.retired)
                .min(Comparator.<Slot>comparingInt(slot -> {
                    int rank = playbackPriority(slot);
                    return preferRecentVisible && rank < visibleCount ? 0 : rank;
                }).reversed()
                        .thenComparingLong(slot -> slot.touched)).orElse(null);
    }
    private CompletableFuture<Bundle> preloadGate(Slot target) {
        int rank = (target.index - preloadTurn + slotCount) % slotCount;
        int budget = gateParallelism / slotCount + (rank < gateParallelism % slotCount ? 1 : 0);
        Bundle gate = new Bundle();
        gate.putBoolean("allowed", gateAllowed && !opening && budget > 0);
        gate.putInt("parallelism", Math.max(1, budget));
        Bundle next = listPreloads.get(nextListCandidate);
        if (next != null && scope != null && scope.equals(next.getString("preloadScope"))
                && Objects.equals(preloadOwners.get(next.getString("preloadToken")), target.index)) {
            gate.putString("nextListKey", next.getString("preloadKey"));
            if (gateAllowed && gateParallelism < slotCount)
                gate.putLong("preloadTurnEnd", nextPreloadTurn);
        }
        return target.call("preloadPlayback", gate);
    }
    private CompletableFuture<Bundle> configurePreloads(Slot target) {
        if (target.preloadConfigured) return CompletableFuture.completedFuture(success());
        return preloadGate(target).thenCompose(ignored -> preloadControl == null
                ? CompletableFuture.completedFuture(success()) : target.call("preloadControl", preloadControl))
                .thenApply(reply -> { target.preloadConfigured = true; return reply; });
    }
    private void updatePreloadGates() {
        for (Slot target : slots) if (target != null && !target.retired)
            preloadGate(target).exceptionally(error -> null);
    }
    private void gate(boolean allowed, int parallelism) {
        long now = SystemClock.elapsedRealtime();
        boolean rotate = allowed && parallelism < slotCount && now >= nextPreloadTurn;
        if (gateAllowed == allowed && gateParallelism == parallelism && !rotate) return;
        if (rotate) { preloadTurn = (preloadTurn + 1) % slotCount; nextPreloadTurn = now + 1000; }
        gateAllowed = allowed; gateParallelism = parallelism;
        updatePreloadGates();
    }
    private CompletableFuture<Void> syncScope(Bundle request) {
        String incoming = request.getString("preloadScope");
        if (incoming == null || Objects.equals(incoming, scope)) return CompletableFuture.completedFuture(null);
        String previous = scope; scope = incoming; nextListCandidate = null;
        preloadOwners.clear(); preloadCandidates.clear(); listPreloads.clear(); nextPreloadOwner = 0;
        if (previous != null) playbackCandidates = Collections.emptyList();
        if (previous == null) return CompletableFuture.completedFuture(null);
        List<CompletableFuture<Void>> stops = new ArrayList<>();
        active = null;
        for (Slot slot : slots.clone()) if (slot != null) stops.add(retire(slot));
        return CompletableFuture.allOf(stops.toArray(new CompletableFuture<?>[0]));
    }
    private CompletableFuture<Bundle> poll(Slot slot, long epoch, Predicate<Bundle> done, long deadline) {
        if (slot.retired || slot.epoch != epoch || !slot.retained) return failed("retention_superseded");
        return slot.call("retainedState", new Bundle()).thenCompose(reply -> {
            Bundle state = reply.getBundle("retention");
            if (state == null || !state.getBoolean("parked")) return failed("retention_lost");
            if (done.test(state)) return CompletableFuture.completedFuture(state);
            if (SystemClock.elapsedRealtime() >= deadline) return failed("retention_not_settled");
            CompletableFuture<Bundle> result = new CompletableFuture<>();
            main.postDelayed(() -> poll(slot, epoch, done, deadline).whenComplete((value, error) -> {
                if (error == null) result.complete(value); else result.completeExceptionally(error);
            }), 50);
            return result;
        });
    }
    private CompletableFuture<Void> release(Slot slot) {
        return release(slot, false);
    }
    private CompletableFuture<Void> release(Slot slot, boolean reuse) {
        ++slot.epoch; slot.retained = false; slot.checkpoint = null; slot.stable = null;
        return slot.call(reuse ? "resetMedia" : "releaseMedia", new Bundle()).thenAccept(reply -> slot.source = null);
    }
    private CompletableFuture<Void> depart(boolean retain, long load, long position) {
        Slot departing = active;
        if (departing == null) return CompletableFuture.completedFuture(null);
        gate(false, 1);
        active = null;
        if (!retain || position < 0 || departing.source == null || departing.source.getLong("load") != load)
            return release(departing);
        Bundle data = new Bundle(); data.putLong("load", load);
        return departing.call("park", data).thenCompose(reply -> {
            Bundle state = reply.getBundle("retention");
            if (state == null || !state.getBoolean("accepted")) return release(departing);
            departing.retained = true; departing.exitPosition = position;
            departing.touched = SystemClock.elapsedRealtime(); long epoch = ++departing.epoch;
            trace("PARK slot=" + departing.index + " load=" + load);
            return poll(departing, epoch, value -> value.getBoolean("silent"), SystemClock.elapsedRealtime()+2000)
                    .handle((silent, error) -> {
                        if (error != null) return release(departing);
                        departing.stable = poll(departing, epoch, value -> value.getBoolean("settled"), SystemClock.elapsedRealtime()+3000);
                        departing.stable.whenComplete((settled, failure) -> {
                            if (failure != null || departing.epoch != epoch || !departing.retained) return;
                            departing.checkpoint = settled;
                            Bundle event = new Bundle(); event.putString("event", "retained_checkpoint");
                            event.putLong("originSession", departing.source.getLong("session"));
                            event.putLong("originLoad", departing.source.getLong("load"));
                            event.putLong("load", departing.source.getLong("load"));
                            event.putLong("position", settled.getLong("position"));
                            event.putString("preloadScope", departing.source.getString("preloadScope"));
                            event.putString("preloadToken", departing.source.getString("preloadToken")); emit(event);
                        });
                        return CompletableFuture.<Void>completedFuture(null);
                    }).thenCompose(future -> future);
        });
    }
    private boolean holdsPreloadPosition(Bundle request) {
        long position = request.getLong("position", -1);
        if (position <= 0) return false;
        // A settled player already owns this resume point. Recheck after any eviction.
        for (Slot slot : slots) {
            if (slot != null && slot.checkpoint != null && sameSource(slot, request)
                    && position == slot.checkpoint.getLong("position", -1)
                    && Objects.equals(request.getString("preloadToken"), slot.source.getString("preloadToken")))
                return true;
        }
        return false;
    }
    private boolean sameSource(Slot slot, Bundle request) {
        if (!slot.retained || slot.retired || slot.source == null || request.getString("cacheScope") == null) return false;
        for (String key : new String[]{"cacheScope", "preloadScope", "source", "audio"})
            if (!Objects.equals(request.getString(key), slot.source.getString(key))) return false;
        return true;
    }
    private CompletableFuture<Slot> select(Bundle request) {
        for (Slot slot : slots) if (slot != null && sameSource(slot, request) && slot.stable != null) {
            return slot.stable.handle((state, error) -> error == null ? state : null).thenCompose(state -> {
                long wanted = request.getLong("position", -1);
                if (state != null && (wanted == state.getLong("position")
                        || request.getBoolean("resumeFromCheckpoint") && wanted == slot.exitPosition))
                    return CompletableFuture.completedFuture(slot);
                return slot.retired ? freeSlot() : release(slot).thenApply(ignored -> slot);
            });
        }
        return selectPreloadOwner(request);
    }
    private CompletableFuture<Void> prepareListEntry(Bundle hint) {
        String candidate = hint.getString("candidate");
        Bundle request = listPreloads.get(candidate);
        if (request == null || request.getLong("position") != 0
                || scope == null || !scope.equals(hint.getString("preloadScope"))
                || !scope.equals(request.getString("preloadScope"))
                || !playbackCandidates.contains(candidate)) return CompletableFuture.completedFuture(null);
        int index = preloadOwnerIndex(request, false);
        if (index < 0) return CompletableFuture.completedFuture(null);
        for (int i = 0; i < slotCount; i++) {
            Slot held = slots[i];
            if (held == null || held.retired || !held.retained || held.source == null
                    || candidate.equals(held.source.getString("preloadCandidate")) || sameSource(held, request))
                return CompletableFuture.completedFuture(null);
        }
        Slot slot = slots[index];
        if (slot.checkpoint == null) return CompletableFuture.completedFuture(null);
        long epoch = slot.epoch;
        Bundle probe = new Bundle(request);
        probe.putBoolean("requireAccepted", true);
        return slot.call("preloadAvailable", probe).thenCompose(reply -> {
            if (!reply.getBoolean("preloadAvailable") || slot.retired || slots[index] != slot
                    || slot.epoch != epoch || !Objects.equals(scope, request.getString("preloadScope")))
                return CompletableFuture.completedFuture(null);
            trace("ENTRY_RESET slot=" + index);
            return release(slot, true).handle((done, error) -> error == null
                    ? CompletableFuture.<Void>completedFuture(null) : retire(slot)).thenCompose(done -> done);
        });
    }
    private CompletableFuture<Slot> selectPreloadOwner(Bundle request) {
        int index = preloadOwnerIndex(request, false);
        Slot preload = index < 0 ? null : slots[index];
        if (preload == null || preload.retired) return freeSlot();
        if (preload.source == null) return preload.ready.thenApply(ignored -> preload);
        boolean fromList = request.getBoolean("preferPreloadOwner");
        if (preload.retained && preload.checkpoint == null && preload.stable != null
                && !preload.stable.isDone() && fromList
                && request.getLong("position", -1) == 0) return freeSlot(preload, false);
        if (!preload.retained || preload.checkpoint == null || preload.stable == null
                || !preload.stable.isDone() || preload.stable.isCompletedExceptionally()) return freeSlot();
        long epoch = preload.epoch;
        return preload.call("preloadAvailable", request)
                .handle((reply, error) -> error == null && reply.getBoolean("preloadAvailable"))
                .thenCompose(available -> {
                    if (!available || preload.retired || slots[index] != preload || preload.epoch != epoch)
                        return freeSlot();
                    // A revisit keeps recently watched visible players; a fresh entry favors its prepared worker.
                    if (fromList && request.getLong("position", 0) > 0)
                        return freeSlot(preload, true);
                    Slot alternative = evictionSlot(false);
                    boolean reuseOwner = fromList && alternative != null && alternative.retained;
                    if (!reuseOwner && alternative != null && playbackPriority(alternative) > playbackPriority(preload))
                        return freeSlot();
                    return release(preload, true).thenApply(ignored -> {
                        trace("PRELOAD_OWNER slot=" + preload.index + " load=" + request.getLong("load"));
                        return preload;
                    });
                });
    }
    private CompletableFuture<Slot> freeSlot() {
        return freeSlot(null, false);
    }
    private CompletableFuture<Slot> freeSlot(Slot reuseIfEvicted, boolean preferRecentVisible) {
        for (int i = 0; i < slotCount; i++) {
            Slot slot = slots[i];
            if (slot == null) { Slot created = slot(i); return created.ready.thenApply(ignored -> created); }
            if (!slot.retired && slot.source == null) return slot.ready.thenApply(ignored -> slot);
        }
        Slot oldest = evictionSlot(preferRecentVisible);
        // On a rapid list entry the preload owner may still be settling its previous pause.
        if (oldest != null) return release(oldest, oldest == reuseIfEvicted).thenApply(ignored -> oldest);
        for (Slot slot : slots) if (slot != null && slot.retired)
            return slot.gone.thenCompose(ignored -> freeSlot());
        return failed("no_playback_slot");
    }
    private CompletableFuture<Void> transfer(Slot target, Bundle request) {
        int index = preloadOwnerIndex(request, false);
        Slot source = index < 0 ? null : slots[index];
        if (source == target || source == null || source.retired) return CompletableFuture.completedFuture(null);
        return target.call("cacheReserve", request).thenCompose(reply -> {
            String directory = reply.getString("cacheTransfer");
            if (directory == null) return CompletableFuture.completedFuture(null);
            Bundle move = new Bundle(request); move.putString("cacheTransfer", directory);
            return export(source, move, SystemClock.elapsedRealtime()+1200).thenCompose(exported ->
                    target.call(exported ? "cacheAccept" : "cacheCancel", move))
                    .handle((accepted, error) -> error == null && accepted.getBoolean("cacheTransferred"))
                    .thenCompose(accepted -> accepted ? CompletableFuture.<Void>completedFuture(null)
                            : target.call("cacheCancel", move).<Void>handle((ignored, error) -> null));
        }).exceptionally(error -> null);
    }
    private CompletableFuture<Boolean> export(Slot source, Bundle data, long deadline) {
        return source.call("cacheExport", data).thenCompose(reply -> {
            if (reply.getBoolean("cacheTransferred")) return CompletableFuture.completedFuture(true);
            if (!"pending".equals(reply.getString("cacheTransferState"))
                    || SystemClock.elapsedRealtime() >= deadline) return CompletableFuture.completedFuture(false);
            CompletableFuture<Boolean> result = new CompletableFuture<>();
            main.postDelayed(() -> export(source, data, deadline).whenComplete((value, error) -> {
                if (error == null) result.complete(value); else result.completeExceptionally(error);
            }), 30); return result;
        });
    }
    private void rememberSource(Slot slot, Bundle request) {
        String candidate = preloadCandidates.get(request.getString("preloadToken"));
        if (candidate == null && sameSource(slot, request))
            candidate = slot.source.getString("preloadCandidate");
        slot.source = new Bundle(request);
        slot.source.putString("preloadCandidate", candidate);
    }
    private String nextVisibleCandidate(Bundle request) {
        if (active != null || !request.getBoolean("preferPreloadOwner")
                || request.getBoolean("audioOnly") || request.getBoolean("isLive")
                || request.getBoolean("retainPrevious") || request.getLong("position") != 0) return null;
        String clicked = preloadCandidates.get(request.getString("preloadToken"));
        int rank = playbackCandidates.indexOf(clicked);
        if (rank < 0 || rank + 1 >= visibleCount) return null;
        return playbackCandidates.get(rank + 1);
    }
    private CompletableFuture<Bundle> open(Bundle request) {
        nextListCandidate = nextVisibleCandidate(request);
        opening = true; gate(false, 1);
        CompletableFuture<Bundle> result;
        if (active != null && request.getBoolean("preserveOutput") && !request.getBoolean("retainPrevious")) {
            rememberSource(active, request);
            result = active.call("open", request);
        } else {
            result = depart(request.getBoolean("retainPrevious"), request.getLong("previousLoad", -1),
                    request.getLong("previousPosition", -1)).thenCompose(ignored -> select(request)).thenCompose(target -> {
                boolean restore = target.retained && sameSource(target, request) && target.checkpoint != null;
                active = target; target.touched = SystemClock.elapsedRealtime();
                Bundle opening = new Bundle(request);
                if (restore) {
                    target.returnTarget = request.getLong("position");
                    opening.putLong("position", target.checkpoint.getLong("position"));
                }
                rememberSource(target, request);
                opening.putBoolean("awaitOutput", !matchingWindow(request));
                CompletableFuture<Bundle> attached = matchingWindow(request) ? attach(target, "surface")
                        : CompletableFuture.completedFuture(success());
                return attached.thenCompose(ignored -> {
                    if (!restore) return transfer(target, opening).thenCompose(done -> target.call("open", opening));
                    return target.call("restoreRetained", opening).handle((reply, error) -> reply).thenCompose(reply -> {
                        Bundle state = reply == null ? null : reply.getBundle("retention");
                        if (state != null && state.getBoolean("restored")) {
                            trace("RESTORE slot="+target.index+" load="+request.getLong("load")+" position="+opening.getLong("position"));
                            target.retained = false; ++target.epoch; return CompletableFuture.completedFuture(reply);
                        }
                        target.returnTarget = -1;
                        return release(target).thenCompose(done -> {
                            rememberSource(target, request);
                            Bundle fresh = new Bundle(request);
                            fresh.putBoolean("awaitOutput", !matchingWindow(request));
                            CompletableFuture<Bundle> windowReady = matchingWindow(request) ? attach(target, "surface")
                                    : CompletableFuture.completedFuture(success());
                            return windowReady.thenCompose(attachedAgain -> transfer(target, fresh))
                                    .thenCompose(moved -> target.call("open", fresh));
                        });
                    });
                });
            });
        }
        return result.whenComplete((reply, error) -> {
            opening = false;
            if (error != null) { nextListCandidate = null; gate(false, 1); }
            updatePreloadGates();
        });
    }
    private boolean windowFor(Bundle source) {
        return source != null && window != null
                && source.getLong("load", -1) == window.getLong("load", -2);
    }
    private boolean matchingWindow(Bundle source) {
        if (!windowFor(source)) return false;
        Surface surface = window.getParcelable("surface"); return surface != null && surface.isValid();
    }
    private CompletableFuture<Bundle> attach(Slot target, String op) {
        Bundle data = new Bundle(window);
        if (op.equals("resize")) data.remove("surface");
        return target.call(op, data);
    }
    private boolean rememberWindow(Bundle data, boolean resize) {
        if (window != null && data.getInt("surfaceGeneration", -1) < window.getInt("surfaceGeneration", -1)) {
            releaseWindow(data); return false;
        }
        Bundle next = new Bundle(data);
        if (resize && window != null && window.getLong("load") == data.getLong("load")) {
            next.putParcelable("surface", window.getParcelable("surface")); window.remove("surface");
        }
        releaseWindow(window); window = next;
        return true;
    }
    private static void releaseWindow(Bundle data) {
        if (data == null) return;
        Surface surface = data.getParcelable("surface"); if (surface != null) surface.release();
        SurfaceControl parent = data.getParcelable("parent"); if (parent != null) parent.release();
    }
    private void expire() {
        tail = tail.handle((ignored, error) -> null).thenCompose(ignored -> {
            List<CompletableFuture<Void>> stops = new ArrayList<>(); long now = SystemClock.elapsedRealtime();
            for (Slot slot : slots.clone()) if (slot != null && slot != active && slot.retained
                    && now-slot.touched >= OfficialMediaCache.TTL_MILLIS) stops.add(release(slot));
            return CompletableFuture.allOf(stops.toArray(new CompletableFuture<?>[0]));
        });
        main.postDelayed(this::expire, 30000);
    }
    @Override public void onTrimMemory(int level) {
        super.onTrimMemory(level);
        if (level != TRIM_MEMORY_UI_HIDDEN && level >= TRIM_MEMORY_RUNNING_LOW)
            tail = tail.handle((ignored, error) -> null).thenCompose(ignored -> {
                List<CompletableFuture<Void>> stops = new ArrayList<>();
                for (Slot slot : slots.clone()) if (slot != null && slot != active) stops.add(retire(slot));
                return CompletableFuture.allOf(stops.toArray(new CompletableFuture<?>[0]));
            });
    }
    @Override public boolean onUnbind(Intent intent) { terminate(); return false; }
    @Override public void onDestroy() { terminate(); super.onDestroy(); }
}
