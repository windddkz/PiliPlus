package com.example.piliplus.official;

import java.util.ArrayList;
import java.util.List;

public final class OfficialPreloadCacheTest {
    static final class Fake
            implements OfficialPreloadCache.Backend<String>, OfficialPreloadCache.Scheduler {
        final List<String> calls = new ArrayList<>();
        final List<Runnable> timers = new ArrayList<>();
        long request, task, now, detachRequest;
        int failures;
        public void add(long r, long t, String i) {
            request = r;
            task = t;
            calls.add("add:" + i);
        }
        public void detach(long r, long t, String i) {
            detachRequest = r;
            request = r;
            task = t;
            calls.add("detach:" + i);
        }
        public void interrupt(String i) {
            calls.add("interrupt:" + i);
        }
        public void remove(long r, long t, String i) {
            request = r;
            task = t;
            calls.add("remove:" + i);
        }
        public void release(String i) {
            calls.add("release:" + i);
        }
        public void failed(Exception e) {
            failures++;
        }
        public void after(long ms, Runnable action) {
            timers.add(action);
        }
        OfficialPreloadCache<String> cache() {
            return new OfficialPreloadCache<>(this, this, () -> now);
        }
    }
    static void check(boolean yes) {
        if (!yes)
            throw new AssertionError();
    }
    public static void main(String[] args) throws Exception {
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(f, f, () -> f.now,
                    2, 30000, item -> 100);
            c.add("pending", "pending");
            c.reservePreparation("pending"::equals);
            c.event(f.request + 1, f.task, "ADDED", 0);
            check(!c.preemptPreparation(1, 0) && f.calls.contains("remove:pending"));
        }
        // A lower-ranked recommendation arrived after the next card had only one turn to read.
        for (int contender : List.of(0, 1, 3)) {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(f, f, () -> f.now,
                    2, 30000, item -> 106);
            c.add("checkpoint", "checkpoint");
            c.event(f.request, f.task, "ADDED", 0);
            c.reservePreparation("checkpoint"::equals);
            long turn = f.now + 1000;
            check(c.preemptPreparation(3, turn));
            f.now += 4072;
            turn = f.now + 1000;
            check(!c.preemptPreparation(3, turn));
            check(!f.calls.contains("remove:checkpoint"));
            f.now += 120;
            c.preemptPreparation(contender, turn);
            check(f.calls.contains("remove:checkpoint") == (contender < 2));
            if (contender == 3) {
                f.now += 4000;
                c.preemptPreparation(3, f.now + 1000);
                check(f.calls.contains("remove:checkpoint"));
            }
        }
        for (boolean firstRecommendation : List.of(false, true)) {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(f, f, () -> f.now,
                    2, 30000, item -> 100);
            c.add("neighbor", "neighbor");
            c.reservePreparation("neighbor"::equals);
            c.event(f.request, f.task, "ADDED", 0);
            long turnEnd = f.now + OfficialPreloadCache.RETURN_GRACE_MS;
            check(c.preemptPreparation(1, turnEnd));
            f.now = turnEnd + 5;
            check(!c.preemptPreparation(firstRecommendation ? 0 : 1, turnEnd));
            check(f.calls.contains("remove:neighbor") == firstRecommendation);
            if (!firstRecommendation) {
                f.now += 3000;
                turnEnd = f.now + OfficialPreloadCache.RETURN_GRACE_MS;
                check(!c.preemptPreparation(1, turnEnd));
                check(f.calls.contains("remove:neighbor"));
            }
        }
        for (boolean firstRecommendation : List.of(false, true)) {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(f, f, () -> f.now,
                    2, 30000, item -> 100);
            c.add("sibling", "sibling");
            c.reservePreparation("sibling"::equals);
            c.event(f.request, f.task, "ADDED", 0);
            check(c.preemptPreparation(1, 0));
            f.now += OfficialPreloadCache.RETURN_GRACE_MS - 1;
            check(!c.preemptPreparation(1, 0) && !f.calls.contains("remove:sibling"));
            if (!firstRecommendation) f.now++;
            check(!c.preemptPreparation(firstRecommendation ? 0 : 1, 0) && f.calls.contains("remove:sibling"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(f, f, () -> f.now,
                    2, 30000, item -> 100);
            c.reservePreparation("late"::equals);
            c.add("late", "late");
            check(!c.preemptPreparation(1, 0) && f.calls.contains("remove:late"));
        }
        {
            Fake f = new Fake();
            java.util.Map<String, Integer> ranks = new java.util.HashMap<>();
            ranks.put("selected", 1000); ranks.put("busy", 100); ranks.put("ready", 2000);
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(f, f, () -> f.now, 7, 30000, ranks::get);
            c.add("selected", "selected");
            c.takeReady("selected", item -> {});
            c.add("ready", "ready"); c.event(0, f.task, "READY", 0);
            c.add("busy", "busy"); long task = f.task;
            int count = f.calls.size();
            c.preemptPreparation(100, 0);
            check(f.calls.size() == count);
            c.preemptPreparation(0, 0);
            long removal = f.request;
            check(f.calls.subList(count, f.calls.size()).equals(List.of("interrupt:busy", "remove:busy")));
            check(c.preparing() == 2 && c.ready("ready"));
            c.preemptPreparation(-1, 0);
            c.event(0, task, "READY", 0);
            c.event(removal + 1, task, "REMOVED", 0);
            check(c.preparing() == 2 && f.calls.size() == count + 2);
            c.event(removal, task, "REMOVED", 0);
            check(c.preparing() == 1 && c.size() == 2 && c.ready("ready"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(
                    f, f, () -> f.now, 2, 30000, item -> item.equals("visible") ? 0 : 100);
            c.add("a", "visible");
            c.event(0, f.task, "READY", 0);
            c.add("b", "preparing");
            long task = f.task;
            int calls = f.calls.size();
            c.makeRoom(200);
            c.makeRoom(100);
            check(f.calls.size() == calls && c.preparing() == 1);
            c.event(0, task, "READY", 0);
            c.makeRoom(0);
            check(f.calls.contains("remove:preparing") && !f.calls.contains("remove:visible"));
            c.event(f.request, task, "REMOVED", 0);
            check(c.size() == 1);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(
                    f, f, () -> f.now, 1, 30000, item -> item.equals("new-visible") ? 0 : 100);
            c.add("old", "old-page");
            long task = f.task;
            check(!c.add("new", "new-visible"));
            check(f.calls.contains("remove:old-page") && c.size() == 1);
            long removal = f.request;
            c.event(removal + 1, task, "REMOVED", 0);
            check(c.size() == 1);
            c.event(removal, task, "REMOVED", 0);
            check(c.add("new", "new-visible") && c.size() == 1);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            check(c.add("a", "item-a"));
            long add = f.request, task = f.task;
            c.event(add, task, "READY", -22);
            check(!c.isBroken() && c.peek("a").equals("item-a"));
            c.event(0, task + 100, "READY", -22);
            check(!c.isBroken() && c.peek("a").equals("item-a"));
            c.event(add, task, "ADDED", 0);
            check(c.peek("a").equals("item-a"));
            c.event(0, task, "READY", 0);
            check(c.peek("a").equals("item-a"));
            check(c.take("a", consumed::add));
            long detach = f.request;
            c.event(0, task, "READY", 0);
            check(c.peek("a") == null);
            check(consumed.isEmpty());
            check(!c.take("a", consumed::add));
            c.event(add, task, "DETACHED", 0);
            check(consumed.isEmpty());
            c.event(detach, task, "DETACHED", 0);
            check(consumed.equals(List.of("item-a")));
            c.event(detach, task, "DETACHED", 0);
            check(consumed.size() == 1 && c.size() == 0);
            check(!f.calls.contains("release:item-a"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "item-a");
            long add = f.request, task = f.task;
            c.discard("a");
            check(!c.take("a", i -> { throw new AssertionError("Removing item transferred"); }));
            long remove = f.request;
            check(f.calls.equals(List.of("add:item-a", "interrupt:item-a", "remove:item-a")));
            c.event(0, task, "READY", 0);
            check(c.peek("a") == null && c.size() == 1);
            c.event(remove, task, "REMOVED", 0);
            check(c.size() == 0 && f.calls.get(3).equals("release:item-a"));
            c.event(remove, task, "REMOVED", 0);
            check(f.calls.size() == 4);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            for (int i = 0; i < 3; i++) {
                c.add("k" + i, "v" + i);
                c.event(0, f.task, "READY", 0);
            }
            check(!c.add("next", "extra"));
            check(c.size() == 3);
            check(!f.calls.contains("add:extra") && f.calls.contains("release:extra"));
            check(!f.calls.contains("release:v0"));
            c.event(f.request, f.task, "REMOVED", 0);
            check(c.size() == 2);
            check(c.add("next", "next-item"));
            check(c.size() == 3);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            long add = f.request, task = f.task;
            c.event(0, task, "READY", 0);
            f.now = 30000;
            check(c.peek("a") == null);
            f.timers.get(0).run();
            check(!f.calls.contains("release:a"));
            f.timers.get(1).run();
            check(c.isBroken() && f.failures == 1);
            check(!c.add("b", "b") && f.calls.contains("release:b"));
            c.event(f.request, task, "REMOVED", 0);
            check(c.size() == 0 && f.calls.contains("release:a"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            c.event(f.request, f.task, "ADDED", -22);
            check(c.isBroken() && !f.calls.contains("release:a"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            long ar = f.request, at = f.task;
            c.event(0, at, "READY", 0);
            c.add("b", "b");
            long br = f.request, bt = f.task;
            c.event(0, bt, "READY", 0);
            c.discardExcept("a");
            long remove = f.request;
            check(c.peek("a").equals("a") && c.peek("b") == null && c.size() == 2);
            check(f.calls.contains("interrupt:b") && !f.calls.contains("interrupt:a")
                    && !f.calls.contains("release:b"));
            c.event(remove, bt, "REMOVED", 0);
            check(c.size() == 1);
            c.discardExcept(null);
            check(c.peek("a") == null && c.size() == 1);
            c.event(f.request, at, "REMOVED", 0);
            check(c.size() == 0);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("pending", "item");
            long add = f.request, task = f.task;
            check(c.peek("pending").equals("item"));
            check(c.take("pending", consumed::add));
            long detach = f.request;
            check(c.peek("pending") == null && consumed.isEmpty());
            c.event(add, task, "ADDED", 0);
            c.event(0, task, "READY", 0);
            check(consumed.isEmpty());
            c.event(add, task, "DETACHED", 0);
            check(consumed.isEmpty());
            c.event(detach, task, "DETACHED", 0);
            check(consumed.equals(List.of("item")));
            c.event(0, task, "READY", 0);
            c.event(detach, task, "DETACHED", 0);
            check(consumed.size() == 1 && c.size() == 0 && !f.calls.contains("release:item"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("pending", "item");
            check(c.take("pending", consumed::add));
            f.timers.get(1).run();
            check(c.isBroken() && f.failures == 1 && consumed.isEmpty());
            check(!f.calls.contains("release:item") && c.peek("pending") == null);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("a", "a");
            long add = f.request, task = f.task;
            check(c.takeReady("a", consumed::add));
            check(c.peek("a") == null);
            check(!c.takeReady("a", consumed::add) && !c.take("a", consumed::add));
            check(!f.calls.contains("detach:a"));
            c.event(add, task, "READY", 0);
            check(!f.calls.contains("detach:a"));
            c.event(0, task, "READY", 0);
            long detach = f.request;
            check(f.calls.contains("detach:a") && consumed.isEmpty());
            c.event(add, task, "DETACHED", 0);
            check(consumed.isEmpty());
            c.event(detach, task, "DETACHED", 0);
            check(consumed.equals(List.of("a")));
            for (Runnable timer : f.timers)
                timer.run();
            check(!c.isBroken());
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("a", "a");
            long task = f.task;
            c.event(0, task, "READY", 0);
            check(c.takeReady("a", consumed::add));
            check(f.calls.contains("detach:a"));
            c.event(f.request, task, "DETACHED", 0);
            check(consumed.equals(List.of("a")));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("a", "a");
            long task = f.task;
            check(c.takeReady("a", consumed::add));
            c.discardExcept(null);
            long remove = f.request;
            c.event(0, task, "READY", 0);
            check(!f.calls.contains("detach:a") && !f.calls.contains("release:a"));
            c.event(remove, task, "REMOVED", 0);
            check(f.calls.contains("release:a") && consumed.isEmpty());
            for (Runnable timer : f.timers)
                timer.run();
            check(!c.isBroken());
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            long task = f.task;
            check(c.takeReady("a", i -> { throw new AssertionError(); }));
            f.now = 30000;
            f.timers.get(0).run();
            check(!f.calls.contains("remove:a"));
            f.timers.get(1).run();
            check(c.isBroken() && f.failures == 1 && f.calls.contains("interrupt:a"));
            check(!f.calls.contains("release:a"));
            c.event(f.request, task, "REMOVED", 0);
            check(f.calls.contains("release:a"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            long task = f.task;
            check(c.takeReady("a", i -> { throw new AssertionError(); }));
            c.event(0, task, "READY", -22);
            check(c.isBroken() && f.failures == 1 && !f.calls.contains("release:a"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            long task = f.task;
            c.event(0, task, "READY", 0);
            f.now = 20000;
            check(c.retain("a"));
            check(f.timers.size() == 1);
            f.now = 30000;
            f.timers.get(0).run();
            check(f.timers.size() == 2);
            check(c.peek("a").equals("a") && !f.calls.contains("remove:a"));
            f.now = 50000;
            check(!c.retain("a"));
            f.timers.get(1).run();
            check(f.calls.contains("remove:a") && !f.calls.contains("release:a"));
            c.event(f.request, task, "REMOVED", 0);
            check(f.calls.contains("release:a"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            long task = f.task;
            f.now = 10000;
            check(c.retain("a"));
            check(c.takeReady("a", i -> {}));
            check(!c.retain("a"));
            c.event(0, task, "READY", 0);
            check(!c.retain("a"));
            c.event(f.request, task, "DETACHED", 0);
            check(!c.retain("a"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "old");
            c.discard("a");
            long removal = f.request, old = f.task;
            c.add("a", "new");
            f.now = 20000;
            check(c.retain("a"));
            c.event(removal, old, "REMOVED", 0);
            f.now = 30000;
            check(c.peek("a").equals("new"));
            check(f.calls.contains("release:old") && !f.calls.contains("release:new"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            f.now = 1;
            c.add("b", "b");
            f.now = 2;
            c.add("c", "c");
            f.now = 3;
            check(c.retain("a"));
            c.makeRoom(-1);
            long removal = f.request, task = f.task;
            check(f.calls.contains("remove:b") && !f.calls.contains("remove:a") && c.size() == 3);
            c.makeRoom(0);
            check(!f.calls.contains("remove:c"));
            c.event(removal + 99, task, "REMOVED", 0);
            check(c.size() == 3);
            c.event(removal, task, "REMOVED", 0);
            check(c.size() == 2 && f.calls.contains("release:b"));
            check(c.add("d", "d") && c.size() == 3);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            check(c.takeReady("a", i -> {}));
            c.add("b", "b");
            long bt = f.task;
            check(c.take("b", i -> {}));
            c.add("c", "c");
            c.makeRoom(-1);
            check(f.calls.contains("remove:c") && !f.calls.contains("interrupt:a")
                    && !f.calls.contains("interrupt:b"));
            c.event(f.request, f.task, "REMOVED", 0);
            int calls = f.calls.size();
            c.makeRoom(0);
            check(f.calls.size() == calls && c.size() == 2);
            c.event(0, bt, "READY", 0);
            check(c.size() == 2);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a", "a");
            c.event(f.request, f.task, "ADDED", -22);
            int calls = f.calls.size();
            c.makeRoom(0);
            check(f.calls.size() == calls && c.isBroken());
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("a", "old");
            c.discard("a");
            long removal = f.request, old = f.task;
            c.add("a", "new");
            long task = f.task;
            check(c.takeReady("a", consumed::add));
            c.event(0, task, "READY", 0);
            long detach = f.request;
            c.event(removal, old, "REMOVED", 0);
            check(consumed.isEmpty());
            c.event(detach, task, "DETACHED", 0);
            check(consumed.equals(List.of("new")) && c.size() == 0);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("a", "same-item");
            long old = f.task;
            check(c.take("a", consumed::add));
            long detached = f.request;
            c.event(detached, old, "DETACHED", 0);
            check(consumed.equals(List.of("same-item")) && c.size() == 0);
            consumed.clear();
            check(c.add("a", "same-item"));
            long retry = f.task;
            check(c.takeReady("a", consumed::add));
            int calls = f.calls.size();
            c.event(0, old, "READY", 0);
            c.event(detached, old, "DETACHED", 0);
            check(f.calls.size() == calls && consumed.isEmpty() && c.size() == 1);
            c.event(0, retry, "READY", 0);
            c.event(f.request, retry, "DETACHED", 0);
            check(consumed.equals(List.of("same-item")) && c.size() == 0);
            check(!f.calls.contains("release:same-item"));
            for (Runnable timer : f.timers)
                timer.run();
            check(!c.isBroken());
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            List<String> consumed = new ArrayList<>();
            c.add("a", "same-item");
            long old = f.task;
            check(c.take("a", consumed::add));
            c.event(f.request, old, "DETACHED", 0);
            consumed.clear();
            check(c.add("a", "same-item"));
            long retry = f.task;
            check(c.takeReady("a", consumed::add));
            c.discardExcept(null);
            long removal = f.request;
            c.event(0, old, "READY", 0);
            c.event(0, retry, "READY", 0);
            check(consumed.isEmpty());
            c.event(removal, retry, "REMOVED", 0);
            check(c.size() == 0);
            check(f.calls.stream().filter("release:same-item" ::equals).count() == 1);
            for (Runnable timer : f.timers)
                timer.run();
            check(!c.isBroken());
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c =
                    new OfficialPreloadCache<>(f, f, () -> f.now, 20, 1200000);
            for (int i = 0; i < 20; i++)
                check(c.add("k" + i, "item" + i));
            check(c.size() == 20 && c.preparing() == 20);
            long last = f.task;
            c.event(0, last, "READY", 0);
            check(c.preparing() == 19 && c.ready("k19") && c.ready(last).equals("item19"));
            check(!c.add("overflow", "overflow"));
            check(f.task == last && f.calls.contains("remove:item19"));
            check(f.calls.contains("release:overflow") && c.size() == 20);
            check(c.ready(last) == null && !c.ready("k19"));
            c.event(f.request, last, "REMOVED", 0);
            check(c.size() == 19 && !c.isBroken());
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c =
                    new OfficialPreloadCache<>(f, f, () -> f.now, 20, 1200000);
            check(c.add("a", "item"));
            long task = f.task;
            c.event(0, task, "READY", 0);
            f.now = 60000;
            f.timers.get(0).run();
            check(c.ready("a") && !f.calls.contains("remove:item"));
            f.now = 1200000;
            f.timers.get(f.timers.size() - 1).run();
            check(!c.ready("a") && f.calls.contains("remove:item"));
            c.event(f.request, task, "REMOVED", 0);
            check(c.size() == 0 && !c.isBroken());
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c =
                    new OfficialPreloadCache<>(f, f, () -> f.now, 20, 1200000);
            check(c.add("a", "item"));
            long task = f.task;
            c.event(0, task, "READY", 0);
            c.discardExcept(null);
            long removal = f.request;
            c.event(0, task, "READY", 0);
            check(!c.ready("a") && c.ready(task) == null && c.preparing() == 0);
            c.event(removal, task, "REMOVED", 0);
            check(c.size() == 0 && f.calls.stream().filter("release:item" ::equals).count() == 1);
        }
        {
            Fake f = new Fake();
            java.util.Map<String, Integer> priority = new java.util.HashMap<>();
            priority.put("visible", 0);
            priority.put("distant", 200);
            OfficialPreloadCache<String> c = new OfficialPreloadCache<>(
                    f, f, () -> f.now, 2, 30000, item -> priority.getOrDefault(item, 999));
            c.add("a", "visible");
            c.event(0, f.task, "READY", 0);
            f.now++;
            c.add("b", "distant");
            c.event(0, f.task, "READY", 0);
            c.makeRoom(0);
            check(f.calls.contains("remove:distant") && !f.calls.contains("remove:visible"));
            c.event(f.request, f.task, "REMOVED", 0);
            c.add("c", "new-page");
            c.event(0, f.task, "READY", 0);
            priority.clear();
            priority.put("new-page", 0);
            c.makeRoom(0);
            check(f.calls.contains("remove:visible") && !f.calls.contains("remove:new-page"));
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c =
                    new OfficialPreloadCache<>(f, f, () -> f.now, OfficialPreloadCache.MAX_ENTRIES);
            check(OfficialPreloadCache.MAX_ENTRIES == 30);
            for (int n = 0; n < 30; n++) {
                check(c.add("k" + n, "v" + n));
                c.event(0, f.task, "READY", 0);
            }
            check(!c.add("overflow", "extra") && c.size() == 30);
            c.event(f.request + 1, f.task, "REMOVED", 0);
            check(c.size() == 30);
            c.event(f.request, f.task, "REMOVED", 0);
            check(c.size() == 29 && c.add("overflow", "extra") && c.size() == 30);
        }
        {
            Fake f = new Fake();
            OfficialPreloadCache<String> c = f.cache();
            c.add("a-10s", "media-a");
            long task = f.task;
            c.event(0, task, "READY", 0);
            c.add("b-0s", "media-b");
            check(c.discardMatching("media-a" ::equals));
            long remove = f.request;
            check(c.discardMatching("media-a" ::equals) && f.request == remove);
            check(c.peek("b-0s").equals("media-b"));
            check(!f.calls.contains("release:media-a"));
            c.event(remove + 1, task, "REMOVED", 0);
            check(c.discardMatching("media-a" ::equals));
            c.event(remove, task, "REMOVED", 0);
            check(!c.discardMatching("media-a" ::equals));
            check(f.calls.stream().filter("release:media-a" ::equals).count() == 1);
            c.add("a-30s", "media-a");
            task = f.task;
            List<String> consumed = new ArrayList<>();
            check(c.take("a-30s", consumed::add));
            long detach = f.detachRequest;
            check(c.discardMatching("media-a" ::equals) && f.detachRequest == detach);
            c.event(detach, task, "DETACHED", 0);
            check(consumed.equals(List.of("media-a")));
            check(!c.discardMatching("media-a" ::equals));
        }
        System.out.println(
                "30 ownership, priority admission, position replacement and thirty-slot scenarios passed");
    }
}
