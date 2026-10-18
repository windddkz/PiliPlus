import 'package:PiliPlus/models/video/play/url.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final intro = {'start': 30, 'end': 151, 'clipType': 'CLIP_TYPE_OP'};
  final outro = {'start': 1201, 'end': 1289, 'clip_type': 2};
  test('legacy clips and progress remain supported', () {
    final data = PlayUrlModel.fromPlayView({
      'video_info': {
        'clip_info_list': [intro],
        'last_play_time': 5000,
      },
    });
    expect(data.clipInfoList!.single.segment, [30000, 151000]);
    expect(data.lastPlayTime, 5000);
  });
  test('new clips replace legacy clips and accept empty lists', () {
    final data = PlayUrlModel.fromPlayView({
      'video_info': {
        'clip_info_list': [intro],
      },
      'video_extra': {
        'clip_info': [outro],
      },
      'watch_progress': {'current_progress': 1000},
    });
    expect(data.clipInfoList!.single.category, 'outro');
    expect(data.lastPlayTime, 1000);
    expect(
      PlayUrlModel.fromPlayView({
        'video_info': {
          'clip_info_list': [intro],
        },
        'video_extra': {'clip_info': []},
      }).clipInfoList,
      isEmpty,
    );
  });
  test(
    'invalid clip does not discard valid siblings or become sponsor skip',
    () {
      final data = PlayUrlModel.fromPlayView({
        'video_info': {'timelength': 1290000},
        'video_extra': {
          'clip_info': [
            intro,
            null,
            'bad',
            {},
            {...intro, 'start': -1},
            {...intro, 'start': double.nan},
            {...intro, 'end': double.infinity},
            {...intro, 'end': '151'},
            {...intro, 'end': 30},
            {...intro, 'end': 1291},
            {...intro, 'clip_type': 99},
            outro,
          ],
        },
      });
      expect(data.clipInfoList!.map((e) => e.category), ['intro', 'outro']);
    },
  );
}
