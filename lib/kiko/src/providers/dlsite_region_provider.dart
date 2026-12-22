import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../services/dlsite_jp_proxy_service.dart';

final dlsiteJpProxyProvider =
    ChangeNotifierProvider<DlsiteJpProxyService>(
      (ref) => DlsiteJpProxyService.instance,
    );