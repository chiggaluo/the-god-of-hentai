import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../models/search_type.dart';
import '../providers/auth_provider.dart';
import '../providers/search_history_provider.dart';
import '../utils/l10n_extensions.dart';
import '../utils/server_utils.dart';
import '../utils/snackbar_util.dart';
import '../utils/ui_tokens.dart';
import '../widgets/scrollable_appbar.dart';
import '../widgets/download_fab.dart';
import '../widgets/floating_feed_toolbar.dart';
import '../widgets/liquid_glass_dropdown.dart';
import '../widgets/liquid_glass_layout.dart';
import 'unified_search_screen.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen>
    with AutomaticKeepAliveClientMixin {
  final _searchController = TextEditingController();
  double _minRate = 0;
  AgeRating _ageRating = AgeRating.all;
  SalesRange _salesRange = SalesRange.all;
  bool _showAdvancedFilters = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    // 搜索历史功能已移除，同时清空之前保存在本机的历史记录。
    Future.microtask(() {
      if (mounted) {
        ref.read(searchHistoryProvider.notifier).clearHistory();
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _performSearch() {
    final query = _searchController.text.trim();
    if (query.isEmpty) {
      SnackBarUtil.showWarning(context, S.of(context).enterSearchContent);
      return;
    }

    // 搜索框本身已聚合关键词 / 社团 / RJ号 / CV / 标签，不再让用户选择类型。
    final searchParts = <String>[query];
    if (_minRate > 0) {
      searchParts.add('\$rate:${_minRate.toInt()}\$');
    }
    if (_ageRating != AgeRating.all && _ageRating.value.isNotEmpty) {
      searchParts.add('\$age:${_ageRating.value}\$');
    }
    if (_salesRange != SalesRange.all && _salesRange.value > 0) {
      searchParts.add('\$sell:${_salesRange.value}\$');
    }
    final searchKeyword = searchParts.join(' ');

    FocusScope.of(context).unfocus();
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => UnifiedSearchScreen(
          keyword: searchKeyword,
          textQuery: query,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;
    final dockExtent = LiquidGlassDockScope.extentOf(context);
    final contentBottomPadding = 16 + dockExtent;

    return GestureDetector(
      onTap: () => FocusScope.of(context).unfocus(),
      child: Scaffold(
        floatingActionButton: const DownloadFab(),
        appBar: ScrollableAppBar(
          title: Text(S.of(context).search, style: UiTextStyles.pageTitle),
          clipBehavior: Clip.none,
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FloatingToolbarSurface(
                child: FloatingToolbarIconButton(
                  icon: _showAdvancedFilters
                      ? Icons.filter_alt
                      : Icons.filter_alt_outlined,
                  tooltip: S.of(context).filter,
                  isSelected: _showAdvancedFilters,
                  onPressed: () {
                    setState(() {
                      _showAdvancedFilters = !_showAdvancedFilters;
                      if (!_showAdvancedFilters) {
                        _minRate = 0;
                        _ageRating = AgeRating.all;
                        _salesRange = SalesRange.all;
                      }
                    });
                  },
                ),
              ),
            ),
          ],
        ),
        resizeToAvoidBottomInset: true,
        body: LiquidGlassDockMediaQuery(
          child: isLandscape
              ? Container(
                  color: theme.colorScheme.surface,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_showAdvancedFilters)
                        _buildAdvancedFiltersSidebar(theme),
                      Expanded(
                        flex: 8,
                        child: SingleChildScrollView(
                          child: Container(
                            padding: EdgeInsets.fromLTRB(
                              _showAdvancedFilters ? 8 : 16,
                              16,
                              16,
                              contentBottomPadding,
                            ),
                            color: theme.colorScheme.surface,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: _buildMainContentChildren(true),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                )
              : SingleChildScrollView(
                  child: Container(
                    padding: EdgeInsets.fromLTRB(
                      16,
                      16,
                      16,
                      contentBottomPadding,
                    ),
                    color: theme.colorScheme.surface,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: _buildMainContentChildren(false),
                    ),
                  ),
                ),
        ),
      ),
    );
  }

  Widget _buildAdvancedFiltersSidebar(ThemeData theme) {
    return Flexible(
      flex: 4,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
        child: Card(
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        S.of(context).advancedFilter,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: S.of(context).close,
                        onPressed: () {
                          setState(() {
                            _showAdvancedFilters = false;
                            _minRate = 0;
                            _ageRating = AgeRating.all;
                            _salesRange = SalesRange.all;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  ..._buildAdvancedFilterSections(),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildMainContentChildren(bool isLandscape) {
    final theme = Theme.of(context);
    return [
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: FloatingToolbarSurface(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: TextField(
                controller: _searchController,
                decoration: _searchInputDecoration(theme),
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _performSearch(),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            height: 48,
            child: FilledButton.icon(
              onPressed: _performSearch,
              icon: const Icon(Icons.search),
              label: Text(S.of(context).search),
              style: FilledButton.styleFrom(
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(horizontal: 12),
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      if (!isLandscape && _showAdvancedFilters) ...[
        const Divider(),
        const SizedBox(height: 8),
        ..._buildAdvancedFilterSections(),
      ],
    ];
  }

  InputDecoration _searchInputDecoration(ThemeData theme) {
    return InputDecoration(
      hintText: '搜索作品、社团、RJ号、CV、标签…',
      prefixIcon: const Icon(Icons.search),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      filled: false,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
    );
  }

  InputDecoration _filterInputDecoration(
    ThemeData theme, {
    required String labelText,
    required Widget prefixIcon,
  }) {
    return InputDecoration(
      labelText: labelText,
      prefixIcon: prefixIcon,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      filled: false,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 10),
      labelStyle: theme.textTheme.labelMedium,
    );
  }

  List<Widget> _buildAdvancedFilterSections() {
    final theme = Theme.of(context);
    final filterValueStyle = theme.textTheme.labelLarge?.copyWith(
      color: theme.colorScheme.onSurface,
      fontWeight: FontWeight.w500,
    );
    final authState = ref.watch(authProvider);
    final isOfficialServer = ServerUtils.isOfficialServer(authState.host);

    return [
      if (isOfficialServer) ...[
        Row(
          children: [
            const Icon(Icons.star, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${S.of(context).minRating}: ${S.of(context).minRatingStars(_minRate.toStringAsFixed(2))}',
                    style: theme.textTheme.bodyMedium,
                  ),
                  Slider(
                    value: _minRate,
                    min: 0,
                    max: 5,
                    divisions: 20,
                    label: _minRate.toStringAsFixed(2),
                    onChanged: (value) => setState(() => _minRate = value),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
      ],
      Row(
        children: [
          Expanded(
            child: FloatingToolbarSurface(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: LiquidGlassDropdownButtonFormField<AgeRating>(
                initialValue: _ageRating,
                decoration: _filterInputDecoration(
                  theme,
                  labelText: S.of(context).ageRatingLabel,
                  prefixIcon: const Icon(Icons.shield),
                ),
                items: AgeRating.values
                    .where(
                      (rating) => isOfficialServer || rating != AgeRating.r15,
                    )
                    .map((rating) {
                      return DropdownMenuItem(
                        value: rating,
                        child: Text(
                          rating.localizedLabel(context),
                          style: filterValueStyle,
                        ),
                      );
                    })
                    .toList(),
                style: filterValueStyle,
                onChanged: (value) =>
                    setState(() => _ageRating = value ?? AgeRating.all),
              ),
            ),
          ),
          if (isOfficialServer) ...[
            const SizedBox(width: 12),
            Expanded(
              child: FloatingToolbarSurface(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: LiquidGlassDropdownButtonFormField<SalesRange>(
                  initialValue: _salesRange,
                  decoration: _filterInputDecoration(
                    theme,
                    labelText: S.of(context).salesLabel,
                    prefixIcon: const Icon(Icons.trending_up),
                  ),
                  items: SalesRange.values.map((range) {
                    return DropdownMenuItem(
                      value: range,
                      child: Text(
                        range == SalesRange.all
                            ? S.of(context).salesRangeAll
                            : range.label,
                        style: filterValueStyle,
                      ),
                    );
                  }).toList(),
                  style: filterValueStyle,
                  onChanged: (value) =>
                      setState(() => _salesRange = value ?? SalesRange.all),
                ),
              ),
            ),
          ],
        ],
      ),
      const SizedBox(height: 12),
    ];
  }
}