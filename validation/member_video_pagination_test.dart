import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/space/space_archive/data.dart';
import 'package:PiliPlus/models_new/space/space_archive/item.dart';
import 'package:PiliPlus/pages/member_video/controller.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  SpaceArchiveItem item(String id) =>
      SpaceArchiveItem.fromJson({'param': id, 'title': id});
  MemberVideoCtr controller() => MemberVideoCtr(
    heroTag: null,
    type: .video,
    mid: 1,
    seasonId: null,
    seriesId: null,
  );
  for (final prepend in [false, true]) {
    test('pagination preserves scene identity, prepend=$prepend', () {
      final ctr = controller();
      addTearDown(ctr.onClose);
      final original = [item('2'), item('3')];
      ctr.loadingState.value = Success(original);
      ctr
        ..page = 1
        ..isLoadPrevious = prepend
        ..customHandleResponse(
          false,
          Success(
            SpaceArchiveData(
              item: [item(prepend ? '1' : '4')],
              hasPrev: true,
              hasNext: true,
            ),
          ),
        );
      expect(ctr.loadingState.value.data, same(original));
      expect(
        original.map((e) => e.param),
        prepend ? ['1', '2', '3'] : ['2', '3', '4'],
      );
      expect(ctr.firstAid, prepend ? '1' : '2');
      expect(ctr.lastAid, prepend ? '3' : '4');
      expect(ctr.isLoadPrevious, isFalse);
    });
  }
  test(
    'pagination notifies observers after mutating the existing list',
    () async {
      final ctr = controller();
      addTearDown(ctr.onClose);
      ctr.loadingState.value = Success([item('1')]);
      final lengths = <int>[];
      final subscription = ctr.loadingState.listen(
        (state) => lengths.add(state.data!.length),
      );
      addTearDown(subscription.cancel);
      ctr
        ..page = 1
        ..customHandleResponse(
          false,
          Success(SpaceArchiveData(item: [item('2')])),
        );
      await Future<void>.delayed(Duration.zero);
      expect(lengths, [2]);
    },
  );
  test('empty last page keeps scene; refresh replaces scene', () {
    final ctr = controller();
    addTearDown(ctr.onClose);
    final original = [item('2')];
    ctr.loadingState.value = Success(original);
    ctr
      ..page = 1
      ..customHandleResponse(false, Success(SpaceArchiveData(hasNext: false)));
    expect(ctr.loadingState.value.data, same(original));
    expect(ctr.isEnd, isTrue);
    expect(ctr.firstAid, '2');
    expect(ctr.lastAid, '2');
    ctr.page = 0;
    final refreshed = [item('5')];
    ctr.customHandleResponse(true, Success(SpaceArchiveData(item: refreshed)));
    expect(ctr.loadingState.value.data, same(refreshed));
    expect(ctr.firstAid, '5');
    expect(ctr.lastAid, '5');
    expect(original.single.param, '2');
  });
}
