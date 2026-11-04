"""Exercise the production deferred seek against source changes and zero duration."""
from pathlib import Path
import subprocess,tempfile
root=Path(__file__).resolve().parents[1]
s=(root/'lib/plugin/pl_player/controller.dart').read_text()
def method(start,end):return s[s.index(start):s.index(end,s.index(start))]
methods=method('  void _cancelSubForSeek()', '  Future<void> seek(')+method('  Future<void> seekTo(', '  /// 设置倍速')
fixture=r'''
import 'dart:async';
class Observable {
  int value=0;
  final controller=StreamController<int>.broadcast(sync:true);
  StreamSubscription<int> listen(void Function(int) callback)=>controller.stream.listen(callback);
  void emit(int next) { value=next; controller.add(next); }
}
class Controller {
  int _playerCount=1,_sourceRevision=1,_heartDuration=0;
  StreamSubscription? _subForSeek;
  final duration=Observable();
  final calls=<Duration>[];
  bool _currentSource(int revision)=>_playerCount>0 && revision==_sourceRevision;
  Future<void> seek(Duration position,{bool isSeek=false}) async { calls.add(position); }
  // METHODS
}
void check(bool pass,String message) {if(!pass)throw StateError(message);}
Future<void> main() async {
  var c=Controller();
  await c.seekTo(const Duration(seconds:10));
  c._sourceRevision++;
  c.duration.emit(120);
  check(c.calls.isEmpty,'Deferred seek for old part jumped the new part');
  c=Controller();
  await c.seekTo(const Duration(seconds:10));
  c.duration.emit(0);
  check(c.calls.isEmpty,'Zero duration triggered seek before preparation');
  c.duration.emit(120);
  check(c.calls.single.inSeconds==10,'Valid duration lost requested seek');
  c.duration.emit(130);
  check(c.calls.length==1,'Deferred seek executed more than once');
  c=Controller();
  await c.seekTo(const Duration(seconds:10));
  c.duration.value=120;
  await c.seekTo(const Duration(seconds:20));
  c.duration.emit(121);
  check(c.calls.length==1 && c.calls.single.inSeconds==20,'Old pending seek overwrote immediate seek');
  c=Controller();
  await c.seekTo(const Duration(seconds:10));
  await c.seekTo(const Duration(seconds:-5));
  c.duration.emit(120);
  check(c.calls.length==1 && c.calls.single==Duration.zero,'Pending replacement/clamp failed');
  c=Controller();
  await c.seekTo(const Duration(seconds:10));
  c._playerCount=0;
  c.duration.emit(120);
  check(c.calls.isEmpty,'Disposed player accepted deferred seek');
  print('Deferred seek generation, zero duration, replacement and disposal passed');
}
'''
with tempfile.TemporaryDirectory(prefix='pili-deferred-seek-') as d:
 p=Path(d)/'test.dart';p.write_text(fixture.replace('  // METHODS',methods));subprocess.run(['dart',str(p)],check=True)
