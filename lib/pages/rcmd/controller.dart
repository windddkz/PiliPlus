import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/recommendation_client.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:flutter/widgets.dart';

class RcmdController extends CommonListController with WidgetsBindingObserver {
  late bool enableSaveLastData = Pref.enableSaveLastData;
  final bool appRcmd = Pref.appRcmd;

  int? lastRefreshAt;
  int column = 2;
  int? _firstIdx;
  int? _lastIdx;
  bool _receivedFeed = false;
  String _openEvent = 'cold';
  int _loginEvent = 0;
  Object? _account;
  late bool savedRcmdTip = Pref.savedRcmdTip;

  @override
  bool get isEnd => false;

  @override
  void onInit() {
    super.onInit();
    WidgetsBinding.instance.addObserver(this);
    page = 0;
    queryData();
  }

  @override
  Future<LoadingState> customGetData() {
    return VideoHttp.rcmdVideoList(freshIdx: page, ps: 20);
  }

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (!appRcmd) return super.queryData(isRefresh);
    if (isLoading || isClosed) return;
    final account = Accounts.get(AccountType.recommend);
    if (!identical(_account, account)) {
      _account = account;
      _firstIdx = _lastIdx = null;
      _receivedFeed = false;
      _loginEvent = account is LoginAccount ? 2 : 1;
      loadingState.value = LoadingState.loading();
    }
    isLoading = true;
    final openEvent = _openEvent;
    final loginEvent = _loginEvent;
    _openEvent = '';
    _loginEvent = 0;
    final view = WidgetsBinding.instance.platformDispatcher.views.firstOrNull;
    final size = view == null
        ? Size.zero
        : view.physicalSize / view.devicePixelRatio;
    try {
      final result = await VideoHttp.rcmdVideoListApp(
        idx: (isRefresh ? _firstIdx : _lastIdx) ?? 0,
        flush: !_receivedFeed
            ? 0
            : isRefresh
            ? 6
            : 8,
        openEvent: openEvent,
        loginEvent: loginEvent,
        rawWindowType: RecommendationClient.rawWindowType(
          size.width,
          size.height,
        ),
        column: column,
      );
      if (isClosed ||
          !identical(account, Accounts.get(AccountType.recommend))) {
        return;
      }
      if (result case Success(:final response)) {
        // Advance with raw response cursors, including cards removed by filters.
        if (isRefresh || !_receivedFeed) _firstIdx = response.firstIdx;
        _lastIdx = response.lastIdx ?? _lastIdx;
        _receivedFeed = true;
        final previous = loadingState.value.dataOrNull ?? [];
        final fresh = response.items;
        final seen = <String>{};
        List merge(Iterable values) => [
          for (final item in values)
            if (seen.add(
              '${(item as BaseRcmdVideoItemModel).goto}:${item.param ?? item.aid}',
            ))
              item,
        ];
        if (isRefresh) {
          final items = merge(fresh);
          lastRefreshAt = null;
          if (enableSaveLastData) {
            final old = merge(
              previous.length > 200 ? previous.take(50) : previous,
            );
            if (savedRcmdTip && old.isNotEmpty) lastRefreshAt = items.length;
            items.addAll(old);
          }
          loadingState.value = Success(items);
        } else {
          final items = merge([...previous, ...fresh]);
          previous
            ..clear()
            ..addAll(items);
          if (loadingState.value is Success) {
            loadingState.refresh();
          } else {
            loadingState.value = Success(previous);
          }
        }
      } else if (loadingState.value is! Success || !enableSaveLastData) {
        if (isRefresh) loadingState.value = result as Error;
      }
    } catch (_) {
      if (!isClosed &&
          identical(account, Accounts.get(AccountType.recommend)) &&
          loadingState.value is! Success) {
        loadingState.value = const Error('推荐加载失败，请重试');
      }
    } finally {
      isLoading = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) _openEvent = 'hot';
  }

  @override
  void onClose() {
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }

  @override
  bool handleError(String? errMsg) {
    return enableSaveLastData;
  }

  @override
  void handleListResponse(List dataList) {
    if (enableSaveLastData && page == 0) {
      if (loadingState.value case Success(:final response)) {
        if (response != null && response.isNotEmpty) {
          if (savedRcmdTip) {
            lastRefreshAt = dataList.length;
          }
          if (response.length > 200) {
            dataList.addAll(response.take(50));
          } else {
            dataList.addAll(response);
          }
        }
      }
    }
  }

  @override
  Future<void> onRefresh() {
    if (isLoading) return Future.value();
    page = 0;
    isEnd = false;
    return queryData();
  }
}
