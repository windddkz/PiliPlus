import 'dart:async';

import 'package:PiliPlus/common/widgets/sliver_content_transition.dart';
import 'package:PiliPlus/common/widgets/video_preload_scope.dart';

import 'package:PiliPlus/common/skeleton/video_card_v.dart';
import 'package:PiliPlus/common/sliver_single_child_delegate.dart';
import 'package:PiliPlus/common/style.dart';
import 'package:PiliPlus/common/widgets/flutter/refresh_indicator.dart';
import 'package:PiliPlus/common/widgets/loading_widget/http_error.dart';
import 'package:PiliPlus/common/widgets/video_card/video_card_v.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/preload_queue.dart';
import 'package:PiliPlus/http/video.dart';
import 'package:PiliPlus/models/model_rec_video_item.dart';
import 'package:PiliPlus/pages/home/controller.dart';
import 'package:PiliPlus/pages/main/controller.dart';
import 'package:PiliPlus/pages/rcmd/controller.dart';
import 'package:PiliPlus/utils/grid.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/storage_pref.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

class RcmdPage extends StatefulWidget {
  const RcmdPage({super.key});

  @override
  State<RcmdPage> createState() => _RcmdPageState();
}

class _RcmdPageState extends State<RcmdPage>
    with AutomaticKeepAliveClientMixin {
  final controller = Get.put(RcmdController());
  bool get _canPrefetch {
    if (!mounted ||
        !VideoHttp.prefetchEnabled ||
        !controller.scrollController.hasClients ||
        controller.scrollController.position.isScrollingNotifier.value ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return false;
    }
    final main = Get.find<MainController>();
    final home = Get.find<HomeController>();
    return main.navigationBars[main.selectedIndex.value] == .home &&
        !home.tabController.indexIsChanging &&
        home.tabs[home.tabController.index] == .rcmd;
  }

  static PreloadCandidate? _candidate(dynamic item) {
    if (item is! BaseRcmdVideoItemModel ||
        item.goto != 'av' ||
        (item.cid ?? 0) <= 0 ||
        (item.bvid == null && item.aid == null)) {
      return null;
    }
    return (bvid: item.bvid ?? IdUtils.av2bv(item.aid!), cid: item.cid!);
  }

  Future<void> _refresh() async {
    final previous = controller.loadingState.value;
    await controller.onRefresh();
    final state = controller.loadingState.value;
    final items = state.dataOrNull;
    if (mounted &&
        VideoHttp.prefetchEnabled &&
        !identical(previous, state) &&
        items != null &&
        items.isNotEmpty) {
      unawaited(_primeRefreshedRow(items));
    }
  }

  Future<void> _primeRefreshedRow(List<dynamic> items) async {
    if (!await VideoHttp.preloadOnWifi() ||
        !mounted ||
        !_canPrefetch ||
        !identical(items, controller.loadingState.value.dataOrNull) ||
        ModalRoute.of(context)?.isCurrent != true ||
        !TickerMode.valuesOf(context).enabled ||
        controller.scrollController.position.extentBefore != 0) {
      return;
    }
    VideoHttp.primeHomeAddresses(
      items.take(controller.column).map(_candidate).nonNulls,
    );
  }

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    controller.column =
        ((MediaQuery.sizeOf(context).width - 2 * Style.safeSpace) /
                (Pref.recommendCardWidth + Style.cardSpace))
            .ceil()
            .clamp(1, 2);
    final colorScheme = ColorScheme.of(context);
    return Container(
      clipBehavior: .hardEdge,
      margin: const .symmetric(horizontal: Style.safeSpace),
      decoration: const BoxDecoration(borderRadius: Style.mdRadius),
      child: refreshIndicator(
        onRefresh: _refresh,
        child: CustomScrollView(
          controller: controller.scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          slivers: [
            SliverPadding(
              padding: const .only(top: Style.cardSpace, bottom: 100),
              sliver: Obx(
                () => _buildBody(colorScheme, controller.loadingState.value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  late final gridDelegate = SliverGridDelegateWithExtentAndRatio(
    mainAxisSpacing: Style.cardSpace,
    crossAxisSpacing: Style.cardSpace,
    maxCrossAxisExtent: Pref.recommendCardWidth,
    childAspectRatio: Style.aspectRatio,
    mainAxisExtent: MediaQuery.textScalerOf(context).scale(90),
  );

  Widget _buildBody(
    ColorScheme colorScheme,
    LoadingState<List<dynamic>?> loadingState,
  ) {
    final items = loadingState.dataOrNull ?? const [];
    return VideoPreloadScope(
      primeFreshGrid: true,
      isActive: () => items.isNotEmpty && _canPrefetch,
      activity: Listenable.merge([
        Get.find<HomeController>().tabController,
        Get.find<MainController>().controller as Listenable,
      ]),
      separator: controller.lastRefreshAt,
      candidates: [for (final item in items) _candidate(item)],
      gridDelegate: gridDelegate,
      child: SliverContentTransition(
        scene: loadingState.dataOrNull ?? loadingState.runtimeType,
        child: switch (loadingState) {
          Loading() => _buildSkeleton,
          Success(:final response) =>
            response != null && response.isNotEmpty
                ? SliverGrid.builder(
                    gridDelegate: gridDelegate,
                    itemBuilder: (context, index) {
                      if (index == response.length - 1) {
                        controller.onLoadMore();
                      }
                      if (controller.lastRefreshAt != null) {
                        if (controller.lastRefreshAt == index) {
                          return GestureDetector(
                            onTap: () => controller
                              ..animateToTop()
                              ..onRefresh(),
                            child: Card(
                              child: Container(
                                alignment: Alignment.center,
                                padding: const .symmetric(horizontal: 10),
                                child: Text(
                                  '上次看到这里\n点击刷新',
                                  textAlign: .center,
                                  style: TextStyle(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }
                        final actualIndex = index > controller.lastRefreshAt!
                            ? index - 1
                            : index;
                        return VideoCardV(
                          videoItem: response[actualIndex],
                          onRemove: () {
                            if (controller.lastRefreshAt != null &&
                                actualIndex < controller.lastRefreshAt!) {
                              controller.lastRefreshAt =
                                  controller.lastRefreshAt! - 1;
                            }
                            controller.loadingState
                              ..value.data!.removeAt(actualIndex)
                              ..refresh();
                          },
                        );
                      } else {
                        return VideoCardV(
                          videoItem: response[index],
                          onRemove: () => controller.loadingState
                            ..value.data!.removeAt(index)
                            ..refresh(),
                        );
                      }
                    },
                    itemCount: controller.lastRefreshAt != null
                        ? response.length + 1
                        : response.length,
                  )
                : HttpError(onReload: controller.onReload),
          Error(:final errMsg) => HttpError(
            errMsg: errMsg,
            onReload: controller.onReload,
          ),
        },
      ),
    );
  }

  Widget get _buildSkeleton => SliverGrid(
    gridDelegate: gridDelegate,
    delegate: const SliverSingleChildDelegate(
      count: 10,
      child: VideoCardVSkeleton(),
    ),
  );
}
