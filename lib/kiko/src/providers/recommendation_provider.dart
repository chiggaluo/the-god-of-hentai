import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/work.dart';
import '../services/kikoeru_api_service.dart' hide kikoeruApiServiceProvider;
import 'asmr_family_cache_provider.dart';
import 'auth_provider.dart';
import 'local_marks_provider.dart';
import 'work_selection_provider.dart';

class RecommendationState {
  final List<Work> recommendations;
  final bool isLoading;
  final String? error;

  const RecommendationState({
    this.recommendations = const [],
    this.isLoading = false,
    this.error,
  });

  RecommendationState copyWith({
    List<Work>? recommendations,
    bool? isLoading,
    String? error,
  }) {
    return RecommendationState(
      recommendations: recommendations ?? this.recommendations,
      isLoading: isLoading ?? this.isLoading,
      error: error,
    );
  }
}

final _random = Random();

class RecommendationNotifier extends StateNotifier<RecommendationState> {
  final Ref ref;
  final int workId;

  RecommendationNotifier(this.ref, this.workId)
      : super(const RecommendationState());

  /// 加载推荐作品。
  ///
  /// 过滤「已挑选 / 已收藏 / 同作品其它语言版本」时只读本地缓存索引，
  /// 不再对每个候选作品逐个请求详情接口，避免详情页打开时卡顿。
  Future<void> loadRecommendations(Work work) async {
    if (state.isLoading) return;
    state = state.copyWith(isLoading: true, error: null);

    try {
      final apiService = ref.read(kikoeruApiServiceProvider);
      final selectionNotifier = ref.read(workSelectionProvider.notifier);
      final searchTags = _selectSearchTags(work.tags ?? []);

      // 播放列表状态、本地家族缓存、当前作品详情与标签搜索并行加载。
      final selectionFuture = () async {
        try {
          await selectionNotifier.ensureLoaded().timeout(
            const Duration(seconds: 5),
          );
        } catch (_) {
          // 歌单加载失败或超时仍按本地标记 / 本地缓存过滤。
        }
      }();
      final familyCacheFuture = ref
          .read(asmrFamilyCacheProvider.notifier)
          .load()
          .timeout(const Duration(seconds: 3), onTimeout: () {});
      final currentDetailFuture = () async {
        if ((work.otherLanguageEditions ?? const []).isNotEmpty) {
          selectionNotifier.registerWorkFamily(work);
          return work;
        }
        try {
          final json = await apiService
              .getWork(work.id)
              .timeout(const Duration(seconds: 5));
          final detail = Work.fromJson(json);
          selectionNotifier.registerWorkFamily(detail);
          return detail;
        } catch (_) {
          return work;
        }
      }();

      List<Work> allCandidates = [];

      // 1. 按标签搜索（并行）
      if (searchTags.isNotEmpty) {
        final tagFutures = searchTags.map((tag) => _fetchWorksByTag(
              apiService,
              tag.id,
            ));
        final results = await Future.wait(
          tagFutures,
          eagerError: false,
        );
        for (final works in results) {
          allCandidates.addAll(works);
        }
      }

      // 2. 如果标签搜索结果不足，fallback 到同声优搜索
      if (allCandidates.length < 5 && work.vas != null && work.vas!.isNotEmpty) {
        final va = work.vas!.first;
        final vaWorks = await _fetchWorksByVa(apiService, va.id);
        allCandidates.addAll(vaWorks);
      }

      // 3. 去重，排除当前作品
      final seen = <int>{};
      final unique = <Work>[];
      for (final w in allCandidates) {
        if (w.id != work.id && seen.add(w.id)) {
          unique.add(w);
        }
      }

      // 4. 按相关度排序（加入随机扰动）
      final currentTagIds = work.tags?.map((t) => t.id).toSet() ?? {};
      unique.sort((a, b) {
        final scoreA = _relevanceScore(a, currentTagIds);
        final scoreB = _relevanceScore(b, currentTagIds);
        return scoreB.compareTo(scoreA); // 降序
      });

      // 5. 等本地索引与当前作品详情就绪后，纯本地过滤，不再逐部请求详情。
      await Future.wait([selectionFuture, familyCacheFuture]);
      final currentDetail = await currentDetailFuture;
      final marks = ref.read(localMarksProvider);
      final selection = ref.read(workSelectionProvider);
      final familyCache = ref.read(asmrFamilyCacheProvider);

      final currentFamilyIds = <int>{
        currentDetail.id,
        work.id,
        ...familyCache.familyIdsFor(currentDetail.id),
        for (final e in currentDetail.otherLanguageEditions ?? const []) e.id,
      };
      final currentFamilySids = <String>{
        for (final id in [
          currentDetail.sourceId,
          work.sourceId,
          for (final e in currentDetail.otherLanguageEditions ?? const [])
            e.sourceId,
        ])
          if (WorkSelectionNotifier.normalizeSourceId(id).isNotEmpty)
            WorkSelectionNotifier.normalizeSourceId(id),
      };
      final currentTitleKey = WorkSelectionNotifier.familyTitleKey(
        currentDetail.title,
      );

      final filtered = <Work>[];
      for (final candidate in unique) {
        // 已同步到本地的收藏 / 播放列表（含同作品其它语言 RJ 号）。
        if (familyCache.matchesWork(candidate)) continue;

        final candidateSid = WorkSelectionNotifier.normalizeSourceId(
          candidate.sourceId,
        );
        if (candidateSid.isNotEmpty &&
            currentFamilySids.contains(candidateSid)) {
          continue;
        }
        final candidateTitleKey = WorkSelectionNotifier.familyTitleKey(
          candidate.title,
        );
        if (candidateTitleKey.isNotEmpty &&
            candidateTitleKey == currentTitleKey) {
          continue;
        }
        final editions = candidate.otherLanguageEditions ?? const [];
        if (editions.any((e) {
          final esid = WorkSelectionNotifier.normalizeSourceId(e.sourceId);
          return currentFamilyIds.contains(e.id) ||
              (esid.isNotEmpty && currentFamilySids.contains(esid));
        })) {
          continue;
        }

        // 当前会话里新产生的标记 / 评分 / 播放列表状态。
        if (isAsmrWorkSelected(candidate, marks, selection)) continue;
        filtered.add(candidate);
      }

      // 6. 随机打乱后取 20
      filtered.shuffle(_random);
      final recommendations = filtered.take(20).toList();

      state = RecommendationState(recommendations: recommendations);
    } catch (e) {
      state = RecommendationState(error: e.toString());
    }
  }

  /// 选取最具区分力的标签（最多 3 个，优先小众标签，带随机性）
  List<Tag> _selectSearchTags(List<Tag> allTags) {
    if (allTags.isEmpty) return [];

    // 按名称长度排序：名称越长通常越具体
    final sorted = List<Tag>.from(allTags);
    sorted.sort((a, b) => b.name.length.compareTo(a.name.length));

    // 从前 6 个候选中随机选 3 个，增加多样性
    final candidates = sorted.take(6).toList()..shuffle(_random);
    return candidates.take(3).toList();
  }

  /// 计算相关度评分
  double _relevanceScore(Work candidate, Set<int> currentTagIds) {
    final candidateTagIds = candidate.tags?.map((t) => t.id).toSet() ?? {};
    final commonTags = currentTagIds.intersection(candidateTagIds).length;
    final rating = candidate.rateAverage ?? 0;
    return commonTags * 10.0 + rating * 2.0;
  }

  /// 获取标签最相关的作品（仅请求20条，按评分排序）
  Future<List<Work>> _fetchWorksByTag(
    KikoeruApiService api,
    int tagId,
  ) async {
    try {
      final data = await api.getWorksByTag(
        tagId: tagId,
        page: 1,
        pageSize: 20,
        order: 'rate_average_2dp',
        sort: 'desc',
      );
      return _parseWorks(data);
    } catch (e) {
      return [];
    }
  }

  /// 获取声优相关作品
  Future<List<Work>> _fetchWorksByVa(
    KikoeruApiService api,
    String vaId,
  ) async {
    try {
      final data = await api.getWorksByVa(
        vaId: vaId,
        page: 1,
        pageSize: 20,
        order: 'rate_average_2dp',
        sort: 'desc',
      );
      return _parseWorks(data);
    } catch (e) {
      return [];
    }
  }

  /// 解析 API 响应中的 works 列表
  List<Work> _parseWorks(Map<String, dynamic> data) {
    final worksList = data['works'];
    if (worksList is List) {
      return worksList.map((json) => Work.fromJson(json)).toList();
    }
    return [];
  }
}

/// 按 workId 区分的推荐 Provider（自动缓存）
final recommendationProvider = StateNotifierProvider.family<
    RecommendationNotifier, RecommendationState, int>(
  (ref, workId) => RecommendationNotifier(ref, workId),
);
