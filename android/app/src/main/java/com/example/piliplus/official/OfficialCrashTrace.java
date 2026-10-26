package com.example.piliplus.official;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.List;

/** Selected fields of AOSP debuggerd/proto/tombstone.proto; memory dumps are never exported. */
final class OfficialCrashTrace {
    static final int MAX_BYTES = 2 * 1024 * 1024;

    static String redact(String text) {
        if (text == null) return "";
        return text.replaceAll("(?i)https?://[^\\s\\\"<>]+", "[URL]")
                .replaceAll("(?im)(cookie|authorization|access[_-]?key|access[_-]?token|sessdata|bili_jct|buvid[^\\s:=]*)([\\\"'\\s]*[:=][\\\"'\\s]*)[^\\r\\n]+", "$1=[REDACTED]");
    }

    static String read(InputStream input) throws IOException {
        ByteArrayOutputStream bytes = new ByteArrayOutputStream();
        byte[] buffer = new byte[8192];
        for (int n; (n = input.read(buffer)) != -1;) {
            if (bytes.size() + n > MAX_BYTES) throw new IOException("Trace exceeds size limit");
            bytes.write(buffer, 0, n);
        }
        Reader root = new Reader(bytes.toByteArray());
        long tid = 0;
        String signal = "", abort = "";
        List<byte[]> threads = new ArrayList<>();
        while (root.next()) {
            if (root.field == 6 && root.wire == 0) tid = root.number();
            else if (root.field == 10 && root.wire == 2) signal = signal(root.bytes());
            else if (root.field == 14 && root.wire == 2) abort = root.text();
            else if (root.field == 16 && root.wire == 2 && threads.size() < 512) threads.add(root.bytes());
            else root.skip();
        }
        StringBuilder result = new StringBuilder("signal: ").append(signal)
                .append("\nabort: ").append(abort).append("\ncrashing_tid: ").append(tid).append('\n');
        boolean found = false;
        for (byte[] entry : threads) {
            Reader map = new Reader(entry);
            long key = 0;
            byte[] value = null;
            while (map.next()) {
                if (map.field == 1 && map.wire == 0) key = map.number();
                else if (map.field == 2 && map.wire == 2) value = map.bytes();
                else map.skip();
            }
            if (key != tid || value == null || found) continue;
            found = true;
            Reader thread = new Reader(value);
            int frames = 0;
            while (thread.next()) {
                if (thread.field == 2 && thread.wire == 2) result.append("thread: ").append(thread.text()).append('\n');
                else if (thread.field == 4 && thread.wire == 2 && frames < 128) {
                    result.append('#').append(frames++).append(' ').append(frame(thread.bytes())).append('\n');
                } else thread.skip();
            }
        }
        if (!found) result.append("crashing_thread_unavailable\n");
        return redact(result.toString());
    }

    private static String signal(byte[] bytes) throws IOException {
        Reader r = new Reader(bytes);
        StringBuilder out = new StringBuilder();
        while (r.next()) {
            if ((r.field == 1 || r.field == 3) && r.wire == 0) out.append(r.number()).append(' ');
            else if ((r.field == 2 || r.field == 4) && r.wire == 2) out.append(r.text()).append(' ');
            else r.skip();
        }
        return out.toString();
    }

    private static String frame(byte[] bytes) throws IOException {
        Reader r = new Reader(bytes);
        long pc = 0, offset = 0;
        String name = "", file = "", build = "";
        while (r.next()) {
            if (r.field == 1 && r.wire == 0) pc = r.number();
            else if (r.field == 5 && r.wire == 0) offset = r.number();
            else if (r.field == 4 && r.wire == 2) name = r.text();
            else if (r.field == 6 && r.wire == 2) file = r.text();
            else if (r.field == 8 && r.wire == 2) build = r.text();
            else r.skip();
        }
        return "pc " + Long.toHexString(pc) + " " + file + " (" + name + "+" + offset + ") build_id=" + build;
    }

    private static final class Reader {
        final byte[] data;
        int position, field, wire;
        Reader(byte[] data) { this.data = data; }
        boolean next() throws IOException {
            if (position == data.length) return false;
            long tag = number();
            if (tag <= 0 || tag > 0xffffffffL || (tag >>> 3) == 0) throw new IOException("Invalid proto tag");
            field = (int) (tag >>> 3);
            wire = (int) (tag & 7);
            return true;
        }
        long number() throws IOException {
            long value = 0;
            for (int shift = 0; shift < 64; shift += 7) {
                if (position >= data.length) throw new IOException("Truncated proto integer");
                int b = data[position++] & 255;
                if (shift == 63 && (b & 254) != 0) throw new IOException("Proto integer overflow");
                value |= (long) (b & 127) << shift;
                if ((b & 128) == 0) return value;
            }
            throw new IOException("Invalid proto integer");
        }
        int length() throws IOException {
            long length = number();
            if (length < 0 || length > data.length - position) throw new IOException("Truncated proto field");
            return (int) length;
        }
        byte[] bytes() throws IOException {
            int length = length();
            byte[] value = java.util.Arrays.copyOfRange(data, position, position + length);
            position += length;
            return value;
        }
        String text() throws IOException {
            int length = length();
            String value = new String(data, position, Math.min(length, 2048), StandardCharsets.UTF_8);
            position += length;
            return value;
        }
        void skip() throws IOException {
            int size;
            switch (wire) {
                case 0: number(); return;
                case 1: size = 8; break;
                case 2: size = length(); break;
                case 5: size = 4; break;
                default: throw new IOException("Unsupported proto wire type");
            }
            if (size > data.length - position) throw new IOException("Truncated proto field");
            position += size;
        }
    }
}
