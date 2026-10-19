import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/pages/common/common_list_controller.dart';
import 'package:get/get.dart';

class RelatedController
    extends CommonListController<List<HotVideoItemModel>?, HotVideoItemModel> {
  RelatedController({this.autoQuery = true});
  String bvid = Get.arguments['bvid'];
  final bool autoQuery;
  int _request = 0;
  String? _loadingBvid;

  @override
  void onInit() {
    super.onInit();
    if (autoQuery) {
      queryData();
    }
  }

  @override
  Future<LoadingState<List<HotVideoItemModel>?>> customGetData() =>
      VideoHttp.relatedVideoList(bvid: bvid);

  @override
  Future<void> queryData([bool isRefresh = true]) async {
    if (isClosed || (isLoading && _loadingBvid == bvid)) return;
    final request = ++_request;
    final source = _loadingBvid = bvid;
    isLoading = true;
    try {
      final result = await customGetData();
      // The endpoint returns a whole list; a video switch supersedes that list.
      if (!isClosed && request == _request && source == bvid) {
        loadingState.value = result;
      }
    } finally {
      if (request == _request) {
        isLoading = false;
        _loadingBvid = null;
      }
    }
  }
}
