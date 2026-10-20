import 'package:PiliPlus/grpc/bilibili/app/archive/v1.pb.dart' as archive;
import 'package:PiliPlus/grpc/bilibili/app/interfaces/v1.pb.dart' show Arc;
import 'package:PiliPlus/models_new/later/list.dart';
import 'package:PiliPlus/models_new/space/space_archive/item.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/media.dart';
import 'package:PiliPlus/models_new/fav/fav_detail/ugc.dart';
import 'package:PiliPlus/models_new/history/history.dart';
import 'package:PiliPlus/models_new/history/list.dart';
import 'package:PiliPlus/pages/rcmd/preload_candidates.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fixnum/fixnum.dart';

void main() {
  test('member search preloads exactly the ordinary video click target', () {
    final item = Arc(
      archive: archive.Arc(aid: Int64(170001), firstCid: Int64(123)),
    );
    expect(
      memberSearchPreloadCandidate(item),
      (bvid: 'BV17x411w7KC', cid: 123),
    );
    item.isPugv = true;
    expect(memberSearchPreloadCandidate(item), isNull);
    item.isPugv = false;
    // The card uses protobuf field presence, including an explicitly empty URL.
    for (final url in ['', 'https://www.bilibili.com/bangumi/play/ep1']) {
      item.archive.redirectUrl = url;
      expect(memberSearchPreloadCandidate(item), isNull);
    }
    item.archive.clearRedirectUrl();
    item.archive.firstCid = Int64.ZERO;
    expect(memberSearchPreloadCandidate(item), isNull);
    item.archive.firstCid = Int64(456);
    item.archive.aid = Int64.ZERO;
    expect(memberSearchPreloadCandidate(item), isNull);
    expect(memberSearchPreloadCandidate(Arc()), isNull);
  });
  test(
    'member videos use the click target and exclude other business types',
    () {
      final item = SpaceArchiveItem.fromJson({
        'title': 'test',
        'goto': 'av',
        'bvid': 'BV-test',
        'first_cid': 123,
      });
      expect(memberPreloadCandidate(item), (bvid: 'BV-test', cid: 123));
      item.goto = 'bangumi';
      expect(memberPreloadCandidate(item), isNull);
      item
        ..goto = 'av'
        ..isPgc = true;
      expect(memberPreloadCandidate(item), isNull);
      item
        ..isPgc = false
        ..isPugv = true;
      expect(memberPreloadCandidate(item), isNull);
      item
        ..isPugv = false
        ..cid = 0;
      expect(memberPreloadCandidate(item), isNull);
      item
        ..cid = 123
        ..bvid = null
        ..param = '170001';
      expect(memberPreloadCandidate(item), (bvid: 'BV17x411w7KC', cid: 123));
      item.param = 'invalid';
      expect(memberPreloadCandidate(item), isNull);
    },
  );
  test(
    'watch later validates media and converts resume seconds to milliseconds',
    () {
      final item = LaterItemModel(
        bvid: 'BV-test',
        cid: 456,
        progress: 90,
        duration: 180,
      );
      expect(laterPreloadCandidate(item), (bvid: 'BV-test', cid: 456));
      expect(laterPreloadPosition(item), 90000);
      for (final progress in [-1, 0, 180, 190]) {
        item.progress = progress;
        expect(laterPreloadPosition(item), 0);
      }
      for (final progress in [null, -2]) {
        item.progress = progress;
        expect(laterPreloadPosition(item), isNull);
      }
      item.isPgc = true;
      expect(laterPreloadCandidate(item), isNull);
      item
        ..isPgc = false
        ..isPugv = true;
      expect(laterPreloadCandidate(item), isNull);
      item
        ..isPugv = false
        ..cid = null;
      expect(laterPreloadCandidate(item), isNull);
      item
        ..cid = 456
        ..bvid = '';
      expect(laterPreloadCandidate(item), isNull);
    },
  );

  test(
    'history includes the actual part and filters non-video/unknown parts',
    () {
      final item = HistoryItemModel(
        history: History(bvid: 'BV-test', cid: 123, business: 'archive'),
        progress: 120,
      );
      expect(historyPreloadCandidate(item), (bvid: 'BV-test', cid: 123));
      expect(item.playbackProgress, 120000);
      item.progress = -1;
      expect(item.playbackProgress, 0);
      for (final business in [
        'live',
        'article',
        'article-list',
        'pgc',
        'cheese',
      ]) {
        item.history.business = business;
        expect(historyPreloadCandidate(item), isNull);
      }
      item.history.business = 'archive';
      item.history.cid = null;
      expect(historyPreloadCandidate(item), isNull);
    },
  );
  test('favorites filter deleted, audio, OGV and missing media metadata', () {
    final item = FavDetailItemModel(
      type: 2,
      attr: 0,
      bvid: 'BV-test',
      ugc: Ugc(firstCid: 123),
    );
    expect(favoritePreloadCandidate(item), (bvid: 'BV-test', cid: 123));
    for (final attr in [1, 9]) {
      item.attr = attr;
      expect(favoritePreloadCandidate(item), isNull);
    }
    item.attr = 0;
    for (final type in [12, 24]) {
      item.type = type;
      expect(favoritePreloadCandidate(item), isNull);
    }
    item
      ..type = 2
      ..ugc = null;
    expect(favoritePreloadCandidate(item), isNull);
  });
}
