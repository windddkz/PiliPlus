import 'package:PiliPlus/models/common/video/base_quality.dart';
import 'package:PiliPlus/plugin/pl_player/official_player.dart';
import 'package:PiliPlus/utils/utils.dart';
import 'package:material_ui/material_ui.dart';
import 'package:media_kit/media_kit.dart';

String audioInfoSummary(String? codec, AudioParams params) {
  final channels = params.hrChannels ?? params.channels;
  return [
    if (codec != null && codec.isNotEmpty) codec.toUpperCase(),
    if (params.sampleRate case final rate? when rate > 0)
      '${rate % 1000 == 0 ? rate ~/ 1000 : rate / 1000} kHz',
    if (channels != null && channels.isNotEmpty)
      switch (channels) {
        'stereo' => '立体声',
        'mono' => '单声道',
        _ => channels,
      }
    else if (params.channelCount case final count? when count > 0)
      '$count 声道',
  ].join(' · ');
}

void showPlayerInfo(
  BuildContext context, {
  required PlatformPlayer player,
  String? backendDescription,
  bool audioOnly = false,
}) {
  final state = player.state;
  final official = player is OfficialPlayer ? player : null;
  String property(String name) {
    if (player is! NativePlayer) return '';
    try {
      return player.getProperty(name);
    } catch (_) {
      // The player may have been released while its menu was open.
      return '';
    }
  }

  final audio = audioInfoSummary(
    official?.audioCodec ?? property('audio-codec-name'),
    state.audioParams,
  );
  final video = [
    if (official?.videoQuality case final quality?)
      '${VideoQuality.fromCode(quality).shortDesc}${official!.automaticVideo ? '（自动）' : ''}',
    if (state.width > 0 && state.height > 0) '${state.width} × ${state.height}',
    if (property('video-format') case final codec when codec.isNotEmpty)
      codec.toUpperCase(),
  ].join(' · ');
  final rows = <String, String>{
    '播放内核':
        backendDescription ?? (official != null ? '官方 IJK · 9.14.0' : 'mpv'),
    if (!audioOnly) '视频': video.isEmpty ? '等待媒体信息' : video,
    '音频': audio.isEmpty ? '等待媒体信息' : audio,
    if (official != null)
      '音频输出': official.outputDescription.replaceFirst('实际输出：', ''),
    '播放': '${state.rate} 倍速 · 音量 ${state.volume.toStringAsFixed(0)}%',
  };
  final hwdec = property('hwdec-current');
  final details = <String, String>{
    if (!audioOnly && hwdec.isNotEmpty) '视频解码': hwdec == 'no' ? '软件解码' : hwdec,
    if (state.audioParams.format case final format? when format.isNotEmpty)
      '解码后采样格式': format,
    if (official != null) ...{
      '响度处理': official.loudnessDescription.replaceFirst('官方响度：', ''),
      '端点策略': official.routeDescription.replaceFirst('端点配置：', ''),
      '倍速状态': official.speedDescription.replaceFirst('倍速：', ''),
    },
  };
  Widget tile(MapEntry<String, String> entry) => ListTile(
    dense: true,
    title: Text(entry.key),
    subtitle: Text(entry.value),
    onTap: () => Utils.copyText('${entry.key}：${entry.value}'),
  );
  showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: const Text('播放信息'),
      contentPadding: const EdgeInsets.only(top: 12),
      content: SingleChildScrollView(
        child: ListTileTheme(
          contentPadding: const EdgeInsets.symmetric(horizontal: 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ...rows.entries.map(tile),
              if (details.isNotEmpty)
                ExpansionTile(
                  title: const Text('诊断详情'),
                  tilePadding: const EdgeInsets.symmetric(horizontal: 24),
                  children: details.entries.map(tile).toList(),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Utils.copyText(
            [
              ...rows.entries,
              ...details.entries,
            ].map((entry) => '${entry.key}：${entry.value}').join('\n'),
          ),
          child: const Text('复制信息'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('关闭'),
        ),
      ],
    ),
  );
}
