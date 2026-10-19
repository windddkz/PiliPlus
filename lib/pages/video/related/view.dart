import 'package:PiliPlus/common/widgets/sliver_content_transition.dart';
import 'package:PiliPlus/common/widgets/video_preload_scope.dart';

import 'package:PiliPlus/utils/id_utils.dart';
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
    RelatedController.new,
    tag: widget.heroTag,
  );

  @override
  Widget build(BuildContext context) {
    return SliverPadding(
      padding: const EdgeInsets.only(top: 7, bottom: 100),
      sliver: Obx(() => _buildBody(_relatedController.loadingState.value)),
    );
  }

  Widget _buildBody(LoadingState<List<HotVideoItemModel>?> loadingState) {
    return SliverContentTransition(
      scene: loadingState.dataOrNull ?? loadingState.runtimeType,
      child: switch (loadingState) {
        Loading() => gridSkeleton,
        Success(:final response) =>
          response != null && response.isNotEmpty
              ? VideoPreloadScope(
                  candidates: [
                    for (final item in response)
                      if (item.cid != null &&
                          item.cid! > 0 &&
                          (item.bvid != null || item.aid != null))
                        (
                          bvid: item.bvid ?? IdUtils.av2bv(item.aid!),
                          cid: item.cid!,
                        )
                      else
                        null,
                  ],
                  gridDelegate: gridDelegate,
                  child: SliverGrid.builder(
                    gridDelegate: gridDelegate,
                    itemBuilder: (context, index) {
                      return VideoCardH(
                        videoItem: response[index],
                        onRemove: () => _relatedController.loadingState
                          ..value.data!.removeAt(index)
                          ..refresh(),
                      );
                    },
                    itemCount: response.length,
                  ),
                )
              : const SliverToBoxAdapter(),
        Error(:final errMsg) => HttpError(
          errMsg: errMsg,
          onReload: _relatedController.onReload,
        ),
      },
    );
  }
}
