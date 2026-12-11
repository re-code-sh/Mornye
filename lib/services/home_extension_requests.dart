import 'package:shared_preferences/shared_preferences.dart';

/// How long a Home shelf waits on an extension before it keeps its cache
/// (or stays empty) and the request is cancelled. Search, downloads and
/// pages a person opened keep their longer waits; this is only for the
/// shelves Home fills by itself, where an unreachable service used to
/// retry through the whole cold start.
const homeExtensionDeadline = Duration(seconds: 8);

/// How long Home leaves a failed extension alone before asking it again.
/// A manual refresh and the next launch after this span ask as usual.
const homeExtensionCooldown = Duration(minutes: 10);

const _cooldownPrefix = 'home_extension_cooldown_v1:';

/// Whether Home asked [key]'s extension recently and it failed, so this
/// launch keeps the cache instead of asking again. The mark is stored, so
/// killing and reopening the app inside the span does not retry either.
bool homeExtensionCooling(
  SharedPreferences prefs,
  String key, {
  DateTime? now,
}) {
  final failedAt = prefs.getInt('$_cooldownPrefix$key');
  if (failedAt == null) return false;
  final elapsed = (now ?? DateTime.now()).millisecondsSinceEpoch - failedAt;
  return elapsed >= 0 && elapsed < homeExtensionCooldown.inMilliseconds;
}

/// Notes that [key]'s extension just failed a Home request.
Future<void> recordHomeExtensionFailure(
  SharedPreferences prefs,
  String key, {
  DateTime? now,
}) => prefs.setInt(
  '$_cooldownPrefix$key',
  (now ?? DateTime.now()).millisecondsSinceEpoch,
);

/// Forgets [key]'s failure mark after an answer got through.
Future<void> clearHomeExtensionFailure(SharedPreferences prefs, String key) =>
    prefs.remove('$_cooldownPrefix$key');
