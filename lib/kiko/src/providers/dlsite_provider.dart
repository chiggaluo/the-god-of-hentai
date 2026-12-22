import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/dlsite_work.dart';
import '../services/dlsite_api_service.dart';
import '../services/dlsite_card_meta_cache.dart';
import '../services/dlsite_detail_cache.dart';
import '../utils/rj_code_utils.dart';

class DlsiteState {
  final List<DlsiteWork> works;
  final bool isLoading;
  final bool isLoadingMore;
  final String? error;
  final bool hasMore;
  final int loadedPages;
  final int hiddenCount;
  final int threshold;
  final bool hideUnknown;
  final bool gridView;
  final bool initialized;

  /// 上一次进入 DLsite 列表时看到的最新作品 ID；用于在列表里显示
  /// 「上次浏览到这里」分隔标记。
  final String? lastSeenWorkId;

  const DlsiteState({
    this.works = const [],
    this.isLoading = false,
    this.isLoadingMore = false,
    this.error,
    this.hasMore = true,
    this.loadedPages = 0,
    this.hiddenCount = 0,
    this.threshold = 25,
    this.hideUnknown = true,
    this.gridView = false,
    this.initialized = false,
    this.lastSeenWorkId,
  });

  /// 已抓取到的原始作品数（过滤前）。
  int get fetchedCount => works.length + hiddenCount;

  DlsiteState copyWith({
    List<DlsiteWork>? works,
    bool? isLoading,
    bool? isLoadingMore,
    String? error,
    bool? hasMore,
    int? loadedPages,
    int? hiddenCount,
    int? threshold,
    bool? hideUnknown,
    bool? gridView,
    bool? initialized,
    String? lastSeenWorkId,
    bool clearError = false,
  }) {
    return DlsiteState(
      works: works ?? this.works,
      isLoading: isLoading ?? this.isLoading,
      isLoadingMore: isLoadingMore ?? this.isLoadingMore,
      error: clearError ? null : (error ?? this.error),
      hasMore: hasMore ?? this.hasMore,
      loadedPages: loadedPages ?? this.loadedPages,
      hiddenCount: hiddenCount ?? this.hiddenCount,
      threshold: threshold ?? this.threshold,
      hideUnknown: hideUnknown ?? this.hideUnknown,
      gridView: gridView ?? this.gridView,
      initialized: initialized ?? this.initialized,
      lastSeenWorkId: lastSeenWorkId ?? this.lastSeenWorkId,
    );
  }
}

final dlsiteApiServiceProvider = Provider<DlsiteApiService>((ref) {
  return DlsiteApiService();
});

final dlsiteDetailCacheProvider = Provider<DlsiteDetailCache>((ref) {
  return DlsiteDetailCache();
});

final dlsiteCardMetaCacheProvider = Provider<DlsiteCardMetaCache>((ref) {
  return DlsiteCardMetaCache();
});

/// Japanese ASMR 列表卡片专用：只抓标题、社团、CV、类型标签。
final dlsiteCardMetaByIdProvider = FutureProvider.autoDispose
    .family<DlsiteCardMeta, String>((ref, rawId) {
      final id =
          RjCodeUtils.extract(rawId) ?? RjCodeUtils.normalizeInput(rawId);
      if (id == null) {
        return Future<DlsiteCardMeta>.error(StateError('无法识别 RJ 号：$rawId'));
      }
      return ref
          .watch(dlsiteCardMetaCacheProvider)
          .fetch(id, ref.watch(dlsiteApiServiceProvider));
    });

/// 按 RJ 号获取 DLsite 作品详情（带会话内缓存与并发限制）。
/// Japanese ASMR 的作品卡片和详情页复用这个 provider，把英文内容替换成 DLsite 内容。
final dlsiteDetailByIdProvider = FutureProvider.autoDispose
    .family<DlsiteWorkDetail, String>((ref, rawId) {
      final id =
          RjCodeUtils.extract(rawId) ?? RjCodeUtils.normalizeInput(rawId);
      if (id == null) {
        return Future<DlsiteWorkDetail>.error(StateError('无法识别 RJ 号：$rawId'));
      }
      return ref
          .watch(dlsiteDetailCacheProvider)
          .fetch(id, ref.watch(dlsiteApiServiceProvider));
    });

final dlsiteWorkDetailProvider = FutureProvider.autoDispose
    .family<DlsiteWorkDetail, String>((ref, url) {
      return ref.watch(dlsiteApiServiceProvider).fetchWorkDetail(url);
    });

final dlsiteGameApiServiceProvider = Provider<DlsiteApiService>((ref) {
  return DlsiteApiService(catalog: DlsiteCatalog.game);
});

/// GAL 游戏详情：和音声详情共用同一套抓取/翻译/缓存逻辑，但走游戏自己的
/// DLsite 服务实例，确保列表与详情使用相同的线路状态和请求配置。
final dlsiteGameWorkDetailProvider = FutureProvider.autoDispose
    .family<DlsiteWorkDetail, String>((ref, url) {
      return ref.watch(dlsiteGameApiServiceProvider).fetchWorkDetail(url);
    });

final dlsiteBrowseProvider =
    StateNotifierProvider<DlsiteBrowseNotifier, DlsiteState>((ref) {
      return DlsiteBrowseNotifier(ref.read(dlsiteApiServiceProvider));
    });

/// 第 4 个主页来源：DLsite「ゲーム」作品一覧。
/// 与音声页共用抓取/过滤逻辑，但使用游戏列表地址、独立状态和独立设置键，
/// 两边的销量下限、显示方式和「上次浏览到这里」标记互不干扰。
final dlsiteGameBrowseProvider =
    StateNotifierProvider<DlsiteBrowseNotifier, DlsiteState>((ref) {
      return DlsiteBrowseNotifier(
        ref.read(dlsiteGameApiServiceProvider),
        prefsPrefix: 'dlsite_game',
      );
    });

class DlsiteBrowseNotifier extends StateNotifier<DlsiteState> {
  DlsiteBrowseNotifier(this._api, {String prefsPrefix = 'dlsite'})
    : _prefsPrefix = prefsPrefix,
      super(const DlsiteState());

  static const _thresholdKey = 'min_sales';
  static const _hideUnknownKey = 'hide_unknown_sales';
  static const _gridViewKey = 'grid_view';
  static const _lastSeenKey = 'last_seen_work_id';

  final DlsiteApiService _api;
  final String _prefsPrefix;
  final List<DlsiteWork> _rawWorks = [];
  int _nextPage = 1;
  bool _disposed = false;

  String _key(String suffix) => '${_prefsPrefix}_$suffix';

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  Future<void> loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (_disposed) return;
    final threshold = prefs.getInt(_key(_thresholdKey)) ?? 25;
    final hideUnknown = prefs.getBool(_key(_hideUnknownKey)) ?? true;
    final gridView = prefs.getBool(_key(_gridViewKey)) ?? false;
    final savedMarker = prefs.getString(_key(_lastSeenKey));
    state = state.copyWith(
      threshold: threshold,
      hideUnknown: hideUnknown,
      gridView: gridView,
      // 只在本次进入页面时读取一次；同一会话里下拉刷新继续保留旧标记，
      // 避免刚看到提醒就被自己刷新覆盖掉。
      lastSeenWorkId: state.lastSeenWorkId ?? savedMarker,
    );
    _refilter();
  }

  Future<void> setThreshold(int value) async {
    final threshold = value.clamp(0, 1000000);
    state = state.copyWith(threshold: threshold);
    _refilter();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_key(_thresholdKey), threshold);
  }

  Future<void> setHideUnknown(bool value) async {
    state = state.copyWith(hideUnknown: value);
    _refilter();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(_hideUnknownKey), value);
  }

  Future<void> setGridView(bool value) async {
    if (state.gridView == value) return;
    state = state.copyWith(gridView: value);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_key(_gridViewKey), value);
  }

  bool _shouldShow(DlsiteWork work) {
    // 0 表示关闭销量过滤。
    if (state.threshold <= 0) return true;
    final sales = work.sales;
    if (sales == null) return !state.hideUnknown;
    return sales >= state.threshold;
  }

  void _refilter() {
    final visible = _rawWorks.where(_shouldShow).toList(growable: false);
    state = state.copyWith(
      works: visible,
      hiddenCount: _rawWorks.length - visible.length,
    );
  }

  /// 只抓取一页（100 条），再在本地按销量过滤。不在后台偷偷补抓多页。
  Future<void> refresh() async {
    if (state.isLoading) return;
    final hadData = _rawWorks.isNotEmpty || state.works.isNotEmpty;
    state = state.copyWith(
      isLoading: true,
      clearError: true,
      initialized: true,
    );

    try {
      await loadSettings();
      if (_disposed) return;

      // 首次进入且当前没有内容时，先用磁盘/内存里的旧页面缓存立刻铺出列表；
      // 网络刷新继续在后台进行，这样即使缓存过了 3 分钟新鲜期也不会一直转圈。
      if (!hadData) {
        final cached = await _api.peekCachedPage(1);
        if (_disposed) return;
        if (cached != null && cached.works.isNotEmpty) {
          _rawWorks
            ..clear()
            ..addAll(cached.works);
          _nextPage = 2;
          final visible = _rawWorks.where(_shouldShow).toList(growable: false);
          state = state.copyWith(
            works: visible,
            hasMore: cached.hasNextPage,
            loadedPages: 1,
            hiddenCount: _rawWorks.length - visible.length,
          );
        }
      }

      final result = await _api.fetchPage(1);
      if (_disposed) return;
      _rawWorks.clear();
      _nextPage = 1;
      _appendRaw(result.works);
      _nextPage++;
      // 把这次看到的最新作品记下来，作为下次进入列表时的「上次浏览到这里」标记。
      if (_rawWorks.isNotEmpty) {
        final newestId = _rawWorks.first.id;
        if (newestId.isNotEmpty) {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(_key(_lastSeenKey), newestId);
        }
      }
      if (_disposed) return;

      final visible = _rawWorks.where(_shouldShow).toList(growable: false);
      state = state.copyWith(
        works: visible,
        isLoading: false,
        clearError: true,
        hasMore: result.hasNextPage,
        loadedPages: 1,
        hiddenCount: _rawWorks.length - visible.length,
      );
    } catch (e) {
      if (_disposed) return;
      // 已展示旧缓存/旧列表时保留内容，不把整页替换成错误页。
      final hasContent = state.works.isNotEmpty;
      state = state.copyWith(
        isLoading: false,
        clearError: hasContent,
        error: hasContent ? null : e.toString(),
      );
    }
  }

  /// 每次也只追加一页（100 条），过滤掉不达标的作品。
  Future<void> loadMore() async {
    if (state.isLoading || state.isLoadingMore || !state.hasMore) return;

    state = state.copyWith(isLoadingMore: true, clearError: true);
    try {
      final pageToFetch = _nextPage;
      final result = await _api.fetchPage(pageToFetch);
      _nextPage++;
      _appendRaw(result.works);

      if (_disposed) return;
      final visible = _rawWorks.where(_shouldShow).toList(growable: false);
      state = state.copyWith(
        works: visible,
        isLoadingMore: false,
        hasMore: result.hasNextPage,
        loadedPages: _nextPage - 1,
        hiddenCount: _rawWorks.length - visible.length,
      );
    } catch (e) {
      if (_disposed) return;
      state = state.copyWith(isLoadingMore: false, error: e.toString());
    }
  }

  void _appendRaw(List<DlsiteWork> pageWorks) {
    final existing = _rawWorks.map((w) => w.url).toSet();
    for (final work in pageWorks) {
      if (existing.add(work.url)) _rawWorks.add(work);
    }
  }
}
