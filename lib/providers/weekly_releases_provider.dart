import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:mornye/providers/extension_provider.dart';
import 'package:mornye/providers/library_collections_provider.dart';
import 'package:mornye/providers/settings_provider.dart';
import 'package:mornye/providers/startup_settled_provider.dart';
import 'package:mornye/services/home_extension_requests.dart';
import 'package:mornye/services/platform_bridge.dart';
import 'package:mornye/services/weekly_releases.dart';
import 'package:mornye/utils/provider_resource_ids.dart';

const homeReleaseDays = 30;
const _homeReleaseLimit = 20;

/// The Home shelf: saved results at once, then what the check finds, since
/// checking every favorite artist can take minutes on a slow connection.
final homeNewReleasesProvider = StreamProvider.autoDispose<List<WeeklyRelease>>(
  (ref) async* {
    final favorites = ref.watch(
      libraryCollectionsProvider.select(
        (s) => s.isLoaded ? s.favoriteArtists : null,
      ),
    );
    if (favorites == null || favorites.isEmpty) {
      yield const [];
      return;
    }
    // Before extensions start and startup settles, the saved feed shows
    // rather than a check joining the cold-start work.
    final ready =
        ref.watch(extensionProvider.select((s) => s.isInitialized)) &&
        ref.watch(startupSettledProvider);
    final checked = ready
        ? ref.watch(weeklyReleasesProvider(false).future)
        : null;
    List<WeeklyRelease> recent(WeeklyReleaseFeed feed) => feed
        .inPeriod(DateTime.now(), homeReleaseDays)
        .take(_homeReleaseLimit)
        .toList(growable: false);
    final prefs = await SharedPreferences.getInstance();
    yield recent(await WeeklyReleaseService.savedAsync(prefs, favorites));
    if (checked != null) yield recent(await checked);
  },
);

final weeklyReleasesProvider = FutureProvider.autoDispose
    .family<WeeklyReleaseFeed, bool>((ref, refresh) async {
      final collections = ref.watch(
        libraryCollectionsProvider.select(
          (s) => (isLoaded: s.isLoaded, favoriteArtists: s.favoriteArtists),
        ),
      );
      final extensions = ref.watch(
        extensionProvider.select(
          (s) => (isInitialized: s.isInitialized, extensions: s.extensions),
        ),
      );
      final preferred = ref.watch(
        settingsProvider.select((s) => s.searchProvider),
      );
      if (!collections.isLoaded || !extensions.isInitialized) {
        return const WeeklyReleaseFeed([]);
      }
      // A background check that just failed everywhere is not repeated for
      // a while; a manual refresh always asks.
      const cooldownKey = 'weeklyReleases';
      final prefs = await SharedPreferences.getInstance();
      if (!refresh && homeExtensionCooling(prefs, cooldownKey)) {
        return WeeklyReleaseService.saved(prefs, collections.favoriteArtists);
      }
      // The background check is bounded per artist; a manual refresh keeps
      // the longer wait a slow catalog may need.
      final deadline = refresh ? null : homeExtensionDeadline;
      final providers = extensions.extensions
          .where(
            (extension) => extension.enabled && extension.hasMetadataProvider,
          )
          .toList(growable: false);
      var cancelled = false;
      ref.onDispose(() => cancelled = true);
      final service = WeeklyReleaseService(
        preferences: SharedPreferences.getInstance(),
        loadArtist: (artist) async {
          if (cancelled) throw StateError('Weekly releases request cancelled');
          final directProvider = artist.providerId;
          if (directProvider != null &&
              providers.any((p) => p.id == directProvider)) {
            return (
              providerId: directProvider,
              metadata: await PlatformBridge.getProviderMetadata(
                directProvider,
                'artist',
                stripPrefixedResourceId(artist.artistId),
                deadline: deadline,
              ),
            );
          }
          // Older favorites may not have a provider ID. Resolve them by an
          // exact artist name in a search-capable metadata extension.
          final candidates = providers.where((p) => p.hasCustomSearch).toList()
            ..sort(
              (a, b) => a.id == preferred
                  ? -1
                  : b.id == preferred
                  ? 1
                  : 0,
            );
          for (final provider in candidates) {
            if (cancelled) {
              throw StateError('Weekly releases request cancelled');
            }
            try {
              final matches = await PlatformBridge.customSearchWithExtension(
                provider.id,
                artist.name,
                options: {'filter': 'artist', 'limit': 10},
                deadline: deadline,
              );
              if (cancelled) {
                throw StateError('Weekly releases request cancelled');
              }
              for (final match in matches) {
                if (match['name']?.toString().trim().toLowerCase() !=
                    artist.name.trim().toLowerCase()) {
                  continue;
                }
                final id = match['id']?.toString() ?? '';
                if (id.isEmpty) continue;
                return (
                  providerId: provider.id,
                  metadata: await PlatformBridge.getProviderMetadata(
                    provider.id,
                    'artist',
                    stripPrefixedResourceId(id),
                    deadline: deadline,
                  ),
                );
              }
            } catch (_) {
              // Try the next installed metadata provider.
            }
          }
          throw StateError('No installed provider can resolve this artist');
        },
      );
      final feed = await service.load(
        collections.favoriteArtists,
        refresh: refresh,
        isCancelled: () => cancelled,
      );
      if (!refresh && collections.favoriteArtists.isNotEmpty) {
        if (feed.unavailableArtists.length >=
            collections.favoriteArtists.length) {
          await recordHomeExtensionFailure(prefs, cooldownKey);
        } else {
          await clearHomeExtensionFailure(prefs, cooldownKey);
        }
      }
      return feed;
    });
