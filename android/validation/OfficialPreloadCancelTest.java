package com.example.piliplus.official;

import java.util.*;

/** A queued native open can reset an earlier IO interrupt before REMOVED arrives. */
public final class OfficialPreloadCancelTest {
    static final class Item {
        boolean opened, interrupted, released;
        int interrupts;
    }
    static final class Timer implements Comparable<Timer> {
        final long at, serial;
        final Runnable action;
        Timer(long at, long serial, Runnable action) {
            this.at = at;
            this.serial = serial;
            this.action = action;
        }
        public int compareTo(Timer other) {
            int order = Long.compare(at, other.at);
            return order != 0 ? order : Long.compare(serial, other.serial);
        }
    }
    static final class World
            implements OfficialPreloadCache.Backend<Item>, OfficialPreloadCache.Scheduler {
        final PriorityQueue<Timer> timers = new PriorityQueue<>();
        final Map<Item, long[]> removals = new IdentityHashMap<>();
        final Map<Item, long[]> additions = new IdentityHashMap<>();
        final Map<Item, long[]> detaches = new IdentityHashMap<>();
        long now, serial;
        int failures;
        final List<String> calls = new ArrayList<>();
        boolean throwInterrupt, throwRemove;
        final OfficialPreloadCache<Item> cache = new OfficialPreloadCache<>(this, this, () -> now);
        public void add(long r, long t, Item item) {
            additions.put(item, new long[] {r, t});
        }
        public void detach(long r, long t, Item item) {
            calls.add("detach");
            detaches.put(item, new long[] {r, t});
        }
        public void interrupt(Item item) throws Exception {
            if (item.released)
                throw new AssertionError("Interrupt after release");
            calls.add("interrupt");
            item.interrupts++;
            if (throwInterrupt)
                throw new Exception("IO interrupt failed");
            if (item.opened)
                item.interrupted = true;
        }
        public void remove(long r, long t, Item item) throws Exception {
            if (throwRemove) throw new Exception("Removal failed");
            calls.add("remove");
            if (removals.put(item, new long[] {r, t}) != null)
                throw new AssertionError("Duplicate removal");
        }
        public void release(Item item) {
            if (item.released)
                throw new AssertionError("Double release");
            item.released = true;
        }
        public void failed(Exception e) {
            failures++;
        }
        public void after(long delay, Runnable action) {
            timers.add(new Timer(now + delay, ++serial, action));
        }
        void advance(long to) {
            while (!timers.isEmpty() && timers.peek().at <= to) {
                Timer next = timers.remove();
                now = next.at;
                next.action.run();
            }
            now = to;
        }
        void removed(Item item) {
            long[] event = removals.get(item);
            cache.event(event[0], event[1], "REMOVED", 0);
        }
    }
    static void check(boolean yes) {
        if (!yes)
            throw new AssertionError();
    }
    public static void main(String[] args) throws Exception {
        World w = new World();
        Item selected = new Item(), cancelled = new Item();
        w.cache.add("selected", selected);
        w.cache.add("cancelled", cancelled);
        check(w.cache.take("selected", item -> {}));
        w.cache.discardExcept("selected");
        check(cancelled.interrupts == 2 && !cancelled.interrupted && !cancelled.released);
        w.advance(7);
        cancelled.opened = true;
        w.advance(40);
        check(cancelled.interrupted);
        check(selected.interrupts == 0);
        check(w.removals.size() == 1);
        w.removed(cancelled);
        int calls = cancelled.interrupts;
        w.advance(100);
        check(cancelled.interrupts == calls && cancelled.released);
        World failed = new World();
        Item pending = new Item();
        failed.cache.add("a", pending);
        failed.cache.discard("a");
        failed.throwInterrupt = true;
        failed.advance(40);
        check(failed.cache.isBroken() && failed.failures == 1);
        int stopped = pending.interrupts;
        failed.advance(6000);
        check(pending.interrupts == stopped && !pending.released);
        failed.removed(pending);
        check(pending.released);
        World timeout = new World();
        Item missing = new Item();
        timeout.cache.add("a", missing);
        timeout.cache.discard("a");
        timeout.advance(5000);
        check(timeout.cache.isBroken() && timeout.failures == 1 && !missing.released);
        stopped = missing.interrupts;
        timeout.advance(6000);
        check(missing.interrupts == stopped);
        World handoff = new World();
        Item target = new Item(), retained = new Item(), reading = new Item();
        handoff.cache.add("target", target);
        handoff.cache.add("retained", retained);
        handoff.cache.add("reading", reading);
        handoff.cache.event(0, handoff.additions.get(target)[1], "READY", 0);
        handoff.cache.event(0, handoff.additions.get(retained)[1], "READY", 0);
        reading.opened = true;
        List<Item> consumed = new ArrayList<>();
        check(handoff.cache.take("target", consumed::add));
        check(handoff.calls.equals(List.of("interrupt", "detach", "interrupt", "remove")));
        check(reading.interrupted && !reading.released && handoff.cache.size() == 3);
        check(target.interrupts == 0 && retained.interrupts == 0
                && handoff.cache.ready("retained"));
        long[] removal = handoff.removals.get(reading);
        handoff.cache.event(0, removal[1], "READY", 0);
        handoff.cache.event(removal[0] + 1, removal[1], "REMOVED", 0);
        check(!reading.released && consumed.isEmpty());
        handoff.removed(reading);
        handoff.removed(reading);
        long[] detach = handoff.detaches.get(target);
        handoff.cache.event(detach[0], detach[1], "DETACHED", 0);
        handoff.cache.event(detach[0], detach[1], "DETACHED", 0);
        check(consumed.equals(List.of(target)) && handoff.cache.size() == 1
                && handoff.cache.ready("retained") && !target.released);
        World failedHandoff = new World();
        Item selectedAfterFailure = new Item(), failedReading = new Item();
        failedHandoff.cache.add("target", selectedAfterFailure);
        failedHandoff.cache.add("reading", failedReading);
        failedHandoff.throwInterrupt = true;
        failedHandoff.cache.take("target", item -> { throw new AssertionError(); });
        check(failedHandoff.cache.isBroken() && failedHandoff.failures == 1
                && failedHandoff.detaches.isEmpty() && !selectedAfterFailure.released);
        World failedRemoval = new World();
        Item selectedOnFailure = new Item(), cleanup = new Item();
        failedRemoval.cache.add("target", selectedOnFailure);
        failedRemoval.cache.add("cleanup", cleanup);
        failedRemoval.throwRemove = true;
        failedRemoval.cache.take("target", item -> { throw new AssertionError("Revived failed handoff"); });
        check(failedRemoval.cache.isBroken() && !selectedOnFailure.released && !cleanup.released);
        long[] selectedOnFailureDetach = failedRemoval.detaches.get(selectedOnFailure);
        failedRemoval.cache.event(selectedOnFailureDetach[0] + 1, selectedOnFailureDetach[1], "DETACHED", 0);
        check(!selectedOnFailure.released);
        failedRemoval.cache.event(selectedOnFailureDetach[0], selectedOnFailureDetach[1], "DETACHED", 0);
        failedRemoval.cache.event(selectedOnFailureDetach[0], selectedOnFailureDetach[1], "DETACHED", 0);
        check(selectedOnFailure.released && !cleanup.released && failedRemoval.cache.size() == 1);
        System.out.println(
                "PASS late-open cancellation, selected/READY isolation, exact ACK, handoff priority, failure and timeout stop");
    }
}
