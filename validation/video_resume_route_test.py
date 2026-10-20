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
import 'source_type.dart' as video;
enum VideoType { ugc, pgc, pugv }
enum Transition { noTransition, fade }
class GlobalKey {}
class Dimension { final int width,height; Dimension({required this.width,required this.height}); bool get isVertical=>height>width; }
class Pref {static Transition pageTransition=Transition.noTransition;}
class VideoEntrySnapshot {static dynamic capture(GlobalKey? key)=>null;}
class VideoHttp {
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
 static Future<T>? toDupNamed<T>(String route,{required Map arguments,required bool off}) {last=arguments;return null;}
// PRODUCTION_METHOD
}
void check(bool condition,String label){if(!condition)throw StateError(label);}
void main() {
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
 print('production video resume route checks passed');
}
'''.replace('// PRODUCTION_METHOD', method)
with tempfile.TemporaryDirectory(prefix='pili-resume-route-') as temporary:
    p = Path(temporary)
    (p / 'source_type.dart').write_text('enum SourceType { file, network }\n')
    (p / 'check.dart').write_text(fixture)
    subprocess.run(['dart', str(p / 'check.dart')], check=True)
