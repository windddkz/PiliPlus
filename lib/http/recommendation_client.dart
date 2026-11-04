import 'dart:convert';
import 'dart:io' as io;
import 'dart:math';
import 'dart:ui' as ui;

import 'package:PiliPlus/grpc/bilibili/metadata.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/device.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/fawkes.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/locale.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/network.pb.dart' as network;
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:flutter/services.dart';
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
  // Transport identity belongs to the app process, not an individual video page.
  static final _appSession = newSession();
  static const _environment = MethodChannel('piliplus/recommendation');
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

  static Future<
    ({
      Options options,
      String network,
      String model,
      String systemLocale,
      int quality,
    })
  >
  prepare({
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
    final wifi = connection.contains(ConnectivityResult.wifi);
    final ethernet = connection.contains(ConnectivityResult.ethernet);
    final mobile = connection.contains(ConnectivityResult.mobile);
    final net = wifi || ethernet
        ? 'wifi'
        : mobile
        ? 'mobile'
        : '';
    final model = device?.model ?? io.Platform.operatingSystem;
    final buvid = account is NoAccount
        ? AnonymousAccount().buvid
        : account.buvid;
    final accessKey = account is NoAccount ? null : account.accessKey;
    Map<String, dynamic> environment = const {};
    try {
      environment =
          await _environment.invokeMapMethod<String, dynamic>('environment') ??
          const {};
    } on MissingPluginException {
      // Desktop platforms use the system locale and offset without an Android bridge.
    } on PlatformException {
      // A failed environment query must not prevent recommendation loading.
    }
    final system = ui.PlatformDispatcher.instance.locale;
    final systemLocale = LocaleIds(
      language: system.languageCode,
      region: system.countryCode,
      script: system.scriptCode,
    );
    final locale = Locale(
      cLocale: LocaleIds(language: 'zh', region: 'CN', script: 'Hans'),
      sLocale: systemLocale,
      timezone: environment['timezone'] as String?,
      utcOffset:
          environment['utcOffset'] as String? ??
          offset(DateTime.now().timeZoneOffset),
      isDaylightTime: environment['isDaylightTime'] as bool?,
      alwaysTranslate: false,
    );
    // shortcut: omit Aurora zone until server-issued route updates are supported.
    final headers = <String, dynamic>{
      'user-agent':
          'Mozilla/5.0 BiliDroid/$version (bbcallen@gmail.com) os/android model/$model mobi_app/android build/$build channel/master innerVer/$build osVer/${device?.version.release ?? ''} network/${wifi
              ? 2
              : mobile
              ? 1
              : 0}',
      'app-key': 'android64',
      'buvid': buvid,
      'session_id': _appSession,
      'x-bili-locale-bin': base64Encode(locale.writeToBuffer()),
      if (account is LoginAccount) ...{
        'x-bili-mid': '${account.mid}',
        'x-bili-aurora-eid': IdUtils.genAuroraEid(account.mid),
      },
      'env': 'prod',
      'x-bili-trace-id': '${_hex(16)}:${_hex(8)}:0:0',
    };
    if (grpc) {
      headers.addAll({
        'grpc-encoding': 'gzip',
        'grpc-accept-encoding': 'gzip',
        'accept': 'application/grpc',
        'accept-encoding': 'identity',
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
            device: '',
            build: build,
            channel: 'master',
            buvid: buvid,
            platform: 'android',
          ).writeToBuffer(),
        ),
        'x-bili-network-bin': base64Encode(
          network.Network(
            type: networkType(connection),
          ).writeToBuffer(),
        ),
        'x-bili-fawkes-req-bin': base64Encode(
          FawkesReq(
            appkey: 'android',
            env: 'prod',
            sessionId: _appSession,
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
      systemLocale: [
        system.languageCode,
        ?system.countryCode,
      ].join('_'),
      quality: mobile && !wifi && !ethernet
          ? Pref.defaultVideoQaCellular
          : Pref.defaultVideoQa,
    );
  }

  static String offset(Duration value) {
    final minutes = value.inMinutes.abs();
    return '${value.isNegative ? '-' : '+'}${(minutes ~/ 60).toString().padLeft(2, '0')}:${(minutes % 60).toString().padLeft(2, '0')}';
  }

  static network.NetworkType networkType(List<ConnectivityResult> connection) {
    if (connection.contains(ConnectivityResult.wifi)) {
      return network.NetworkType.WIFI;
    }
    if (connection.contains(ConnectivityResult.ethernet)) {
      return network.NetworkType.ETHERNET;
    }
    if (connection.contains(ConnectivityResult.mobile)) {
      return network.NetworkType.CELLULAR;
    }
    if (connection.contains(ConnectivityResult.none)) {
      return network.NetworkType.OFFLINE;
    }
    if (connection.isNotEmpty) return network.NetworkType.OTHERNET;
    return network.NetworkType.NT_UNKNOWN;
  }

  static int rawWindowType(double width, double height) {
    if (width > height && width >= 840 && height >= 600) return 3;
    if ((width >= 600 && width <= height && height >= 840) ||
        (width >= 600 && width < 840 && height >= 600 && height < 840)) {
      return 2;
    }
    return 1;
  }
}
