import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/recommendation_client.dart';
import 'package:PiliPlus/http/related_recommendation.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/common/account_type.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:PiliPlus/utils/accounts.dart';

class RelatedController
    extends CommonListController<List<HotVideoItemModel>?, HotVideoItemModel> {
  RelatedController({
    required String bvid,
    this.autoQuery = true,
    Map<String, String> context = const {},
  }) : _bvid = bvid,
       _context = context;
  String _bvid;
  Map<String, String> _context;
  String get bvid => _bvid;
  set bvid(String value) {
    if (_bvid != value) _context = const {};
    _bvid = value;
  }

  final bool autoQuery;
  int _request = 0;
  String? _loadingBvid;
  String? _sourceBvid;
  String? _next;
  Object? _account;
  String _session = RecommendationClient.newSession();
  bool usingWebFallback = false;
  String? loadMoreError;

  @override
  void onInit() {
    super.onInit();
    if (autoQuery) queryData();
  }

  @override
  Future<LoadingState<List<HotVideoItemModel>?>> customGetData() =>
      VideoHttp.relatedVideoList(bvid: bvid);

  @override
  Future<void> onRefresh() => queryData();

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isClosed || (isLoading && _loadingBvid == bvid)) return;
    final account = Accounts.get(AccountType.recommend);
    if (_sourceBvid != bvid || !identical(_account, account)) isRefresh = true;
    if (!isRefresh && (isEnd || _next == null || _next!.isEmpty)) return;
    final request = ++_request;
    final source = _loadingBvid = bvid;
    isLoading = true;
    loadMoreError = null;
    if (isRefresh) {
      _session = RecommendationClient.newSession();
      _next = null;
      isEnd = false;
      usingWebFallback = false;
      if (_sourceBvid != source || !identical(_account, account)) {
        loadingState.value = LoadingState.loading();
      }
      _sourceBvid = source;
      _account = account;
    }
    bool current() =>
        !isClosed &&
        request == _request &&
        source == bvid &&
        identical(account, Accounts.get(AccountType.recommend));
    try {
      final result = await RelatedRecommendation.fetch(
        bvid: source,
        session: _session,
        account: account,
        next: isRefresh ? null : _next,
        context: _context,
      );
      if (!current()) return;
      if (result case Success(:final response)) {
        final items = isRefresh
            ? <HotVideoItemModel>[]
            : loadingState.value.dataOrNull ?? <HotVideoItemModel>[];
        final seen = items.map((item) => item.bvid).toSet();
        items.addAll(response.items.where((item) => seen.add(item.bvid)));
        isEnd = response.next.isEmpty || response.next == _next;
        _next = response.next;
        loadingState.value = Success(items);
      } else if (isRefresh) {
        // Keep recommendations usable if the APP service rejects this client.
        final fallback = await customGetData();
        if (!current()) return;
        usingWebFallback = true;
        isEnd = true;
        loadingState.value = fallback;
      } else {
        loadMoreError = '推荐加载失败，点击重试';
      }
    } catch (_) {
      if (current()) {
        if (isRefresh) {
          loadingState.value = const Error('推荐加载失败，请重试');
        } else {
          loadMoreError = '推荐加载失败，点击重试';
        }
      }
    } finally {
      if (request == _request) {
        isLoading = false;
        _loadingBvid = null;
        if (!isClosed) loadingState.refresh();
      }
    }
  }
}
