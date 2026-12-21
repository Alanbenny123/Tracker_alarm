import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:latlong2/latlong.dart';

import '../models/place.dart';
import '../models/travel_mode.dart';
import '../services/offline_pack_store.dart';

final offlinePacksProvider = ChangeNotifierProvider<OfflinePacksController>(
  (ref) => OfflinePacksController()..load(),
);

/// What a download run did: which regions arrived and which did not.
@immutable
class OfflineDownloadSummary {
  const OfflineDownloadSummary({
    this.installed = const [],
    this.failed = const [],
    this.notDownloaded = const [],
    this.cancelled = false,
  });

  /// Names of the regions that are now installed.
  final List<String> installed;

  /// "Name: reason" for each region that was tried and failed.
  final List<String> failed;

  /// Names of regions never finished because the run was cancelled or stopped.
  final List<String> notDownloaded;
  final bool cancelled;

  bool get allInstalled =>
      failed.isEmpty && notDownloaded.isEmpty && !cancelled;
}

class OfflinePacksController extends ChangeNotifier {
  OfflinePacksController({
    this.catalogUrl = defaultOfflinePackCatalogUrl,
    this._store,
  });

  final String catalogUrl;
  OfflinePackStore? _store;
  Future<void>? _loading;
  bool _loaded = false;
  List<OfflinePack> packs = [];
  List<OfflinePackListing> catalog = [];
  bool loadingCatalog = false;
  String? catalogError;

  /// True for a whole run, including the moments between queued regions.
  bool downloading = false;

  /// True once a download has fully arrived and is being checked and unpacked.
  bool installing = false;

  /// Where a queued run is: 1-based position and the number of regions. Both
  /// are 0 outside a run, and the length is 1 for a single download.
  int queuePosition = 0;
  int queueLength = 0;

  /// True after [cancelDownload], until the run has wound down.
  bool cancelRequested = false;

  /// What is being downloaded, for the progress banner. Null for a typed link.
  String? downloadName;
  int receivedBytes = 0;
  int? totalBytes;
  String? error;

  Future<void> load() {
    if (_loaded) return Future.value();
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    try {
      _store ??= await OfflinePackStore.open();
      packs = await _store!.installed();
      _loaded = true;
      error = null;
    } catch (e) {
      error = 'Could not read offline maps: $e';
    }
    notifyListeners();
  }

  OfflinePack? covering(double latitude, double longitude) {
    for (final pack in packs) {
      if (pack.contains(latitude, longitude)) return pack;
    }
    return null;
  }

  Future<void> refreshCatalog() async {
    if (loadingCatalog) return;
    await load();
    if (_store == null) return;
    loadingCatalog = true;
    catalogError = null;
    notifyListeners();
    try {
      catalog = await _store!.catalog(Uri.parse(catalogUrl));
    } catch (_) {
      catalogError =
          'Could not load region list. Check your connection and retry.';
    } finally {
      loadingCatalog = false;
      notifyListeners();
    }
  }

  /// Downloads the listed regions one at a time, in order. One region failing
  /// does not stop the rest; losing the connection or running out of storage
  /// does, because every later region would fail the same way. Each region is
  /// checked against its catalog checksum before it is installed.
  Future<OfflineDownloadSummary> downloadAll(
    List<OfflinePackListing> listings,
  ) => _run([
    for (final listing in listings)
      _Job(listing.url, listing.sha256, listing.bytes, listing.name),
  ]);

  /// One pack. Pass a listing's [sha256] and [bytes] to have the archive
  /// checked against them; a link typed in by the user has neither and is not
  /// verified. [name] is only what the progress banner calls the download.
  Future<OfflineDownloadSummary> download(
    Uri url, {
    String? sha256,
    int? bytes,
    String? name,
  }) => _run([_Job(url, sha256, bytes, name)]);

  /// Stops the running download as soon as the next data arrives and skips the
  /// rest of the queue. A region already being unpacked finishes first.
  void cancelDownload() {
    if (!downloading || cancelRequested) return;
    cancelRequested = true;
    notifyListeners();
  }

  Future<OfflineDownloadSummary> _run(List<_Job> jobs) async {
    if (downloading || jobs.isEmpty) return const OfflineDownloadSummary();
    await load();
    // `load` can finish while another run starts, so look again.
    if (downloading) return const OfflineDownloadSummary();
    final store = _store;
    if (store == null) throw StateError(error ?? 'Offline maps unavailable');
    downloading = true;
    cancelRequested = false;
    error = null;
    queueLength = jobs.length;
    // Describe the first region before the first redraw, so the banner never
    // shows an empty "0 of N" for a moment.
    _begin(jobs.first, 1);
    notifyListeners();
    final installed = <String>[];
    final failed = <String>[];
    final notDownloaded = <String>[];
    var cancelled = false;
    String? lastReason;
    try {
      for (var i = 0; i < jobs.length; i++) {
        final job = jobs[i];
        if (cancelRequested) {
          cancelled = true;
          notDownloaded.addAll(jobs.skip(i).map((job) => job.label));
          break;
        }
        _begin(job, i + 1);
        notifyListeners();
        try {
          await store.download(
            job.url,
            expectedSha256: job.sha256,
            expectedBytes: job.bytes,
            isCancelled: () => cancelRequested,
            onProgress: (received, total) {
              receivedBytes = received;
              totalBytes = total ?? job.bytes;
              notifyListeners();
            },
            onInstalling: () {
              installing = true;
              notifyListeners();
            },
          );
          installed.add(job.label);
          await _refreshPacks(store);
        } on OfflineDownloadCancelled {
          cancelled = true;
          notDownloaded.addAll(jobs.skip(i).map((job) => job.label));
          break;
        } catch (e) {
          lastReason = _reason(e);
          failed.add('${job.label}: $lastReason');
          if (_endsTheRun(e)) {
            notDownloaded.addAll(jobs.skip(i + 1).map((job) => job.label));
            break;
          }
        }
      }
    } finally {
      downloading = false;
      installing = false;
      cancelRequested = false;
      queuePosition = 0;
      queueLength = 0;
    }
    final summary = OfflineDownloadSummary(
      installed: installed,
      failed: failed,
      notDownloaded: notDownloaded,
      cancelled: cancelled,
    );
    error = _errorFor(summary, jobs.length, lastReason);
    notifyListeners();
    return summary;
  }

  void _begin(_Job job, int position) {
    queuePosition = position;
    downloadName = job.name;
    installing = false;
    receivedBytes = 0;
    // A listed size gives the bar something to fill even before the server
    // says how large the file is.
    totalBytes = job.bytes;
  }

  Future<void> _refreshPacks(OfflinePackStore store) async {
    try {
      packs = await store.installed();
      notifyListeners();
    } catch (_) {
      // The next load will read them again; the download itself succeeded.
    }
  }

  /// Why a region failed, in words for the person using the app.
  static String _reason(Object e) => switch (e) {
    FormatException(:final message) => message,
    HttpException(:final message) => message,
    SocketException() ||
    HandshakeException() ||
    TimeoutException() => 'the connection failed',
    FileSystemException() => 'it could not be saved (is storage full?)',
    _ => '$e',
  };

  /// Whether every later region would fail the same way.
  static bool _endsTheRun(Object e) =>
      e is SocketException ||
      e is HandshakeException ||
      e is TimeoutException ||
      e is FileSystemException;

  static String? _errorFor(
    OfflineDownloadSummary summary,
    int total,
    String? lastReason,
  ) {
    if (summary.failed.isEmpty) return null;
    if (total == 1) {
      return 'Could not download offline map: $lastReason';
    }
    final buffer = StringBuffer(
      'Could not install ${summary.failed.length} of $total regions. '
      '${summary.failed.join(' · ')}.',
    );
    if (summary.notDownloaded.isNotEmpty) {
      buffer.write(' Not downloaded: ${summary.notDownloaded.join(', ')}.');
    }
    return buffer.toString();
  }

  Future<void> delete(OfflinePack pack) async {
    await load();
    if (_store == null) throw StateError(error ?? 'Offline maps unavailable');
    await _store!.delete(pack);
    packs = await _store!.installed();
    notifyListeners();
  }

  Future<List<Place>> search(
    String query, {
    LatLng? near,
    OfflinePack? pack,
  }) async {
    await load();
    return _store?.search(pack == null ? packs : [pack], query, near: near) ??
        [];
  }

  Future<List<Place>> nearby(TravelMode mode, LatLng center) async {
    await load();
    return _store?.nearby(packs, mode, center) ?? [];
  }
}

class _Job {
  const _Job(this.url, this.sha256, this.bytes, this.name);
  final Uri url;
  final String? sha256;
  final int? bytes;
  final String? name;

  String get label => name ?? 'offline map';
}
