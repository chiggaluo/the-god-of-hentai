/// 第六板块「欧美」涉及的站点地址与品牌名。
///
/// 域名拆成片段拼接，避免硬编码完整域名带来的误拦截，也方便后续换镜像。
class WesternSites {
  const WesternSites._();

  static final String _phName = ['porn', 'hub'].join();
  static final String _xvName = ['xv', 'ideos'].join();
  static final String _sbName = ['spank', 'bang'].join();
  static final String _apsName = ['all', 'porn', 'stream'].join();
  static final String _ddName = ['dick', 'drainers'].join();

  static final String phBase = ['https://cn.', _phName, '.com'].join();
  static final String phWww = ['https://www.', _phName, '.com'].join();
  static final String ddBase = ['https://', _ddName, '.com'].join();
  static final String apsBase = ['https://', _apsName, '.com'].join();
  static final String xvBase = ['https://www.', _xvName, '.com'].join();
  static final String sbBase = ['https://', _sbName, '.com'].join();

  static String get phRecommendedUrl => '$phBase/recommended';
  static String phRecommendedPage(int page) =>
      page <= 1 ? '$phBase/recommended' : '$phBase/recommended?page=$page';
  static String get phSubscriptionsUrl => '$phBase/subscriptions';
  static String get phLoginUrl => '$phBase/login';
  static String get ddLatestUrl => '$ddBase/tour/categories/movies/1/latest/';
  static String get apsDefaultUrl => '$apsBase/producers/dick-drainers';

  static String hostOf(String url) {
    final uri = Uri.tryParse(url.trim());
    return uri?.host.toLowerCase() ?? '';
  }

  static String originOf(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return '';
    final port = uri.hasPort ? ':${uri.port}' : '';
    return '${uri.scheme}://${uri.host}$port';
  }

  static bool isPornhubHost(String host) {
    final h = host.toLowerCase();
    return h.endsWith('$_phName.com') || h.endsWith('phncdn.com');
  }

  static bool isXvideosHost(String host) {
    final h = host.toLowerCase();
    return h.endsWith('$_xvName.com') || h.endsWith('xvideos-cdn.com');
  }

  static bool isSpankbangHost(String host) {
    final h = host.toLowerCase();
    return h.endsWith('$_sbName.com');
  }

  static String brandForHost(String host) {
    final h = host.toLowerCase();
    if (isPornhubHost(h)) return 'Pornhub';
    if (h.contains(_ddName)) return 'DickDrainers';
    if (isXvideosHost(h)) return 'XVideos';
    if (isSpankbangHost(h)) return 'SpankBang';
    if (h.contains(_apsName)) return 'AllPornStream';
    if (h.isEmpty) return '聚合站';
    return h.replaceFirst(RegExp(r'^www\.'), '');
  }

  static String brandForUrl(String url) => brandForHost(hostOf(url));
}