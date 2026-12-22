// 统一客户端默认入口：先展示果盒外壳（液态玻璃底部胶囊导航）。
// 原 guoapp 入口保留在 lib/main_guoapp.dart，接入真实视频模块时可直接复用。
import 'main_unified_preview.dart' as unified;

Future<void> main() => unified.main();