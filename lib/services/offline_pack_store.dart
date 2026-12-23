import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart' as crypto;
import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:path_provider/path_provider.dart';

import '../models/place.dart';
import '../models/travel_mode.dart';

const defaultOfflinePackCatalogUrl =
    'https://raw.githubusercontent.com/Alanbenny123/offline_maps/main/offline-packs/catalog.json';

/// Thrown by [OfflinePackStore.download] when the caller stopped it. The
/// partly downloaded file is deleted and nothing is installed or replaced.
class OfflineDownloadCancelled implements Exception {
  const OfflineDownloadCancelled();

  @override
  String toString() => 'Download cancelled';
}

/// Largest pack archive the app will download or install.
const maxOfflinePackArchiveBytes = 750 * 1024 * 1024;

final _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

@immutable
class OfflinePackListing {
  const OfflinePackListing({
    required this.id,
    required this.name,
    required this.url,
    required this.sha256,
    this.bytes,
  });

  final String id;
  final String name;
  final Uri url;

  /// Lowercase hex SHA-256 of the ZIP. A download that differs is rejected, so
  /// a changed or tampered file is never unpacked.
  final String sha256;

  /// Exact archive size, when the catalog lists it.
  final int? bytes;

  static List<OfflinePackListing> parseCatalog(Object? data) {
    if (data is! Map<String, dynamic> ||
        data['schema'] != 1 ||
        data['packs'] is! List) {
      throw const FormatException('Invalid offline map catalog');
    }
    final entries = data['packs'] as List;
    if (entries.length > 500) {
      throw const FormatException('Offline map catalog is too large');
    }
    final seen = <String>{};
    return entries.map((item) {
      if (item is! Map<String, dynamic> ||
          item['id'] is! String ||
          item['name'] is! String ||
          item['url'] is! String ||
          item['sha256'] is! String) {
        throw const FormatException('Invalid offline map listing');
      }
      final id = item['id'] as String;
      final name = item['name'] as String;
      final url = Uri.tryParse(item['url'] as String);
      final digest = item['sha256'] as String;
      final size = item['bytes'];
      if (!RegExp(r'^[a-z0-9][a-z0-9_-]{1,63}$').hasMatch(id) ||
          !seen.add(id) ||
          name.trim().isEmpty ||
          url == null ||
          url.scheme != 'https' ||
          url.host.isEmpty ||
          !_sha256Pattern.hasMatch(digest) ||
          (size != null &&
              (size is! int ||
                  size <= 0 ||
                  size > maxOfflinePackArchiveBytes))) {
        throw const FormatException('Invalid offline map listing');
      }
      return OfflinePackListing(
        id: id,
        name: name.trim(),
        url: url,
        sha256: digest.toLowerCase(),
        bytes: size as int?,
      );
    }).toList();
  }
}

/// A versioned archive of OpenStreetMap-derived data. Google content must
/// never be put in these packs. The expected ZIP layout is:
/// pack.json, places.json, tiles/{z}/{x}/{y}.png.
@immutable
class OfflinePack {
  const OfflinePack({
    required this.id,
    required this.name,
    required this.directory,
    required this.south,
    required this.west,
    required this.north,
    required this.east,
    required this.minZoom,
    required this.maxZoom,
    required this.tileMaxZoom,
    required this.placeCount,
    this.coverage = const [],
  });

  final String id;
  final String name;
  final Directory directory;
  final double south;
  final double west;
  final double north;
  final double east;
  final int minZoom;
  final int maxZoom;
  final int tileMaxZoom;
  final int placeCount;
  final List<OfflineCoveragePolygon> coverage;

  /// Whether a point is inside the region's bounding box.
  bool withinBounds(double latitude, double longitude) =>
      latitude >= south &&
      latitude <= north &&
      longitude >= west &&
      longitude <= east;

  /// Whether a point is inside the region's outline. The stored outline is a
  /// simplified copy of the real border, so a point a few metres outside it can
  /// still be part of the region; use [withinBounds] to check data, and this
  /// to choose which region to show.
  bool contains(double latitude, double longitude) {
    if (!withinBounds(latitude, longitude)) return false;
    return coverage.isEmpty ||
        coverage.any((polygon) => polygon.contains(latitude, longitude));
  }

  String get tileTemplate => '${directory.path}/tiles/{z}/{x}/{y}.png';

  static OfflinePack fromJson(Map<String, dynamic> json, Directory directory) {
    final id = json['id'];
    final name = json['name'];
    final bounds = json['bounds'];
    final minZoom = json['minZoom'];
    final maxZoom = json['maxZoom'];
    final tileMaxZoom = json['tileMaxZoom'] ?? maxZoom;
    final placeCount = json['placeCount'];
    if (json['schema'] != 1 ||
        id is! String ||
        !RegExp(r'^[a-z0-9][a-z0-9_-]{1,63}$').hasMatch(id) ||
        name is! String ||
        name.trim().isEmpty ||
        bounds is! Map ||
        minZoom is! int ||
        maxZoom is! int ||
        minZoom < 0 ||
        maxZoom > 18 ||
        minZoom > maxZoom ||
        tileMaxZoom is! int ||
        tileMaxZoom < minZoom ||
        tileMaxZoom > maxZoom ||
        placeCount is! int ||
        placeCount < 0 ||
        placeCount > 2000000) {
      throw const FormatException('Invalid offline pack metadata');
    }
    double coordinate(String key) {
      final value = bounds[key];
      if (value is! num || !value.toDouble().isFinite) {
        throw const FormatException('Invalid offline pack bounds');
      }
      return value.toDouble();
    }

    final south = coordinate('south');
    final north = coordinate('north');
    final west = coordinate('west');
    final east = coordinate('east');
    if (south < -90 ||
        north > 90 ||
        west < -180 ||
        east > 180 ||
        south >= north ||
        west >= east) {
      throw const FormatException('Invalid offline pack bounds');
    }
    return OfflinePack(
      id: id,
      name: name.trim(),
      directory: directory,
      south: south,
      west: west,
      north: north,
      east: east,
      minZoom: minZoom,
      maxZoom: maxZoom,
      tileMaxZoom: tileMaxZoom,
      placeCount: placeCount,
      coverage: OfflineCoveragePolygon.parseCoverage(json['coverage']),
    );
  }
}

@immutable
class OfflineCoveragePolygon {
  const OfflineCoveragePolygon(this.rings);

  final List<List<LatLng>> rings;

  bool contains(double latitude, double longitude) {
    if (rings.isEmpty || !_inRing(rings.first, latitude, longitude)) {
      return false;
    }
    for (final hole in rings.skip(1)) {
      if (_inRing(hole, latitude, longitude)) return false;
    }
    return true;
  }

  static bool _inRing(List<LatLng> ring, double latitude, double longitude) {
    var inside = false;
    for (var i = 0, j = ring.length - 1; i < ring.length; j = i++) {
      final a = ring[i];
      final b = ring[j];
      if ((a.latitude > latitude) != (b.latitude > latitude) &&
          longitude <
              (b.longitude - a.longitude) *
                      (latitude - a.latitude) /
                      (b.latitude - a.latitude) +
                  a.longitude) {
        inside = !inside;
      }
    }
    return inside;
  }

  static List<OfflineCoveragePolygon> parseCoverage(Object? raw) {
    if (raw == null) return const [];
    if (raw is! Map || raw['type'] is! String || raw['coordinates'] is! List) {
      throw const FormatException('Invalid offline pack coverage');
    }
    final type = raw['type'] as String;
    final coordinates = raw['coordinates'] as List;
    final polygons = type == 'Polygon'
        ? [coordinates]
        : type == 'MultiPolygon'
        ? coordinates
        : throw const FormatException('Invalid offline pack coverage');
    if (polygons.isEmpty || polygons.length > 1000) {
      throw const FormatException('Invalid offline pack coverage');
    }
    var vertices = 0;
    return polygons
        .map((polygon) {
          if (polygon is! List || polygon.isEmpty || polygon.length > 1000) {
            throw const FormatException('Invalid offline pack coverage');
          }
          return OfflineCoveragePolygon(
            polygon
                .map((ring) {
                  if (ring is! List || ring.length < 4) {
                    throw const FormatException(
                      'Invalid offline pack coverage',
                    );
                  }
                  vertices += ring.length;
                  if (vertices > 100000) {
                    throw const FormatException(
                      'Offline pack coverage is too large',
                    );
                  }
                  return ring
                      .map((coordinate) {
                        if (coordinate is! List ||
                            coordinate.length < 2 ||
                            coordinate[0] is! num ||
                            coordinate[1] is! num) {
                          throw const FormatException(
                            'Invalid offline pack coverage',
                          );
                        }
                        final longitude = (coordinate[0] as num).toDouble();
                        final latitude = (coordinate[1] as num).toDouble();
                        if (!longitude.isFinite ||
                            !latitude.isFinite ||
                            longitude < -180 ||
                            longitude > 180 ||
                            latitude < -90 ||
                            latitude > 90) {
                          throw const FormatException(
                            'Invalid offline pack coverage',
                          );
                        }
                        return LatLng(latitude, longitude);
                      })
                      .toList(growable: false);
                })
                .toList(growable: false),
          );
        })
        .toList(growable: false);
  }
}

class OfflinePackStore {
  OfflinePackStore(this.root);

  final Directory root;
  final Map<String, Future<List<_OfflineEntry>>> _placeCache = {};

  static Future<OfflinePackStore> open() async {
    final support = await getApplicationSupportDirectory();
    return OfflinePackStore(Directory('${support.path}/offline_packs'));
  }

  Future<List<OfflinePackListing>> catalog(Uri url) async {
    if (url.scheme != 'https') {
      throw const FormatException('Offline map catalog must use HTTPS');
    }
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 10);
    try {
      final response = await _open(
        client,
        url,
        timeout: const Duration(seconds: 15),
      );
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Catalog unavailable (${response.statusCode})',
          uri: url,
        );
      }
      const maximumBytes = 256 * 1024;
      final bytes = <int>[];
      await for (final chunk in response.timeout(const Duration(seconds: 15))) {
        bytes.addAll(chunk);
        if (bytes.length > maximumBytes) {
          throw const FormatException('Offline map catalog is too large');
        }
      }
      return OfflinePackListing.parseCatalog(jsonDecode(utf8.decode(bytes)));
    } finally {
      client.close(force: true);
    }
  }

  Future<List<OfflinePack>> installed() async {
    if (!await root.exists()) return [];
    final packs = <OfflinePack>[];
    await for (final entity in root.list(followLinks: false)) {
      if (entity is! Directory || entity.path.split('/').last.startsWith('.')) {
        continue;
      }
      try {
        final pack = await _readPack(entity);
        if (entity.path.split('/').last == pack.id) packs.add(pack);
      } on FileSystemException {
        // Incomplete or damaged packs must not appear as available.
      } on FormatException {
        // A damaged pack is ignored until a fresh copy is installed.
      }
    }
    packs.sort((a, b) => a.name.compareTo(b.name));
    return packs;
  }

  Future<OfflinePack> _readPack(Directory directory) async {
    final metadata = jsonDecode(
      await File('${directory.path}/pack.json').readAsString(),
    );
    if (metadata is! Map<String, dynamic>) {
      throw const FormatException('Invalid offline pack metadata');
    }
    final pack = OfflinePack.fromJson(metadata, directory);
    if (!await File('${directory.path}/places.json').exists() ||
        !await Directory('${directory.path}/tiles').exists()) {
      throw const FormatException('Offline pack is incomplete');
    }
    return pack;
  }

  /// Downloads one prepared pack. The archive URL should be hosted as a static
  /// file; no app server or Google Maps API is needed for the download.
  ///
  /// Pass the catalog's [expectedSha256] and [expectedBytes] so a changed,
  /// truncated, or tampered archive is rejected before anything is unpacked.
  /// Without them only the archive's structure is checked.
  Future<OfflinePack> download(
    Uri url, {
    String? expectedSha256,
    int? expectedBytes,
    void Function(int received, int? total)? onProgress,
    void Function()? onInstalling,
    bool Function()? isCancelled,
  }) async {
    if (url.scheme != 'https') {
      throw const FormatException('Offline pack links must use HTTPS');
    }
    if (expectedSha256 != null && !_sha256Pattern.hasMatch(expectedSha256)) {
      throw const FormatException('Invalid offline pack checksum');
    }
    await root.create(recursive: true);
    final temp = File(
      '${root.path}/.download-${DateTime.now().microsecondsSinceEpoch}.zip',
    );
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 20);
    try {
      final response = await _open(client, url);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Pack download failed (${response.statusCode})',
          uri: url,
        );
      }
      final maxArchiveBytes = expectedBytes ?? maxOfflinePackArchiveBytes;
      final total = response.contentLength < 0 ? null : response.contentLength;
      if (total != null && total > maxArchiveBytes) {
        throw const FormatException('Offline pack is too large');
      }
      final sink = temp.openWrite();
      try {
        // A stalled connection must fail, not hang the download forever.
        await copyBody(
          response.timeout(_idleTimeout),
          sink,
          maxBytes: maxArchiveBytes,
          total: total,
          isCancelled: isCancelled,
          onProgress: onProgress,
        );
      } finally {
        await sink.close();
      }
      // Everything has arrived. Checking and unpacking it still takes a while,
      // so let the caller say so instead of showing a bar stuck at 100%.
      onInstalling?.call();
      if (expectedSha256 != null) {
        await verifyArchive(temp, sha256: expectedSha256, bytes: expectedBytes);
      }
      return await installZip(temp);
    } finally {
      client.close(force: true);
      if (await temp.exists()) await temp.delete();
    }
  }

  /// Writes a response body to [sink], refusing more than [maxBytes] and
  /// stopping at the next chunk once [isCancelled] says so. The caller closes
  /// the sink.
  @visibleForTesting
  static Future<void> copyBody(
    Stream<List<int>> body,
    IOSink sink, {
    required int maxBytes,
    int? total,
    bool Function()? isCancelled,
    void Function(int received, int? total)? onProgress,
  }) async {
    var received = 0;
    await for (final chunk in body) {
      // Checked on every chunk, so a cancel takes effect almost at once.
      if (isCancelled?.call() ?? false) {
        throw const OfflineDownloadCancelled();
      }
      received += chunk.length;
      if (received > maxBytes) {
        throw const FormatException('Offline pack is too large');
      }
      sink.add(chunk);
      onProgress?.call(received, total);
    }
    await sink.flush();
  }

  /// Throws unless [archive] is exactly the file a catalog entry described.
  Future<void> verifyArchive(
    File archive, {
    required String sha256,
    int? bytes,
  }) async {
    if (bytes != null && await archive.length() != bytes) {
      throw const FormatException(
        'Offline pack size does not match its listing',
      );
    }
    final digest = await crypto.sha256.bind(archive.openRead()).first;
    if (digest.toString() != sha256.toLowerCase()) {
      throw const FormatException('Offline pack failed its integrity check');
    }
  }

  static const _idleTimeout = Duration(seconds: 30);
  static const _maxRedirects = 5;

  /// Opens [url] and follows redirects by hand, so no hop can leave HTTPS.
  static Future<HttpClientResponse> _open(
    HttpClient client,
    Uri url, {
    Duration timeout = _idleTimeout,
  }) async {
    var current = url;
    for (var hop = 0; hop <= _maxRedirects; hop++) {
      final request = await client.getUrl(current);
      request.followRedirects = false;
      request.headers.set(HttpHeaders.userAgentHeader, 'DestinationAlarm/1.0');
      final response = await request.close().timeout(timeout);
      if (!const {301, 302, 303, 307, 308}.contains(response.statusCode)) {
        return response;
      }
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(timeout);
      current = redirectTarget(current, location);
    }
    throw HttpException('Too many redirects', uri: url);
  }

  /// Where a redirect from [from] leads. Anything but HTTPS is refused.
  @visibleForTesting
  static Uri redirectTarget(Uri from, String? location) {
    if (location == null || location.isEmpty) {
      throw HttpException('Redirect without a location', uri: from);
    }
    final next = from.resolve(location);
    if (next.scheme != 'https' || next.host.isEmpty) {
      throw const FormatException('Offline map downloads must stay on HTTPS');
    }
    return next;
  }

  /// Also used by tests and by future import flows. Rejects links, traversal,
  /// oversized content, and duplicates before writing any pack files.
  Future<OfflinePack> installZip(File archiveFile) async {
    await root.create(recursive: true);
    final input = InputFileStream(archiveFile.path);
    late final Archive archive;
    try {
      archive = ZipDecoder().decodeStream(input);
      if (archive.length > 300000) {
        throw const FormatException('Offline pack has too many files');
      }
      var totalBytes = 0;
      final names = <String>{};
      var tileCount = 0;
      for (final file in archive) {
        final name = file.name;
        final directoryName = name.endsWith('/')
            ? name.substring(0, name.length - 1)
            : name;
        final validDirectory =
            !file.isFile &&
            RegExp(r'^tiles(?:/[0-9]{1,2}(?:/[0-9]+)?)?$')
                .hasMatch(directoryName);
        final validFile =
            file.isFile &&
            (name == 'pack.json' ||
                name == 'places.json' ||
                RegExp(r'^tiles/[0-9]{1,2}/[0-9]+/[0-9]+\.png$')
                    .hasMatch(name));
        if (file.isSymbolicLink ||
            !names.add(name) ||
            name.length > 200 ||
            name.startsWith('/') ||
            name.contains('\\') ||
            directoryName
                .split('/')
                .any((part) => part.isEmpty || part == '..') ||
            !(validDirectory || validFile)) {
          throw const FormatException('Invalid offline pack archive');
        }
        if (name.endsWith('.png')) tileCount++;
        totalBytes += file.size;
        if (file.size > 100 * 1024 * 1024 || totalBytes > 1024 * 1024 * 1024) {
          throw const FormatException('Offline pack is too large');
        }
      }
      if (!names.contains('pack.json') ||
          !names.contains('places.json') ||
          tileCount == 0) {
        throw const FormatException('Offline pack is incomplete');
      }
      final staging = await root.createTemp('.install-');
      try {
        for (final file in archive) {
          if (!file.isFile) continue;
          final destination = File('${staging.path}/${file.name}');
          await destination.parent.create(recursive: true);
          final bytes = file.content;
          if (file.name.endsWith('.png') &&
              (bytes.length < 8 ||
                  bytes[0] != 137 ||
                  bytes[1] != 80 ||
                  bytes[2] != 78 ||
                  bytes[3] != 71 ||
                  bytes[4] != 13 ||
                  bytes[5] != 10 ||
                  bytes[6] != 26 ||
                  bytes[7] != 10)) {
            throw const FormatException('Invalid offline map tile');
          }
          await destination.writeAsBytes(bytes, flush: false);
        }
        final pack = await _readPack(staging);
        // Reads every place, so a damaged list is caught before anything that
        // is already installed gets replaced.
        await _readPlaces(pack);
        final target = Directory('${root.path}/${pack.id}');
        final backup = Directory('${root.path}/.old-${pack.id}');
        if (await backup.exists()) await backup.delete(recursive: true);
        if (await target.exists()) await target.rename(backup.path);
        try {
          await staging.rename(target.path);
        } catch (_) {
          if (await backup.exists()) await backup.rename(target.path);
          rethrow;
        }
        if (await backup.exists()) await backup.delete(recursive: true);
        _placeCache.remove(target.path);
        return await _readPack(target);
      } finally {
        _placeCache.remove(staging.path);
        if (await staging.exists()) await staging.delete(recursive: true);
      }
    } finally {
      input.close();
    }
  }

  /// How many of a region's places the app ignores: malformed ones, ones
  /// outside its bounds, and ones of a kind this version does not know. Zero for
  /// a well-built pack, so a publisher can check for it.
  Future<int> ignoredPlaces(OfflinePack pack) async =>
      pack.placeCount - (await _readPlaces(pack)).length;

  /// Bytes this region's files take on the phone. Counted in a background
  /// isolate, because a region holds tens of thousands of map tiles.
  Future<int> sizeOnDisk(OfflinePack pack) {
    final path = pack.directory.path;
    return Isolate.run(() => _directoryBytes(path));
  }

  Future<void> delete(OfflinePack pack) async {
    if (pack.directory.parent.path != root.path ||
        pack.directory.path.split('/').last != pack.id) {
      throw ArgumentError('Pack is outside the offline map directory');
    }
    if (await pack.directory.exists()) {
      await pack.directory.delete(recursive: true);
    }
    _placeCache.remove(pack.directory.path);
  }

  Future<List<_OfflineEntry>> _readPlaces(OfflinePack pack) {
    final path = pack.directory.path;
    final cached = _placeCache[path];
    if (cached != null) return cached;
    // Keep one region in memory. Users may install many state packs.
    _placeCache.clear();
    final pending = _decodePlacesInBackground(path);
    _placeCache[path] = pending;
    // A failed read must not stay cached, or retrying could never succeed.
    unawaited(
      pending.then<void>(
        (_) {},
        onError: (Object _) {
          if (identical(_placeCache[path], pending)) _placeCache.remove(path);
        },
      ),
    );
    return pending;
  }

  Future<List<Place>> search(
    List<OfflinePack> packs,
    String query, {
    LatLng? near,
    int limit = 30,
  }) async {
    final needle = query.trim().toLowerCase();
    if (needle.length < 3) return [];
    final found = <_OfflineEntry>[];
    scan:
    for (final pack in packs) {
      final entries = await _readPlaces(pack);
      for (var i = 0; i < entries.length; i++) {
        final place = entries[i].place;
        if (place.name.toLowerCase().contains(needle) ||
            place.address.toLowerCase().contains(needle)) {
          found.add(entries[i]);
          // With no reference point, the first matches are the answer.
          if (near == null && found.length >= limit) break scan;
        }
        if (i % _scanSlice == _scanSlice - 1) await _yieldToUi();
      }
    }
    if (near == null) {
      return found.take(limit).map((entry) => entry.place).toList();
    }
    // Measure each distance once instead of twice per sort comparison.
    const distance = Distance();
    final ranked = [
      for (final entry in found)
        (
          distance(near, LatLng(entry.place.latitude, entry.place.longitude)),
          entry.place,
        ),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final item in ranked.take(limit)) item.$2];
  }

  Future<List<Place>> nearby(
    List<OfflinePack> packs,
    TravelMode mode,
    LatLng center, {
    double radiusMetres = 5000,
    int limit = 30,
  }) async {
    const distance = Distance();
    final found = <(double, Place)>[];
    for (final pack in packs) {
      if (!pack.contains(center.latitude, center.longitude)) continue;
      final entries = await _readPlaces(pack);
      for (var i = 0; i < entries.length; i++) {
        final entry = entries[i];
        if (entry.mode == mode) {
          final metres = distance(
            center,
            LatLng(entry.place.latitude, entry.place.longitude),
          );
          if (metres <= radiusMetres) found.add((metres, entry.place));
        }
        if (i % _scanSlice == _scanSlice - 1) await _yieldToUi();
      }
    }
    found.sort((a, b) => a.$1.compareTo(b.$1));
    return [for (final item in found.take(limit)) item.$2];
  }
}

int _directoryBytes(String path) {
  final directory = Directory(path);
  if (!directory.existsSync()) return 0;
  var total = 0;
  for (final entity in directory.listSync(
    recursive: true,
    followLinks: false,
  )) {
    if (entity is File) total += entity.lengthSync();
  }
  return total;
}

const _maxPlacesFileBytes = 100 * 1024 * 1024;
const _maxPlaces = 2000000;

/// Entries scanned between yields, so a long scan cannot freeze the UI.
const _scanSlice = 4096;

Future<void> _yieldToUi() => Future<void>.delayed(Duration.zero);

/// Parsing a large place list is slow, so it runs away from the UI isolate.
/// Only the directory path goes in; only plain entries come back.
Future<List<_OfflineEntry>> _decodePlacesInBackground(String directoryPath) =>
    Isolate.run(() => _decodePlacesFile(directoryPath));

Future<List<_OfflineEntry>> _decodePlacesFile(String directoryPath) async {
  final metadata = jsonDecode(
    await File('$directoryPath/pack.json').readAsString(),
  );
  if (metadata is! Map<String, dynamic>) {
    throw const FormatException('Invalid offline pack metadata');
  }
  final pack = OfflinePack.fromJson(metadata, Directory(directoryPath));
  final file = File('$directoryPath/places.json');
  if (await file.length() > _maxPlacesFileBytes) {
    throw const FormatException('Offline place list is too large');
  }
  // Decode while the file streams in, so its whole text is never held at once.
  final Object? decoded;
  try {
    decoded = await file
        .openRead()
        .transform(utf8.decoder)
        .transform(json.decoder)
        .single;
  } on StateError {
    throw const FormatException('Invalid offline place list');
  }
  if (decoded is! List || decoded.length > _maxPlaces) {
    throw const FormatException('Invalid offline place list');
  }
  if (decoded.length != pack.placeCount) {
    throw const FormatException('Offline pack place count does not match');
  }
  // One stray place must never cost a person the whole region: a handful sit a
  // few metres outside the simplified outline, and a newer pack may hold kinds
  // of place this version does not know. Skip those, and refuse only a list
  // that is mostly unusable, which means the file is damaged.
  final entries = <_OfflineEntry>[];
  var malformed = 0;
  for (final item in decoded) {
    final (entry, skipped) = _OfflineEntry.parse(item, pack);
    if (entry != null) {
      entries.add(entry);
    } else if (skipped == _Skipped.malformed) {
      malformed++;
    }
  }
  if (malformed * _maxMalformedShare > decoded.length) {
    throw const FormatException('Offline pack has too many unusable places');
  }
  return entries;
}

/// A place list may have at most one malformed place in this many.
const _maxMalformedShare = 10;

/// Why a place in a region's list was left out.
enum _Skipped {
  /// Missing fields, impossible coordinates, or outside the region.
  malformed,

  /// A well-formed place of a kind this version of the app does not know. Never
  /// counted against the pack.
  unknownKind,
}

class _OfflineEntry {
  const _OfflineEntry(this.place, this.mode);
  final Place place;
  final TravelMode mode;

  /// The place, or the reason it cannot be used. Never throws.
  static (_OfflineEntry?, _Skipped?) parse(Object? json, OfflinePack pack) {
    if (json is! Map<String, dynamic>) return (null, _Skipped.malformed);
    final name = json['name'];
    final address = json['address'];
    final latitude = json['latitude'];
    final longitude = json['longitude'];
    final type = json['type'];
    if (name is! String ||
        name.trim().isEmpty ||
        address is! String ||
        latitude is! num ||
        longitude is! num ||
        type is! String) {
      return (null, _Skipped.malformed);
    }
    final lat = latitude.toDouble();
    final lon = longitude.toDouble();
    // The bounding box, not the outline: see OfflinePack.contains.
    if (!lat.isFinite || !lon.isFinite || !pack.withinBounds(lat, lon)) {
      return (null, _Skipped.malformed);
    }
    final mode = TravelMode.values
        .where((value) => value.name == type)
        .firstOrNull;
    if (mode == null) return (null, _Skipped.unknownKind);
    return (
      _OfflineEntry(
        Place(
          id: 'osm:${pack.id}:${json['id'] ?? '$lat,$lon'}',
          name: name.trim(),
          address: address,
          latitude: lat,
          longitude: lon,
        ),
        mode,
      ),
      null,
    );
  }
}
