"""Exercise the production tombstone reader with bounded protobuf fixtures."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]

def varint(value):
    out = bytearray()
    while value > 127:
        out.append((value & 127) | 128)
        value >>= 7
    out.append(value)
    return bytes(out)

def field(number, value):
    if isinstance(value, int):
        return varint(number << 3) + varint(value)
    if isinstance(value, str):
        value = value.encode()
    return varint(number << 3 | 2) + varint(len(value)) + value

frame = field(1, 0x123abc) + field(4, "ijk_play") + field(5, 12) + field(6, "libijk.so") + field(8, "abcdef")
thread = field(1, 42) + field(2, "videoRenderLooper") + field(4, frame) + field(5, "SECRET_MEMORY")
entry = field(1, 42) + field(2, thread)
trace = field(16, entry) + field(6, 42) + field(10, field(1, 6) + field(2, "SIGABRT"))
trace += field(14, 'failed https://cdn.invalid/file?secret=URL_SECRET\nAuthorization: Bearer HEADER_SECRET')
trace += field(18, "SECRET_LOG_BUFFER") + field(999, "SECRET_OEM_FIELD")

fixture = r'''
package com.example.piliplus.official;
import java.nio.file.*;
import java.io.*;
public class CrashTraceTest {
 static void check(boolean value, String why) { if (!value) throw new AssertionError(why); }
 public static void main(String[] args) throws Exception {
  byte[] input=Files.readAllBytes(Path.of(args[0]));
  String out=OfficialCrashTrace.read(new ByteArrayInputStream(input));
  check(out.contains("SIGABRT") && out.contains("123abc") && out.contains("ijk_play+12")
      && out.contains("libijk.so") && out.contains("abcdef") && out.contains("videoRenderLooper"), "Lost crash frames");
  check(!out.contains("SECRET") && !out.contains("https://"), "Exported private data");
  check(out.contains("[URL]") && out.contains("[REDACTED]"), "Redaction missing");
  for (String key : new String[]{"Cookie", "SESSDATA", "access_key", "access-token", "bili_jct", "buvid3"})
   check(!OfficialCrashTrace.redact(key+"=credential").contains("credential"), "Key leaked: "+key);
  for (byte[] bad : new byte[][]{new byte[]{0},new byte[]{10,127},new byte[]{8,(byte)128},
      new byte[]{15},new byte[]{9,1},new byte[]{8,(byte)255,(byte)255,(byte)255,(byte)255,(byte)255,(byte)255,(byte)255,(byte)255,(byte)255,127},
      java.util.Arrays.copyOf(input,input.length-1),new byte[OfficialCrashTrace.MAX_BYTES+1]}) {
   boolean rejected=false;
   try {OfficialCrashTrace.read(new ByteArrayInputStream(bad));} catch(IOException expected) {rejected=true;}
   check(rejected,"Accepted malformed/oversized trace");
  }
  check(OfficialCrashTrace.read(new ByteArrayInputStream(new byte[]{})).contains("unavailable"), "Missing data fabricated");
  System.out.println("Crash trace: stack fields, out-of-order map, unknown/memory exclusion, redaction, malformed and size limits passed");
 }
}
'''

with tempfile.TemporaryDirectory(prefix="official-crash-trace-") as directory:
    p = Path(directory)
    (p / "trace.pb").write_bytes(trace)
    (p / "CrashTraceTest.java").write_text(fixture)
    subprocess.run(["javac", "-d", directory,
        str(root / "android/app/src/main/java/com/example/piliplus/official/OfficialCrashTrace.java"),
        str(p / "CrashTraceTest.java")], check=True)
    subprocess.run(["java", "-ea", "-cp", directory,
        "com.example.piliplus.official.CrashTraceTest", str(p / "trace.pb")], check=True)
