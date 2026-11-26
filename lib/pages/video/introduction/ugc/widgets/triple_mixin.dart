import 'dart:async';

import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models_new/triple/triple_result.dart';
import 'package:PiliPlus/pages/video/pay_coins/view.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/platform_utils.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

mixin TripleMixin on GetxController, TickerProvider {
  // 是否点赞
  final RxBool hasLike = false.obs;
  // 投币数量
  final RxNum coinNum = RxNum(0);
  // 是否投币
  bool get hasCoin => coinNum.value != 0;
  // 是否收藏
  final RxBool hasFav = false.obs;

  bool get hasTriple => hasLike.value && hasCoin && hasFav.value;

  bool get isLogin;

  bool isHasCopyright(int copyright) {
    return copyright != 2;
  }

  bool reachCoinLimit(bool hasCopyRight, num coinNum) {
    return (!hasCopyRight && coinNum >= 1) || coinNum >= 2;
  }

  int get copyright;

  void onPayCoin(int coin, bool coinWithLike);

  void actionCoinVideo() {
    if (!isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }

    final coinNum = this.coinNum.value;
    final copyright = this.copyright;
    final hasCopyright = isHasCopyright(copyright);
    if (reachCoinLimit(hasCopyright, coinNum)) {
      SmartDialog.showToast('达到投币上限啦~');
      return;
    }

    if (GlobalData().coins != null && GlobalData().coins! < 1) {
      SmartDialog.showToast('硬币不足');
      // return;
    }

    PayCoinsPage.toPayCoinsPage(
      onPayCoin: onPayCoin,
      hasCoin: coinNum == 1,
      hasCopyright: hasCopyright,
    );
  }

  (Object, int) get getFavRidType;

  Future<LoadingState<TripleResult>?> submitTriple(bool Function() current);
  Future<void> refreshTripleState() async {}
  void updateTripleStats(bool likeAdded, int coinsAdded, bool favAdded);

  static final _pending = <(Object, String, int)>{};

  (Object, String, int) get _target {
    final (id, type) = getFavRidType;
    return (Accounts.main, id.toString(), type);
  }

  Future<void> actionTriple() async {
    if (!Accounts.main.isLogin) {
      SmartDialog.showToast('账号未登录');
      return;
    }
    if (hasTriple) {
      SmartDialog.showToast('已三连');
      return;
    }
    final target = _target;
    if (!_pending.add(target)) return;
    bool current() =>
        !isClosed && identical(target.$1, Accounts.main) && target == _target;
    try {
      final result = await submitTriple(current);
      if (result == null || !current()) return;
      if (result case Success(:final response)) {
        final likeAdded = response.like && !hasLike.value;
        final favAdded = response.fav && !hasFav.value;
        final coinsAdded = response.coin
            ? (response.coins ?? 0).clamp(0, 2)
            : 0;
        if (likeAdded) hasLike.value = true;
        if (favAdded) hasFav.value = true;
        if (coinsAdded > 0) {
          coinNum.value = (coinNum.value + coinsAdded).clamp(0, 2);
          GlobalData().afterCoin(coinsAdded);
        }
        updateTripleStats(likeAdded, coinsAdded, favAdded);
        SmartDialog.showToast(response.feedback);
        if (response.coin && !hasCoin) await refreshTripleState();
      } else if (result case Error(:final code, :final errMsg)) {
        SmartDialog.showToast(
          [errMsg ?? '三连结果未确认', if (code != null) '（$code）'].join(),
        );
      }
    } finally {
      _pending.remove(target);
    }
  }

  void actionLikeVideo();

  // no need for pugv
  AnimationController? _tripleAnimCtr;
  Animation<double>? _tripleAnimation;

  AnimationController get tripleAnimCtr =>
      _tripleAnimCtr ??= AnimationController(
        vsync: this,
        duration: const Duration(milliseconds: 1200),
        reverseDuration: const Duration(milliseconds: 400),
      );

  Animation<double> get tripleAnimation => _tripleAnimation ??= tripleAnimCtr
      .drive(CurveTween(curve: Curves.easeInOut));

  Timer? _timer;

  void _cancelTimer() {
    _timer?.cancel();
    _timer = null;
  }

  bool get isTripling => _tripleAnimCtr?.status == .forward;

  static final _duration = PlatformUtils.isMobile
      ? const Duration(milliseconds: 200)
      : const Duration(milliseconds: 255);

  void onStartTriple() {
    if (_timer != null || isTripling) return;
    final target = _target;
    if (_pending.contains(target)) return;
    _timer = Timer(_duration, () {
      _cancelTimer();
      if (isClosed || target != _target) return;
      HapticFeedback.lightImpact();
      if (hasTriple) {
        SmartDialog.showToast('已完成三连');
      } else {
        tripleAnimCtr.forward().whenComplete(() {
          tripleAnimCtr.reset();
          if (!isClosed && target == _target) actionTriple();
        });
      }
    });
  }

  void onCancelTriple([bool isTapUp = false]) {
    if (tripleAnimCtr.status == .forward) {
      tripleAnimCtr.reverse();
    } else if (_timer != null && _timer!.tick == 0) {
      _cancelTimer();
      if (isTapUp) {
        actionLikeVideo();
      }
    }
  }

  @override
  void onClose() {
    _cancelTimer();
    _tripleAnimCtr?.dispose();
    super.onClose();
  }
}
