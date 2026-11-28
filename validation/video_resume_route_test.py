"""Exercise the production route argument builder with a controlled viewing record."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[1]
source = (root / 'lib/utils/page_utils.dart').read_text()
start = source.index('  static Future<void>? toVideoPage(')
end = source.index('  static final _pgcRegex', start)
method = source[start:end]
fixture = r'''
import 'dart:async';
import 'preload_queue.dart';
import 'source_type.dart' as video;
enum VideoType { ugc, pgc, pugv }
enum Transition { noTransition, fade }
class GlobalKey {}
class Dimension { final int width,height; Dimension({required this.width,required this.height}); bool get isVertical=>height>width; }
class Pref {static Transition pageTransition=Transition.noTransition;}
class VideoEntrySnapshot {static dynamic capture(GlobalKey? key)=>null;}
class Accounts { static final video=Object(); }
class Get { static String currentRoute='/'; }
class OfficialPlayer { static void prepareListEntry(String id) {} }
class VideoHttp {
 static bool prefetchEnabled=true;
 static List<PreloadCandidate> offered=[];
 static final preloadQueue=PreloadQueue(load:(_,_) async=>'ready', enable:(_,items,_) async {offered=items;});
 static ({int cid,int position})? played;
 static ({int width,int height})? size;
 static ({int cid,int position})? recentVideoPlayback(String bvid)=>played;
 static ({int width,int height})? cachedVideoDimensions(String bvid,int cid)=>size;
}
class IdUtils {static String av2bv(int aid)=>'BV';static int bv2av(String bvid)=>1;}
class Utils {static String makeHeroTag(int cid)=>'$cid';}
class PageUtils {
 static const rootRpIdKey='root',secondRpIdKey='second';
 static Map? last;
 static Completer<void>? pushed;
 static Future<T>? toDupNamed<T>(String route,{required Map arguments,required bool off}) {last=arguments;return pushed?.future.then<T>((_) => null as T);}
// PRODUCTION_METHOD
}
void check(bool condition,String label){if(!condition)throw StateError(label);}
Future<void> main() async {
 VideoHttp.played=(cid:2,position:240000);
 PageUtils.toVideoPage(bvid:'BV',cid:1,progress:9000,dimension:Dimension(width:100,height:200));
 check(PageUtils.last!['cid']==2&&PageUtils.last!['progress']==240000&&PageUtils.last!['heroTag']=='2','default card and stale history use latest part and matching progress');
 check(PageUtils.last!['isVertical']==false,'different part discards old dimensions');
 VideoHttp.size=(width:1080,height:1920);
 PageUtils.toVideoPage(bvid:'BV',cid:1);
 check(PageUtils.last!['isVertical']==true,'new part uses cached dimensions');
 PageUtils.toVideoPage(bvid:'BV',cid:1,progress:12000,resumeLatestPart:false);
 check(PageUtils.last!['cid']==1&&PageUtils.last!['progress']==12000,'explicit part and time survive');
 PageUtils.toVideoPage(bvid:'BV',cid:1,resumeLatestPart:false);
 check(PageUtils.last!['cid']==1&&!PageUtils.last!.containsKey('progress'),'explicit part without time survives');
 PageUtils.toVideoPage(bvid:'BV',cid:1,extraArguments:{'sourceType':video.SourceType.file});
 check(PageUtils.last!['cid']==1,'local downloads keep selected file');
 for(final type in [VideoType.pgc,VideoType.pugv]) {
  PageUtils.toVideoPage(bvid:'BV',cid:1,videoType:type);
  check(PageUtils.last!['cid']==1,'episode entry keeps identity');
 }
 PageUtils.toVideoPage(bvid:'BV',cid:1,epId:99);
 check(PageUtils.last!['cid']==1,'UGC transport of PGC keeps episode');
 VideoHttp.played=null;
 PageUtils.toVideoPage(bvid:'BV',cid:1,progress:9000);
 check(PageUtils.last!['cid']==1&&PageUtils.last!['progress']==9000,'no local record preserves caller history');
 VideoHttp.played=(cid:2,position:0);
 PageUtils.toVideoPage(bvid:'BV',cid:1,progress:9000);
 check(PageUtils.last!['cid']==2&&PageUtils.last!['progress']==0,'completed part starts at zero');
 VideoHttp.played=null;
 final home=Object(), detail=Object();
 final clicked=(bvid:'BV',cid:1), neighbor=(bvid:'another',cid:2), recommendation=(bvid:'detail',cid:3);
 final queue=VideoHttp.preloadQueue;
 Future<void> settle()=>Future.delayed(Duration.zero);
 Future<void> showHome() async { queue.refill(home,[clicked,neighbor]);await settle(); }
 Future<void> showDetail() async {
   queue.refill(detail,[recommendation],listEntry:('1','BV',Accounts.video));await settle();
 }
 await showHome();
 PageUtils.toVideoPage(bvid:'BV',cid:1);
 await showDetail();check(!VideoHttp.offered.contains(neighbor),'declined navigation forgets neighbor');
 await showHome();PageUtils.pushed=Completer<void>();
 final route=PageUtils.toVideoPage(bvid:'BV',cid:1);
 await showDetail();check(VideoHttp.offered.contains(neighbor),'destination receives previous adjacent card');
 PageUtils.pushed!.complete();await route;
 await showDetail();check(!VideoHttp.offered.contains(neighbor),'completed route forgets neighbor');
 print('production video resume route checks passed');
}
'''.replace('// PRODUCTION_METHOD', method)
with tempfile.TemporaryDirectory(prefix='pili-resume-route-') as temporary:
    p = Path(temporary)
    (p / 'preload_queue.dart').write_bytes((root / 'lib/http/preload_queue.dart').read_bytes())
    (p / 'source_type.dart').write_text('enum SourceType { file, network }\n')
    (p / 'check.dart').write_text(fixture)
    subprocess.run(['dart', str(p / 'check.dart')], check=True)
