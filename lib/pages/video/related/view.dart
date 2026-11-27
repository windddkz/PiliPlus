import 'package:PiliPlus/common/widgets/sliver_content_transition.dart';
import 'package:PiliPlus/common/widgets/video_preload_scope.dart';

import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/accounts.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_h.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/pages/video/related/controller.dart';
import 'package:PiliPlus/utils/extension/get_ext.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class RelatedVideoPanel extends StatefulWidget {
  const RelatedVideoPanel({super.key, required this.heroTag});
  final String heroTag;
  @override
  State<RelatedVideoPanel> createState() => _RelatedVideoPanelState();
}

class _RelatedVideoPanelState extends State<RelatedVideoPanel> with GridMixin {
  late final RelatedController _relatedController = Get.putOrFind(
    () => RelatedController(
      bvid: Get.arguments['bvid'],
      context: Get.arguments['recommendationContext'] ?? const {},
    ),
    tag: widget.heroTag,
  );

  (String, int)? _requestedPage;

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.only(top: 7, bottom: 100),
      sliver: Obx(() => _buildBody(_relatedController.loadingState.value)),
    );
  }

  Widget _buildBody(LoadingState<List<HotVideoItemModel>?> loadingState) {
    return VideoPreloadScope(
      listEntry: (widget.heroTag, _relatedController.bvid, Accounts.video),
      candidates: [
        for (final item in loadingState.dataOrNull ?? <HotVideoItemModel>[])
          if (item.cid != null &&
              item.cid! > 0 &&
              (item.bvid != null || item.aid != null))
            (bvid: item.bvid ?? IdUtils.av2bv(item.aid!), cid: item.cid!)
          else
            null,
      ],
      gridDelegate: gridDelegate,
      child: SliverContentTransition(
        scene: loadingState.dataOrNull ?? loadingState.runtimeType,
        child: switch (loadingState) {
          // Keep loading shimmer from competing with player startup.
          Loading() => TickerMode(enabled: false, child: gridSkeleton),
          Success(:final response) => SliverMainAxisGroup(
            slivers: [
              if (response != null && response.isNotEmpty)
                SliverGrid.builder(
                  gridDelegate: gridDelegate,
                  itemBuilder: (context, index) {
                    final page = (_relatedController.bvid, response.length);
                    if (_requestedPage != page &&
                        index >= response.length - 3 &&
                        !_relatedController.isEnd &&
                        !_relatedController.isLoading &&
                        _relatedController.loadMoreError == null) {
                      _requestedPage = page;
                      WidgetsBinding.instance.addPostFrameCallback((_) {
                        if (mounted && _relatedController.bvid == page.$1) {
                          _relatedController.onLoadMore();
                        }
                      });
                    }
                    return VideoCardH(
                      videoItem: response[index],
                      onRemove: () => _relatedController.loadingState
                        ..value.data!.removeAt(index)
                        ..refresh(),
                    );
                  },
                  itemCount: response.length,
                ),
              if (!_relatedController.isEnd)
                SliverToBoxAdapter(
                  child: Center(
                    child: TextButton(
                      onPressed: _relatedController.isLoading
                          ? null
                          : _relatedController.onLoadMore,
                      child: Text(
                        _relatedController.isLoading
                            ? '加载中…'
                            : _relatedController.loadMoreError ?? '加载更多推荐',
                      ),
                    ),
                  ),
                ),
            ],
          ),
          Error(:final errMsg) => HttpError(
            errMsg: errMsg,
            onReload: _relatedController.onReload,
          ),
        },
      ),
    );
  }
}
