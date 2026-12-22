import 'app_language.dart';
import 'ui/unified/app_identity.dart';

String get appName {
  final custom = currentAppDisplayName;
  if (custom == defaultAppName) return tr(defaultAppName);
  return custom;
}

const appSlug = 'hengtai';
