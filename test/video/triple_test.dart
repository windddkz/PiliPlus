import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:PiliPlus/grpc/bilibili/app/listener/v1.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/http/init.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/retry_interceptor.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models_new/triple/triple_result.dart';
import 'package:PiliPlus/pages/audio/controller.dart';
import 'package:PiliPlus/pages/video/introduction/ugc/controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/accounts/account_manager/account_mgr.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/storage.dart';
import 'package:dio/dio.dart';
import 'package:fixnum/fixnum.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce/hive.dart';
import 'package:material_ui/material_ui.dart';

import '../recommendation/recommendation_test.dart' show Adapter;

class _Video extends UgcIntroController {
  @override
  int aid = 42;
  @override
  Map<String, String> get tripleContext => {};
}

class _HoldVideo extends _Video {
  int likes = 0, triples = 0;
  final reply = Completer<LoadingState<TripleResult>>();
  @override
  Future<void> actionLikeVideo() async {
    likes++;
  }

  @override
  Future<LoadingState<TripleResult>> submitTriple(bool Function() current) {
    triples++;
    return reply.future;
  }
}

ResponseBody jsonBody(
  Map<String, dynamic> data, {
  int code = 0,
  String message = '',
}) => ResponseBody.fromString(
  jsonEncode({'code': code, 'data': data, 'message': message}),
  200,
  headers: {
    'content-type': ['application/json'],
  },
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final adapter = Adapter();
  late Directory temp;
  late LoginAccount mainAccount;
  setUpAll(() async {
    temp = await Directory.systemTemp.createTemp('triple-test-');
    Hive.init(temp.path);
    GStorage.setting = await Hive.openBox('setting');
    GStorage.localCache = await Hive.openBox('local');
    Request();
    Request.dio.httpClientAdapter = adapter;
    Request.dio.interceptors
      ..clear()
      ..add(RetryInterceptor(Request.dio, 2, 1))
      ..add(AccountManager());
    final initialized = Completer<void>();
    adapter.respond = (request) async {
      expect(request.uri.path, '/x/frontend/finger/spi');
      initialized.complete();
      return jsonBody({'b_3': 'test3', 'b_4': 'test4'});
    };
    mainAccount = LoginAccount(
      BiliCookieJar.fromJson({'DedeUserID': '42', 'bili_jct': 'x'}),
      'test-session',
      'r',
    );
    Accounts.accountMode[AccountType.main.index] = mainAccount;
    await initialized.future;
  });
  setUp(() {
    adapter.requests.clear();
    GlobalData().coins = 10;
  });
  tearDownAll(() async {
    Request.dio.close();
    await Hive.close();
    await temp.delete(recursive: true);
  });

  test(
    'UGC mobile form uses the main session and actual navigation context',
    () async {
      adapter.respond = (_) async =>
          jsonBody({'coin': true, 'multiply': 1, 'toast': '已投一枚'});
      final result = await VideoHttp.ugcTriple(
        aid: 42,
        context: {
          'trackid': 'entry',
          'from': 'feed',
          'from_spmid': 'main.homepage.0.0',
        },
      );
      final request = adapter.requests.single;
      expect(
        request.uri.toString(),
        'https://app.bilibili.com/x/v2/view/like/triple',
      );
      expect(request.method, 'POST');
      expect(request.contentType, Headers.formUrlEncodedContentType);
      final form = request.data as Map;
      for (final entry in {
        'aid': 42,
        'access_key': 'test-session',
        'from': 'feed',
        'from_spmid': 'main.homepage.0.0',
        'spmid': 'main.ugc-video-detail.0.0',
        'track_id': 'entry',
        'goto': '',
        'source': 'view_vvoucher',
        'token': '',
        'action_id': '',
      }.entries) {
        expect(form[entry.key].toString(), entry.value.toString());
      }
      expect(form.keys, isNot(contains('csrf')));
      expect(request.headers.keys, isNot(contains('cookie')));
      expect(result.data.coins, 1);
      expect(result.data.feedback, '已投一枚');
    },
  );

  test('PGC uses episode credentials, preserves partial result and leaves follow alone', () async {
    adapter.respond = (_) async => jsonBody({
      'like': 1,
      'favorite': false,
      'coin': true,
      'coin_number': 1,
      'follow': 0,
    });
    final result = await VideoHttp.pgcTriple(epId: 123, trackId: 'track');
    final request = adapter.requests.single;
    expect(
      request.uri.toString(),
      'https://api.bilibili.com/pgc/season/episode/like/triple',
    );
    for (final entry in {
      'ep_id': '123',
      'is_follow': '0',
      'track_id': 'track',
      'access_key': 'test-session',
    }.entries) {
      expect(request.data[entry.key].toString(), entry.value);
    }
    expect(result.data.feedback, '收藏未完成');
    expect(result.data.coins, 1);
  });

  test('connection loss never replays a coin-bearing POST', () async {
    adapter.respond = (r) async => throw DioException(
      requestOptions: r,
      type: DioExceptionType.connectionError,
    );
    final result = await VideoHttp.ugcTriple(aid: 42, context: {});
    expect(result, isA<Error>());
    expect(adapter.requests, hasLength(1));
  });

  test('platform rejection keeps business code and explanation', () async {
    adapter.respond = (_) async => jsonBody({}, code: -412, message: '需要验证');
    expect(
      await VideoHttp.ugcTriple(aid: 42, context: {}),
      const Error('需要验证', code: -412),
    );
    expect(adapter.requests, hasLength(1));
  });

  test(
    'challenge triggers registration, leaving an invalidated target untouched',
    () async {
      final video = _Video();
      var current = true;
      adapter.respond = (r) async {
        if (r.uri.path.endsWith('/triple')) {
          return jsonBody({'v_voucher': 'example-challenge'});
        }
        expect(r.uri.path, '/x/gaia-vgate/v1/register');
        current = false;
        return jsonBody({});
      };
      expect(await video.submitTriple(() => current), isNull);
      expect(adapter.requests.length, 2);
      expect(video.hasLike.value, false);
    },
  );

  test(
    'repeated gestures coalesce, late replies cannot alter another video',
    () async {
      final video = _Video();
      final other = _Video();
      final reply = Completer<ResponseBody>();
      final sent = Completer<void>();
      adapter.respond = (_) {
        sent.complete();
        return reply.future;
      };
      final first = video.actionTriple();
      await other.actionTriple();
      await sent.future;
      expect(adapter.requests, hasLength(1));
      video.aid = 43;
      reply.complete(
        jsonBody({'like': true, 'coin': true, 'fav': true, 'multiply': 2}),
      );
      await first;
      expect(video.hasTriple, false);
      expect(GlobalData().coins, 10);
    },
  );

  testWidgets(
    'tap likes, cancelled hold does nothing, completed hold applies partial result once',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(builder: FlutterSmartDialog.init(), home: const SizedBox()),
      );
      final video = _HoldVideo()
        ..onStartTriple()
        ..onCancelTriple(true);
      expect(video.likes, 1);
      video.onStartTriple();
      await tester.pump(const Duration(milliseconds: 300));
      video.onCancelTriple();
      await tester.pump(const Duration(seconds: 2));
      expect(video.triples, 0);
      video.onStartTriple();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 1201));
      expect(video.triples, 1);
      video
        ..onCancelTriple(true)
        ..onStartTriple()
        ..onCancelTriple(true);
      video.reply.complete(
        const Success(
          TripleResult(like: true, coin: true, fav: false, coins: 1),
        ),
      );
      await tester.pump();
      expect(video.likes, 1);
      expect(video.hasLike.value, true);
      expect(video.coinNum.value, 1);
      expect(video.hasFav.value, false);
      expect(GlobalData().coins, 9);
      video.onClose();
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
    },
  );

  test('listener only submits current segment and respects the three returned flags', () async {
    final audio = AudioController()
      ..oid = Int64(42)
      ..subId = [Int64(10), Int64(11)]
      ..itemType = 1;
    adapter.respond = (r) async {
      final sent = TripleLikeReq.fromBuffer(GrpcReq.decompressProtobuf(r.data));
      expect(sent.item.oid, Int64(42));
      expect(sent.item.subId, [Int64(10)]);
      expect(sent.item.itemType, 1);
      expect(r.uri.path, '/bilibili.app.listener.v1.Listener/TripleLike');
      expect(r.extra['noReplay'], true);
      final reply = TripleLikeResp(
        thumbOk: false,
        coinOk: true,
        favOk: false,
        message: '只完成投币',
      );
      return ResponseBody.fromBytes(
        GrpcReq.compressProtobuf(reply.writeToBuffer()),
        200,
        headers: {
          'Grpc-Status': ['0'],
        },
      );
    };
    final result = (await audio.submitTriple(() => true)).data;
    expect((result.like, result.coin, result.fav), (false, true, false));
    expect(result.feedback, '只完成投币');
  });

  test('partial results identify each missing action', () {
    for (final like in [true, false]) {
      for (final coin in [true, false]) {
        for (final fav in [true, false]) {
          final text = TripleResult(like: like, coin: coin, fav: fav).feedback;
          expect(text == '三连成功', like && coin && fav);
          expect(text.contains('点赞'), !like);
          expect(text.contains('投币'), !coin);
          expect(text.contains('收藏'), !fav);
        }
      }
    }
  });
}
