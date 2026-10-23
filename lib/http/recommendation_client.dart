import 'dart:convert';
import 'dart:io' as io;
import 'dart:math';

import 'package:PiliPlus/grpc/bilibili/metadata.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/device.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/fawkes.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/locale.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/network.pb.dart' as network;
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/login_utils.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';

/// Client identity is scoped to the two recommendation APIs.
abstract final class RecommendationClient {
  static const build = 9140400;
  static const version = '9.14.0';
  static const statistics =
      '{"appId":1,"platform":3,"version":"9.14.0","abtest":""}';
  static final _random = Random.secure();
  static String newSession() => _hex(8);
  static String _hex(int bytes) => List.generate(
    bytes,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
  static final Future<AndroidDeviceInfo?> _device = _readDevice();

  static Future<AndroidDeviceInfo?> _readDevice() async {
    if (!io.Platform.isAndroid) return null;
    try {
      return await DeviceInfoPlugin().androidInfo;
    } catch (_) {
      return null;
    }
  }

  static Future<({Options options, String network, String model})> prepare(
    String session, {
    bool grpc = false,
    Account? account,
  }) async {
    account ??= Accounts.get(AccountType.recommend);
    final device = await _device;
    var connection = <ConnectivityResult>[];
    try {
      connection = await Connectivity().checkConnectivity();
    } catch (_) {
      // Unknown connectivity must not be reported as Wi-Fi.
    }
    final wifi =
        connection.contains(ConnectivityResult.wifi) ||
        connection.contains(ConnectivityResult.ethernet);
    final mobile = connection.contains(ConnectivityResult.mobile);
    final net = wifi
        ? 'wifi'
        : mobile
        ? 'mobile'
        : '';
    final model = device?.model ?? io.Platform.operatingSystem;
    final buvid = LoginUtils.buvid;
    final accessKey = account is NoAccount ? null : account.accessKey;
    final headers = <String, dynamic>{
      'user-agent':
          'Mozilla/5.0 BiliDroid/$version (bbcallen@gmail.com) os/android model/$model mobi_app/android build/$build channel/master innerVer/$build osVer/${device?.version.release ?? ''} network/${wifi
              ? 2
              : mobile
              ? 1
              : 0}',
      'app-key': 'android64',
      'buvid': buvid,
      'session_id': session,
      'env': 'prod',
      'x-bili-trace-id': '${_hex(16)}:${_hex(8)}:0:0',
    };
    if (grpc) {
      headers.addAll({
        'grpc-encoding': 'gzip',
        'grpc-accept-encoding': 'gzip,identity',
        if (accessKey != null && accessKey.isNotEmpty)
          'authorization': 'identify_v1 $accessKey',
        'x-bili-device-bin': base64Encode(
          Device(
            appId: 1,
            build: build,
            buvid: buvid,
            mobiApp: 'android',
            platform: 'android',
            channel: 'master',
            brand: device?.brand,
            model: model,
            osver: device?.version.release,
            versionName: version,
          ).writeToBuffer(),
        ),
        'x-bili-metadata-bin': base64Encode(
          Metadata(
            accessKey: accessKey,
            mobiApp: 'android',
            device: 'phone',
            build: build,
            channel: 'master',
            buvid: buvid,
            platform: 'android',
          ).writeToBuffer(),
        ),
        'x-bili-network-bin': base64Encode(
          network.Network(
            type: wifi
                ? network.NetworkType.WIFI
                : mobile
                ? network.NetworkType.CELLULAR
                : network.NetworkType.NT_UNKNOWN,
          ).writeToBuffer(),
        ),
        'x-bili-fawkes-req-bin': base64Encode(
          FawkesReq(
            appkey: 'android',
            env: 'prod',
            sessionId: session,
          ).writeToBuffer(),
        ),
        'x-bili-locale-bin': base64Encode(
          Locale(
            cLocale: LocaleIds(language: 'zh', region: 'CN', script: 'Hans'),
            sLocale: LocaleIds(language: 'zh', region: 'CN', script: 'Hans'),
          ).writeToBuffer(),
        ),
      });
    }
    return (
      options: Options(
        headers: headers,
        contentType: grpc ? 'application/grpc' : null,
        responseType: grpc ? ResponseType.bytes : null,
        extra: {'account': account, 'recommendation': true},
      ),
      network: net,
      model: model,
    );
  }
}
