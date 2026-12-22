import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart' show rootBundle;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../core_bridge.dart';
import '../local_files.dart';
import '../local_store.dart';
import '../models.dart';
import 'hanime_library.dart';

const hanimeSourceId = 'hanime1';

class HanimeServices {
  const HanimeServices({
    required this.repository,
    required this.store,
    required this.library,
    required this.version,
  });

  final NativeRepository repository;
  final LocalStore store;
  final HanimeLibraryStore library;
  final String version;
}

class HanimeRuntime {
  HanimeRuntime._();

  static final HanimeRuntime instance = HanimeRuntime._();
  int lastSection = 0;
  Future<HanimeServices>? _loading;

  Future<HanimeServices> load() =>
      _loading ??= _load().catchError((Object error) {
        _loading = null;
        throw error;
      });

  static const _bundledModuleAssets = 'assets/hanime_modules/hanime1';

  Future<HanimeServices> _load() async {
    final (preferences, support, cache) = await (
      SharedPreferences.getInstance(),
      getApplicationSupportDirectory(),
      getApplicationCacheDirectory(),
    ).wait;

    await _installBundledModule(support);

    final repository = NativeRepository();
    final (_, store) = await (
      repository.initialize(
        supportDirectory: support,
        cacheDirectory: cache,
        externalDirectory: Platform.isAndroid
            ? await getExternalStorageDirectory()
            : null,
      ),
      LocalStore.open(
        preferences,
        LocalFiles(Directory(path.join(support.path, 'store'))),
      ),
    ).wait;
    store.sourcesChanged();
    repository.access = store;
    final library = await HanimeLibraryStore.open(store.files);

    if (SourceSite.isAvailable(hanimeSourceId)) {
      final applied = preferences.getBool('hanimeDefaultSourceApplied') == true;
      if (!applied || store.source != hanimeSourceId) {
        if (store.source != hanimeSourceId) {
          try {
            await store.setSource(hanimeSourceId);
          } catch (_) {}
        }
        if (!applied) {
          await preferences.setBool('hanimeDefaultSourceApplied', true);
        }
      }
    }

    var version = '';
    try {
      version = (await PackageInfo.fromPlatform()).version;
    } catch (_) {}

    return HanimeServices(
      repository: repository,
      store: store,
      library: library,
      version: version,
    );
  }

  Future<void> _installBundledModule(Directory support) async {
    final root = Directory(path.join(support.path, 'modules', hanimeSourceId));
    try {
      final remoteManifest = await rootBundle.loadString(
        '$_bundledModuleAssets/manifest.json',
      );
      final manifest = jsonDecode(remoteManifest);
      final bundledVersion = manifest is Map
          ? manifest['version']?.toString() ?? ''
          : '';
      final manifestFile = File(path.join(root.path, 'manifest.json'));
      final mainFile = File(path.join(root.path, 'main.js'));
      if (await manifestFile.exists() && await mainFile.exists()) {
        try {
          final existing = jsonDecode(await manifestFile.readAsString());
          final existingVersion = existing is Map
              ? existing['version']?.toString() ?? ''
              : '';
          if (_compareVersion(existingVersion, bundledVersion) >= 0) {
            return;
          }
        } catch (_) {
          // Corrupt module files are replaced with the bundled copy.
        }
      }
      await root.create(recursive: true);
      await manifestFile.writeAsString(remoteManifest, flush: true);
      final mainSource = await rootBundle.loadString(
        '$_bundledModuleAssets/main.js',
      );
      await mainFile.writeAsString(mainSource, flush: true);
    } catch (_) {
      // If assets are missing the native core can still load a previously
      // installed module from disk; repository initialization will report a
      // useful error if hanime1 is unavailable.
    }
  }

  String _normalizeVersion(String value) {
    final cleaned = value.replaceAll(RegExp(r'[^0-9.]'), '');
    return cleaned.isEmpty ? '0' : cleaned;
  }

  int _compareVersion(String left, String right) {
    final a = _normalizeVersion(left).split('.').map(int.tryParse).toList();
    final b = _normalizeVersion(right).split('.').map(int.tryParse).toList();
    final length = a.length > b.length ? a.length : b.length;
    for (var index = 0; index < length; index++) {
      final av = index < a.length ? (a[index] ?? 0) : 0;
      final bv = index < b.length ? (b[index] ?? 0) : 0;
      if (av != bv) return av.compareTo(bv);
    }
    return 0;
  }
}
