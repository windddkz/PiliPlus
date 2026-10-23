import 'package:PiliPlus/grpc/bilibili/app/archive/middleware/v1.pb.dart';
import 'package:PiliPlus/grpc/bilibili/app/viewunite/common.pb.dart' as common;
import 'package:PiliPlus/grpc/bilibili/app/viewunite/v1.pb.dart';
import 'package:PiliPlus/grpc/bilibili/pagination.pb.dart';
import 'package:PiliPlus/grpc/grpc_req.dart';
import 'package:PiliPlus/grpc/url.dart';
import 'package:PiliPlus/http/loading_state.dart';
import 'package:PiliPlus/http/recommendation_client.dart';
import 'package:PiliPlus/models/model_hot_video_item.dart';
import 'package:PiliPlus/utils/accounts/account.dart';
import 'package:PiliPlus/utils/global_data.dart';
import 'package:PiliPlus/utils/id_utils.dart';
import 'package:PiliPlus/utils/recommend_filter.dart';
import 'package:fixnum/fixnum.dart';

class RelatedRecommendationPage {
  final List<HotVideoItemModel> items;
  final String next;
  const RelatedRecommendationPage(this.items, this.next);
}

abstract final class RelatedRecommendation {
  static Future<LoadingState<RelatedRecommendationPage>> fetch({
    required String bvid,
    required String session,
    required Account account,
    String? next,
    Map<String, String> context = const {},
  }) async {
    final client = await RecommendationClient.prepare(
      session,
      grpc: true,
      account: account,
    );
    final player = PlayerArgs(
      qn: Int64(32),
      fnval: Int64(4048),
      forceHost: Int64(2),
      fnver: Int64.ZERO,
    );
    if (next == null) {
      final result = await GrpcReq.request(
        GrpcUrl.view,
        ViewReq(
          aid: Int64(IdUtils.bv2av(bvid)),
          bvid: bvid,
          from: context['from'],
          fromSpmid: context['from_spmid'],
          spmid: 'main.ugc-video-detail.0.0',
          trackId: context['trackid'],
          sessionId: session,
          playerArgs: player,
        ),
        ViewReply.fromBuffer,
        requestOptions: client.options,
      );
      if (result case Success(:final response)) {
        for (final tab in response.tab.tabModule) {
          for (final module in tab.introduction.modules) {
            if (module.hasRelates()) {
              final relates = module.relates;
              return Success(
                RelatedRecommendationPage(
                  parseCards(relates.cards),
                  relates.config.canLoadMore
                      ? relates.config.pagination.next
                      : '',
                ),
              );
            }
          }
        }
        // Some responses omit the module; the APP feed also accepts an empty cursor.
        return fetch(
          bvid: bvid,
          session: session,
          account: account,
          next: '',
          context: context,
        );
      }
      return result as Error;
    }
    final result = await GrpcReq.request(
      GrpcUrl.relatesFeed,
      RelatesFeedReq(
        aid: Int64(IdUtils.bv2av(bvid)),
        bvid: bvid,
        from: context['from'],
        fromSpmid: context['from_spmid'],
        spmid: 'main.ugc-video-detail.0.0',
        fromTrackId: context['trackid'],
        sessionId: session,
        playerArgs: player,
        pagination: Pagination(next: next),
      ),
      RelatesFeedReply.fromBuffer,
      requestOptions: client.options,
    );
    if (result case Success(:final response)) {
      return Success(
        RelatedRecommendationPage(
          parseCards(response.relates),
          response.pagination.next,
        ),
      );
    }
    return result as Error;
  }

  static List<HotVideoItemModel> parseCards(Iterable<common.RelateCard> cards) {
    final result = <HotVideoItemModel>[];
    final seen = <int>{};
    for (final card in cards) {
      // Accept only playable archive cards; CM stock can accompany an AV card.
      if (card.relateCardType != common.RelateCardType.AV ||
          !card.hasAv() ||
          card.hasCmStock()) {
        continue;
      }
      final basic = card.basicInfo;
      final av = card.av;
      final aid = basic.id.toInt();
      if (aid <= 0 ||
          av.cid <= Int64.ZERO ||
          !seen.add(aid) ||
          GlobalData().blackMids.contains(basic.author.mid.toInt())) {
        continue;
      }
      final item = HotVideoItemModel.fromJson({
        'aid': aid,
        'cid': av.cid.toInt(),
        'bvid': IdUtils.av2bv(aid),
        'title': basic.title,
        'pic': basic.cover,
        'duration': av.duration.toInt(),
        'owner': {
          'mid': basic.author.mid.toInt(),
          'name': basic.author.title,
          'face': basic.author.face,
        },
        'stat': {
          'view': av.stat.vt.value.toInt(),
          'danmaku': av.stat.danmaku.value.toInt(),
          'like': av.stat.hasLike() ? av.stat.like.toInt() : null,
        },
        'dimension': {
          'width': av.dimension.width.toInt(),
          'height': av.dimension.height.toInt(),
          'rotate': av.dimension.rotate.toInt(),
        },
      });
      final uri = Uri.tryParse(av.jumpUrl.isNotEmpty ? av.jumpUrl : basic.uri);
      item.recommendationContext = {
        ...?uri?.queryParameters,
        if (basic.from.isNotEmpty) 'from': basic.from,
        'from_spmid': 'main.ugc-video-detail.0.0',
        'trackid': basic.trackId,
      };
      if (!RecommendFilter.applyFilterToRelatedVideos ||
          !RecommendFilter.filterAll(item)) {
        result.add(item);
      }
    }
    return result;
  }
}
