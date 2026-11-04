"""Run the production Java ladder against the official default window ranges."""
from pathlib import Path
import subprocess, tempfile
root = Path(__file__).resolve().parents[1]
java = root / 'android/app/src/main/java/com/example/piliplus/official'
fixture = r'''
package com.example.piliplus.official;
import java.util.*;
public class WindowQualityRangeTest {
  static OfficialStream track(int qn) {
    String url = "https://example.invalid/" + qn;
    return new OfficialStream(url, url, qn, qn * 10000, List.of(), "hev1.1.6.L120.90");
  }
  static OfficialVideoTracks policy(int cap, int... ids) {
    List<OfficialStream> tracks = new ArrayList<>();
    for (int id : ids) tracks.add(track(id));
    return new OfficialVideoTracks(tracks.get(0), tracks, true, cap);
  }
  static void check(boolean ok) { if (!ok) throw new AssertionError(); }
  static void range(int cap, int low, int high, int... ids) {
    OfficialVideoTracks p = policy(cap, ids);
    check(p.rangeMin() == low && p.rangeMax() == high);
  }
  public static void main(String[] args) {
    range(32, 32, 32, 120, 116, 80, 64, 32, 16);
    range(64, 32, 64, 120, 116, 80, 64, 32, 16);
    range(80, 32, 80, 120, 116, 80, 64, 32, 16);
    range(116, 32, 116, 120, 116, 80, 64, 32, 16);
    range(64, 32, 32, 120, 80, 32, 16);
    range(64, 80, 80, 120, 80);
    range(64, 16, 16, 16);
    // Disabling window adaptation preserves the existing automatic range.
    range(0, 16, 120, 120, 80, 16);
    // HDR/Dolby families keep their authorized family and original selection.
    for (int special : new int[] {125, 126, 129}) range(64, special, special, special);
    OfficialVideoTracks p = policy(64, 120, 116, 80, 64, 32);
    check(p.growWindowRange(32) == p);
    OfficialVideoTracks grown = p.growWindowRange(116);
    check(grown.rangeMin() == 32 && grown.rangeMax() == 116);
    check(grown.origin == p.origin && grown.automatic && grown.tracks.equals(p.tracks));
    check(grown.growWindowRange(64) == grown);
    check(policy(0, 80, 64).growWindowRange(116).windowMaxQuality == 0);
    for (int invalid : new int[] {-1, 16, 33, 120, 999}) {
      boolean rejected = false;
      try { policy(invalid, 80, 64, 32); } catch (IllegalArgumentException e) { rejected = true; }
      check(rejected);
    }
    System.out.println("Window range, sparse ladder, special families and monotonic growth passed");
  }
}
'''
with tempfile.TemporaryDirectory(prefix='pili-window-quality-') as temp:
    p = Path(temp)
    source = p / 'WindowQualityRangeTest.java'
    source.write_text(fixture)
    subprocess.run(['javac', '-d', temp, str(java/'OfficialStream.java'),
                    str(java/'OfficialVideoTracks.java'), str(source)], check=True)
    subprocess.run(['java', '-ea', '-cp', temp,
                    'com.example.piliplus.official.WindowQualityRangeTest'], check=True)
