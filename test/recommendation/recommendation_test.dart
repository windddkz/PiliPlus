import 'package:PiliPlus/common/widgets/video_card/video_card_h.dart';
import 'package:material_ui/material_ui.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/app/viewunite/common.pb.dart' as common;
import 'package:PiliPlus/grpc/bilibili/app/viewunite/v1.pb.dart' as view;
import 'package:PiliPlus/grpc/bilibili/metadata.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/locale.pb.dart' as locale;
import 'package:PiliPlus/grpc/bilibili/metadata/fawkes.pb.dart';
import 'package:PiliPlus/grpc/bilibili/metadata/network.pb.dart' as net;
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:PiliPlus/http/api.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/grpc/bilibili/pagination.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/recommendation_client.dart';
import 'package:PiliPlus/http/related_recommendation.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/pages/video/related/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';

class Adapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];
  late Future<ResponseBody> Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? body,
    Future<void>? cancel,
  ) {
    requests.add(options);
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}

ResponseBody feed(List<Map<String, dynamic>> items) => ResponseBody.fromString(
  jsonEncode({
    'code': 0,
    'data': {'items': items},
  }),
  200,
  headers: {
    'content-type': ['application/json'],
  },
);
Map<String, dynamic> card(
  int aid,
  int idx, {
  bool ad = false,
  int canPlay = 1,
}) => {
  'param': '$aid',
  'idx': idx,
  'card_goto': ad ? 'ad_av' : 'av',
  'cover_left_text_1': '100',
  'cover_left_text_2': '20',
  'can_play': canPlay,
  'title': 'video $aid',
  'track_id': 'track-$aid',
  'player_args': {'aid': aid, 'cid': aid, 'duration': 120},
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  final adapter = Adapter();
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('pili-recommend-');
    Hive.init(temp.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('local');
    await GStorage.setting.put('appRcmd', true);
    Request();
    Request.dio.interceptors.clear();
    Request.dio.httpClientAdapter = adapter;
    Request.dio.interceptors.add(AccountManager());
  });
  setUp(() {
    adapter.requests.clear();
    GlobalData().blackMids.clear();
    RecommendFilter.minDurationForRcmd = 0;
    RecommendFilter.minPlayForRcmd = 0;
    RecommendFilter.minLikeRatioForRecommend = 0;
    RecommendFilter.enableFilter = false;
    RecommendFilter.applyFilterToRelatedVideos = true;
  });
  tearDownAll(() async {
    Request.dio.close();
    await Hive.close();
    await temp.delete(recursive: true);
  });

  test(
    'inline feed videos share normal playback and preload eligibility',
    () async {
      final controller = RcmdController();
      adapter.respond = (_) async => feed([
        {...card(11, 910), 'card_goto': 'inline_av_v2'},
        card(12, 909),
        {...card(13, 908), 'card_goto': 'inline_av_v2', 'ad_info': {}},
        {...card(14, 907, canPlay: 0), 'card_goto': 'inline_av_v2'},
        card(15, 906, ad: true),
        {...card(16, 905), 'card_goto': 'bangumi'},
      ]);
      await controller.queryData();
      final items = controller.loadingState.value.dataOrNull!;
      expect(items.map((item) => item.aid), [11, 12, 16]);
      expect(items.map((item) => item.goto), ['av', 'av', 'bangumi']);
      expect(items.first.cid, 11);
      expect(items.first.bvid, IdUtils.av2bv(11));
      controller.onClose();
    },
  );

  test(
    'server cursors survive ads, filtering, dedup and all-filtered pages',
    () async {
      final controller = RcmdController()..enableSaveLastData = true;
      adapter.respond = (_) async =>
          feed([card(1, 900), card(2, 899, ad: true)]);
      await controller.queryData();
      expect(adapter.requests.last.queryParameters, containsPair('flush', 0));
      final firstList = controller.loadingState.value.dataOrNull;
      adapter.respond = (_) async =>
          feed([card(1, 898), card(3, 897), card(4, 896, canPlay: 0)]);
      await controller.queryData(false);
      expect(controller.loadingState.value.dataOrNull, same(firstList));
      expect(adapter.requests.last.queryParameters, containsPair('idx', 899));
      expect(adapter.requests.last.queryParameters, containsPair('flush', 8));
      expect(controller.loadingState.value.dataOrNull!.map((e) => e.aid), [
        1,
        3,
      ]);
      adapter.respond = (_) async => feed([card(5, 895, ad: true)]);
      await controller.queryData(false);
      adapter.respond = (_) async => feed([card(6, 894)]);
      await controller.queryData(false);
      expect(adapter.requests.last.queryParameters, containsPair('idx', 895));
      adapter.respond = (_) async => feed([card(3, 950), card(7, 949)]);
      await controller.onRefresh();
      expect(adapter.requests.last.queryParameters, containsPair('idx', 900));
      expect(adapter.requests.last.queryParameters, containsPair('flush', 6));
      expect(controller.loadingState.value.dataOrNull!.map((e) => e.aid), [
        3,
        7,
        1,
        6,
      ]);
      expect(controller.lastRefreshAt, 2);
      controller.onClose();
    },
  );

  test(
    'failed refresh retains cursor; refresh during load cannot reset state',
    () async {
      final controller = RcmdController();
      adapter.respond = (_) async => feed([card(1, 500)]);
      await controller.queryData();
      final pending = Completer<ResponseBody>();
      adapter.respond = (_) => pending.future;
      final more = controller.queryData(false);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await controller.onRefresh();
      pending.complete(feed([card(2, 499)]));
      await more;
      adapter.respond = (_) async => ResponseBody.fromString(
        '{"code":-1,"message":"failed"}',
        200,
        headers: {
          'content-type': ['application/json'],
        },
      );
      await controller.onRefresh();
      adapter.respond = (_) async => feed([card(3, 498)]);
      await controller.queryData(false);
      expect(adapter.requests.last.queryParameters['idx'], 499);
      controller.onClose();
    },
  );

  test(
    'recommendation metadata uses selected account, not global grpc identity',
    () async {
      final account = LoginAccount(
        BiliCookieJar.fromJson({'DedeUserID': '42', 'bili_jct': 'x'}),
        'recommend-token',
        'r',
      );
      final client = await RecommendationClient.prepare(
        grpc: true,
        account: account,
      );
      final meta = Metadata.fromBuffer(
        base64Decode(client.options.headers!['x-bili-metadata-bin']),
      );
      expect(meta.accessKey, 'recommend-token');
      expect(meta.build, 9140400);
      expect(meta.mobiApp, 'android');
      expect(meta.device, isEmpty);
      expect(client.options.extra!['account'], same(account));
      expect(client.options.headers!.containsKey('fp_local'), false);
    },
  );

  test(
    'final home and detail headers preserve account, locale and app session',
    () async {
      const channel = MethodChannel('piliplus/recommendation');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            channel,
            (_) async => {
              'timezone': 'Asia/Kathmandu',
              'utcOffset': '+05:45',
              'isDaylightTime': false,
            },
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, null),
      );
      final account = LoginAccount(
        BiliCookieJar.fromJson({'DedeUserID': '42', 'bili_jct': 'x'}),
        'recommend-token',
        'r',
      );
      final home = await RecommendationClient.prepare(account: account);
      adapter.respond = (_) async => feed([]);
      await Request.dio.get(
        Api.recommendListApp,
        queryParameters: {'idx': 0},
        options: home.options,
      );
      final first = adapter.requests.last;
      expect(first.queryParameters['access_key'], 'recommend-token');
      expect(first.queryParameters['sign'], isNotEmpty);
      expect(first.headers.containsKey('x-bili-aurora-zone'), false);
      expect(first.headers.containsKey('referer'), false);
      final detail = await RecommendationClient.prepare(
        grpc: true,
        account: account,
      );
      adapter.respond = (_) async => ResponseBody.fromBytes([], 200);
      await Request.dio.post(
        'https://app.bilibili.com/bilibili.app.viewunite.v1.View/View',
        options: detail.options,
      );
      final last = adapter.requests.last;
      for (final req in [first, last]) {
        expect(req.headers['x-bili-mid'], '42');
        expect(req.headers['x-bili-aurora-eid'], IdUtils.genAuroraEid(42));
        expect(req.headers.containsKey('x-bili-aurora-zone'), false);
        final l = locale.Locale.fromBuffer(
          base64Decode(req.headers['x-bili-locale-bin']),
        );
        expect(l.cLocale.language, 'zh');
        expect(l.timezone, 'Asia/Kathmandu');
        expect(l.utcOffset, '+05:45');
        expect(l.isDaylightTime, false);
      }
      expect(last.headers['session_id'], first.headers['session_id']);
      expect(
        last.headers['x-bili-trace-id'],
        isNot(first.headers['x-bili-trace-id']),
      );
      expect(last.headers['accept'], 'application/grpc');
      expect(last.headers['accept-encoding'], 'identity');
      expect(last.headers['authorization'], 'identify_v1 recommend-token');
      expect(
        FawkesReq.fromBuffer(
          base64Decode(last.headers['x-bili-fawkes-req-bin']),
        ).sessionId,
        last.headers['session_id'],
      );
      final guest = await RecommendationClient.prepare(
        grpc: true,
        account: const NoAccount(),
      );
      expect(guest.options.headers!.containsKey('x-bili-mid'), false);
      expect(guest.options.headers!.containsKey('authorization'), false);
      expect(
        Metadata.fromBuffer(
          base64Decode(guest.options.headers!['x-bili-metadata-bin']),
        ).accessKey,
        isEmpty,
      );
    },
  );

  test('network, window and UTC offsets follow actual environment', () {
    expect(
      RecommendationClient.networkType([ConnectivityResult.ethernet]),
      net.NetworkType.ETHERNET,
    );
    expect(
      RecommendationClient.networkType([ConnectivityResult.none]),
      net.NetworkType.OFFLINE,
    );
    expect(RecommendationClient.networkType([]), net.NetworkType.NT_UNKNOWN);
    expect(
      RecommendationClient.networkType([
        ConnectivityResult.vpn,
        ConnectivityResult.mobile,
      ]),
      net.NetworkType.CELLULAR,
    );
    expect(RecommendationClient.offset(const Duration(minutes: -30)), '-00:30');
    expect(RecommendationClient.offset(const Duration(minutes: 345)), '+05:45');
    expect(RecommendationClient.offset(Duration.zero), '+00:00');
    expect(RecommendationClient.rawWindowType(393, 851), 1);
    expect(RecommendationClient.rawWindowType(851, 393), 1);
    expect(RecommendationClient.rawWindowType(600, 800), 2);
    expect(RecommendationClient.rawWindowType(800, 1200), 2);
    expect(RecommendationClient.rawWindowType(1200, 800), 3);
  });

  test(
    'open and login events are one-shot and background return is hot',
    () async {
      final controller = RcmdController();
      adapter.respond = (_) async => feed([card(1, 100)]);
      await controller.queryData();
      expect(adapter.requests.last.queryParameters['open_event'], 'cold');
      expect(
        adapter.requests.last.queryParameters['login_event'],
        isIn([1, 2]),
      );
      await controller.onRefresh();
      expect(adapter.requests.last.queryParameters['open_event'], '');
      expect(adapter.requests.last.queryParameters['login_event'], 0);
      controller.didChangeAppLifecycleState(AppLifecycleState.inactive);
      await controller.onRefresh();
      expect(adapter.requests.last.queryParameters['open_event'], '');
      controller
        ..didChangeAppLifecycleState(AppLifecycleState.paused)
        ..didChangeAppLifecycleState(AppLifecycleState.resumed);
      await controller.onRefresh();
      expect(adapter.requests.last.queryParameters['open_event'], 'hot');
      controller.onClose();
    },
  );

  test(
    'detail parser rejects ads, missing playback, blacklist and user filter',
    () {
      common.RelateCard av(int id, {int owner = 2, int seconds = 120}) =>
          common.RelateCard(
            relateCardType: common.RelateCardType.AV,
            basicInfo: common.CardBasicInfo(
              id: Int64(id),
              title: 'test',
              trackId: 't',
              author: common.Owner(mid: Int64(owner), title: 'up'),
            ),
            av: common.RelateAVCard(cid: Int64(id), duration: Int64(seconds)),
          );
      GlobalData().blackMids.add(9);
      RecommendFilter.minDurationForRcmd = 60;
      final parsed = RelatedRecommendation.parseCards([
        av(1),
        av(1),
        common.RelateCard(relateCardType: common.RelateCardType.CM),
        av(0),
        av(2, owner: 9),
        av(3, seconds: 20),
      ]);
      expect(parsed.map((e) => e.aid), [1]);
      expect(parsed.single.recommendationContext!['trackid'], 't');
      RecommendFilter.applyFilterToRelatedVideos = false;
      expect(
        RelatedRecommendation.parseCards([av(3, seconds: 20)]),
        hasLength(1),
      );
    },
  );
  test(
    'detail first page and next page retain APP metadata and server cursor',
    () async {
      ResponseBody grpc(List<int> bytes) => ResponseBody.fromBytes(
        GrpcReq.compressProtobuf(Uint8List.fromList(bytes)),
        200,
        headers: {
          'content-type': ['application/grpc'],
          'grpc-status': ['0'],
        },
      );
      common.RelateCard av(int id) => common.RelateCard(
        relateCardType: common.RelateCardType.AV,
        basicInfo: common.CardBasicInfo(id: Int64(id), title: 'test'),
        av: common.RelateAVCard(cid: Int64(id), duration: Int64(120)),
      );
      adapter.respond = (_) async => grpc(
        view.ViewReply(
          tab: view.Tab(
            tabModule: [
              view.TabModule(
                introduction: view.IntroductionTab(
                  modules: [
                    common.Module(
                      relates: common.Relates(
                        cards: [av(11)],
                        config: common.RelateConfig(
                          canLoadMore: true,
                          pagination: Pagination(next: 'server-next'),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ).writeToBuffer(),
      );
      final controller = RelatedController(
        bvid: 'BV1Sc411U7m6',
        autoQuery: false,
      );
      await controller.queryData();
      expect(controller.usingWebFallback, false);
      expect(controller.loadingState.value.dataOrNull!.single.aid, 11);
      final firstList = controller.loadingState.value.dataOrNull;
      final metadata = Metadata.fromBuffer(
        base64Decode(adapter.requests.last.headers['x-bili-metadata-bin']),
      );
      expect(metadata.build, 9140400);
      adapter.respond = (options) async {
        final request = view.RelatesFeedReq.fromBuffer(
          GrpcReq.decompressProtobuf(options.data),
        );
        expect(request.pagination.next, 'server-next');
        return grpc(
          view.RelatesFeedReply(
            relates: [av(11), av(12)],
            pagination: Pagination(next: ''),
          ).writeToBuffer(),
        );
      };
      await controller.queryData(false);
      expect(controller.loadingState.value.dataOrNull!.map((e) => e.aid), [
        11,
        12,
      ]);
      expect(controller.loadingState.value.dataOrNull, same(firstList));
      expect(controller.isEnd, true);
      controller.onClose();
    },
  );

  test(
    'late detail response cannot replace another video recommendation list',
    () async {
      final pending = Completer<ResponseBody>();
      adapter.respond = (_) => pending.future;
      final controller = RelatedController(
        bvid: 'BV1Sc411U7m6',
        autoQuery: false,
      );
      final first = controller.queryData();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      controller.bvid = 'BV1QU6oB7EKj';
      ResponseBody emptyPage() => ResponseBody.fromBytes(
        GrpcReq.compressProtobuf(
          view.ViewReply(
            tab: view.Tab(
              tabModule: [
                view.TabModule(
                  introduction: view.IntroductionTab(
                    modules: [common.Module(relates: common.Relates())],
                  ),
                ),
              ],
            ),
          ).writeToBuffer(),
        ),
        200,
        headers: {
          'grpc-status': ['0'],
        },
      );
      adapter.respond = (_) async => emptyPage();
      await controller.queryData();
      final latest = controller.loadingState.value;
      pending.complete(emptyPage());
      await first;
      expect(controller.loadingState.value, same(latest));
      expect(controller.isLoading, false);
      final closingReply = Completer<ResponseBody>();
      final closingStarted = Completer<void>();
      adapter.respond = (_) {
        closingStarted.complete();
        return closingReply.future;
      };
      final closing = controller.queryData();
      await closingStarted.future;
      final beforeClose = controller.loadingState.value;
      controller.onDelete();
      closingReply.complete(emptyPage());
      await closing;
      expect(controller.loadingState.value, same(beforeClose));
    },
  );

  test(
    'missing introduction module loads the APP feed, without web fallback',
    () async {
      adapter.respond = (options) async => ResponseBody.fromBytes(
        GrpcReq.compressProtobuf(
          options.path.endsWith('/View')
              ? view.ViewReply().writeToBuffer()
              : view.RelatesFeedReply(pagination: Pagination(next: 'more'))
                    .writeToBuffer(),
        ),
        200,
        headers: {
          'grpc-status': ['0'],
        },
      );
      final controller = RelatedController(
        bvid: 'BV1Sc411U7m6',
        autoQuery: false,
      );
      await controller.queryData();
      expect(adapter.requests.map((r) => r.path.split('/').last), [
        'View',
        'RelatesFeed',
      ]);
      expect(controller.usingWebFallback, false);
      expect(controller.isEnd, false);
      controller.onClose();
    },
  );

  test('an account switch discards an in-flight home response', () async {
    final controller = RcmdController();
    final before = Accounts.get(AccountType.recommend);
    final pending = Completer<ResponseBody>();
    adapter.respond = (_) => pending.future;
    final first = controller.queryData();
    await Future<void>.delayed(const Duration(milliseconds: 20));
    Accounts.accountMode[AccountType.recommend.index] = const NoAccount();
    pending.complete(feed([card(88, 888)]));
    await first;
    expect(controller.loadingState.value.dataOrNull, isNull);
    expect(controller.isLoading, false);
    Accounts.accountMode[AccountType.recommend.index] = before;
    controller.onClose();
  });
  testWidgets(
    'APP cards without publication time render their title and author',
    (tester) async {
      final item = RelatedRecommendation.parseCards([
        common.RelateCard(
          relateCardType: common.RelateCardType.AV,
          basicInfo: common.CardBasicInfo(
            id: Int64(22),
            title: 'APP recommendation',
            author: common.Owner(title: 'author'),
          ),
          av: common.RelateAVCard(cid: Int64(33), duration: Int64(120)),
        ),
      ]).single;
      expect(item.pubdate, isNull);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              height: 120,
              width: 500,
              child: Row(
                children: [VideoCardH(videoItem: item).content(ThemeData())],
              ),
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
      expect(find.text('APP recommendation'), findsOneWidget);
      expect(find.text('author'), findsOneWidget);
    },
  );
}
