import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:latlong2/latlong.dart';
import 'package:tracker_alarm/models/travel_mode.dart';
import 'package:tracker_alarm/services/offline_pack_store.dart';

void main() {
  late Directory root;
  late OfflinePackStore store;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('tracker-offline-test-');
    store = OfflinePackStore(Directory('${root.path}/packs'));
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<File> makeArchive({
    String id = 'test-region',
    String? extraFile,
    int? placeCount,
    bool withDirectories = false,
    bool corruptTile = false,
    List<Object?>? places,
    Map<String, Object?>? coverage,
  }) async {
    final archive = Archive()
      ..addFile(
        ArchiveFile.string(
          'pack.json',
          jsonEncode({
            'schema': 1,
            'id': id,
            'name': 'Test region',
            'bounds': {'south': 9.8, 'west': 76.2, 'north': 10.2, 'east': 76.5},
            'minZoom': 10,
            'maxZoom': 15,
            'placeCount': placeCount ?? places?.length ?? 3,
            'coverage': ?coverage,
          }),
        ),
      )
      ..addFile(
        ArchiveFile.string(
          'places.json',
          jsonEncode(
            places ??
                [
                  {
                    'id': 'n1',
                    'name': 'Edappally Metro',
                    'address': 'Kochi',
                    'latitude': 10.025,
                    'longitude': 76.309,
                    'type': 'metro',
                  },
                  {
                    'id': 'n2',
                    'name': 'Palarivattom Metro',
                    'address': 'Kochi',
                    'latitude': 10.0,
                    'longitude': 76.304,
                    'type': 'metro',
                  },
                  {
                    'id': 'n3',
                    'name': 'Edappally Bus Stop',
                    'address': 'Kochi',
                    'latitude': 10.025,
                    'longitude': 76.309,
                    'type': 'bus',
                  },
                ],
          ),
        ),
      )
      ..addFile(
        ArchiveFile(
          'tiles/10/729/483.png',
          corruptTile ? 3 : 68,
          corruptTile
              ? [1, 2, 3]
              : base64Decode(
                  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/lV8AAAAASUVORK5CYII=',
                ),
        ),
      );
    if (withDirectories) {
      archive
        ..addFile(ArchiveFile.directory('tiles/'))
        ..addFile(ArchiveFile.directory('tiles/10/'))
        ..addFile(ArchiveFile.directory('tiles/10/729/'));
    }
    if (extraFile != null) {
      archive.addFile(ArchiveFile.string(extraFile, 'bad'));
    }
    final file = File('${root.path}/$id.zip');
    await file.writeAsBytes(ZipEncoder().encode(archive));
    return file;
  }

  test('installs and searches a pack without Google requests', () async {
    final pack = await store.installZip(await makeArchive());
    expect(pack.id, 'test-region');
    expect(pack.contains(10.025, 76.309), true);
    expect((await store.installed()).single.id, 'test-region');
    final results = await store.search([pack], 'edappally');
    expect(results.map((place) => place.name), contains('Edappally Metro'));
    expect(results.first.googleFetchedAt, isNull);
    final metro = await store.nearby(
      [pack],
      TravelMode.metro,
      const LatLng(10.025, 76.309),
      radiusMetres: 5000,
    );
    expect(
      metro.map((place) => place.name),
      containsAll(['Edappally Metro', 'Palarivattom Metro']),
    );
    expect(
      metro.map((place) => place.name),
      isNot(contains('Edappally Bus Stop')),
    );
    await store.delete(pack);
    expect(await store.installed(), isEmpty);
  });

  test('rejects traversal and leaves no installed pack', () async {
    expect(
      store.installZip(await makeArchive(extraFile: '../escape.txt')),
      throwsFormatException,
    );
    expect(await store.installed(), isEmpty);
    expect(await File('${root.path}/escape.txt').exists(), false);
  });

  test('accepts standard ZIP directory entries', () async {
    final pack = await store.installZip(
      await makeArchive(withDirectories: true),
    );
    expect(pack.name, 'Test region');
  });

  test('keeps multiple downloaded regions independently', () async {
    final first = await store.installZip(await makeArchive(id: 'kerala'));
    final second = await store.installZip(await makeArchive(id: 'tamil-nadu'));
    expect(
      (await store.installed()).map((pack) => pack.id),
      containsAll(['kerala', 'tamil-nadu']),
    );
    await store.delete(first);
    expect((await store.installed()).single.id, second.id);
  });

  test('rejects inconsistent place count', () async {
    expect(
      store.installZip(await makeArchive(placeCount: 4)),
      throwsFormatException,
    );
    expect(await store.installed(), isEmpty);
  });

  test('rejects damaged map tiles', () async {
    expect(
      store.installZip(await makeArchive(corruptTile: true)),
      throwsFormatException,
    );
    expect(await store.installed(), isEmpty);
  });

  test('a damaged update keeps the installed pack', () async {
    final original = await store.installZip(await makeArchive());
    expect(
      store.installZip(await makeArchive(corruptTile: true)),
      throwsFormatException,
    );
    expect((await store.installed()).single.id, original.id);
    expect(
      (await store.search(await store.installed(), 'edappally')),
      isNotEmpty,
    );
  });

  test('requires HTTPS for downloads', () async {
    expect(
      store.download(Uri.parse('http://example.com/pack.zip')),
      throwsFormatException,
    );
  });

  test('catalog accepts multiple HTTPS region downloads', () {
    final catalog = OfflinePackListing.parseCatalog({
      'schema': 1,
      'packs': [
        {
          'id': 'kerala',
          'name': 'Kerala',
          'url': 'https://example.com/kerala.zip',
          'sha256': 'a' * 64,
          'bytes': 1000,
        },
        {
          'id': 'tamil-nadu',
          'name': 'Tamil Nadu',
          'url': 'https://example.com/tn.zip',
          'sha256': 'B' * 64,
        },
      ],
    });
    expect(catalog.map((entry) => entry.name), ['Kerala', 'Tamil Nadu']);
    expect(catalog.first.bytes, 1000);
    expect(catalog.last.bytes, isNull);
    expect(catalog.last.sha256, 'b' * 64, reason: 'stored in lowercase');
    expect(
      () => OfflinePackListing.parseCatalog({
        'schema': 1,
        'packs': [
          {
            'id': 'kerala',
            'name': 'Kerala',
            'url': 'http://example.com/a.zip',
            'sha256': 'a' * 64,
          },
        ],
      }),
      throwsFormatException,
    );
  });

  test('catalog entries need a valid checksum and size', () {
    Object? catalogWith(void Function(Map<String, Object?> entry) change) {
      final entry = <String, Object?>{
        'id': 'kerala',
        'name': 'Kerala',
        'url': 'https://example.com/kerala.zip',
        'sha256': 'c' * 64,
      };
      change(entry);
      return {
        'schema': 1,
        'packs': [entry],
      };
    }

    expect(OfflinePackListing.parseCatalog(catalogWith((_) {})), hasLength(1));
    final rejected = <String, void Function(Map<String, Object?>)>{
      'missing checksum': (entry) => entry.remove('sha256'),
      'short checksum': (entry) => entry['sha256'] = 'c' * 63,
      'non-hex checksum': (entry) => entry['sha256'] = 'z' * 64,
      'numeric checksum': (entry) => entry['sha256'] = 12345,
      'zero size': (entry) => entry['bytes'] = 0,
      'negative size': (entry) => entry['bytes'] = -5,
      'text size': (entry) => entry['bytes'] = '5',
      'size above the archive limit': (entry) =>
          entry['bytes'] = maxOfflinePackArchiveBytes + 1,
    };
    for (final MapEntry(:key, :value) in rejected.entries) {
      expect(
        () => OfflinePackListing.parseCatalog(catalogWith(value)),
        throwsFormatException,
        reason: key,
      );
    }
  });

  test('verifyArchive accepts only the exact listed file', () async {
    final archive = await makeArchive();
    final digest = sha256.convert(await archive.readAsBytes()).toString();
    final length = await archive.length();
    await store.verifyArchive(archive, sha256: digest, bytes: length);
    await store.verifyArchive(archive, sha256: digest.toUpperCase());
    expect(
      store.verifyArchive(archive, sha256: '0' * 64),
      throwsFormatException,
    );
    expect(
      store.verifyArchive(archive, sha256: digest, bytes: length + 1),
      throwsFormatException,
    );
  });

  test('download rejects a malformed checksum before any request', () {
    expect(
      store.download(
        Uri.parse('https://example.com/pack.zip'),
        expectedSha256: 'not-a-checksum',
      ),
      throwsFormatException,
    );
  });

  group('places near or beyond the edge of a region', () {
    // A region a little smaller than its bounding box, as a real state is.
    final outline = {
      'type': 'Polygon',
      'coordinates': [
        [
          [76.25, 9.85],
          [76.45, 9.85],
          [76.45, 10.15],
          [76.25, 10.15],
          [76.25, 9.85],
        ],
      ],
    };

    Map<String, Object?> place(
      String name,
      double lat,
      double lon, {
      String type = 'bus',
    }) => {
      'id': name,
      'name': name,
      'address': 'Kochi',
      'latitude': lat,
      'longitude': lon,
      'type': type,
    };

    // Inside the outline, so always usable.
    List<Object?> good(int count) => [
      for (var i = 0; i < count; i++)
        place('Good stop $i', 9.9 + (i % 100) * 0.001, 76.3),
    ];

    final malformed = <Object?>[
      null,
      'just some text',
      {'name': 'No coordinates', 'address': '', 'type': 'bus'},
      {
        'name': 'Bad latitude',
        'address': '',
        'latitude': 'north',
        'longitude': 76.3,
        'type': 'bus',
      },
      {
        'name': '',
        'address': '',
        'latitude': 10.0,
        'longitude': 76.3,
        'type': 'bus',
      },
      place('Impossible latitude', 123, 76.3),
    ];

    test(
      'a place just outside the outline but inside the box is kept',
      () async {
        final pack = await store.installZip(
          await makeArchive(
            coverage: outline,
            places: [
              place('Centre stop', 10.0, 76.35),
              place('Border stop', 10.19, 76.3),
            ],
          ),
        );
        expect(
          pack.contains(10.19, 76.3),
          isFalse,
          reason: 'outside the outline',
        );
        expect(pack.withinBounds(10.19, 76.3), isTrue);
        expect(await store.ignoredPlaces(pack), 0);
        expect(
          (await store.search([pack], 'border stop')).single.name,
          'Border stop',
        );
      },
    );

    test('a place exactly on the outline is kept', () async {
      final pack = await store.installZip(
        await makeArchive(
          coverage: outline,
          places: [
            place('Corner stop', 9.85, 76.25),
            place('Edge stop', 9.85, 76.3),
            place('Centre stop', 10.0, 76.35),
          ],
        ),
      );
      expect(await store.ignoredPlaces(pack), 0);
      expect(await store.search([pack], 'edge stop'), hasLength(1));
    });

    test('a place outside the whole box is left out, not fatal', () async {
      final pack = await store.installZip(
        await makeArchive(
          places: [...good(40), place('Far away stop', 28.6, 77.2)],
        ),
      );
      expect(await store.ignoredPlaces(pack), 1);
      expect(await store.search([pack], 'far away'), isEmpty);
      expect(await store.search([pack], 'good stop 7'), isNotEmpty);
    });

    test(
      'kinds of place this version does not know are left out quietly',
      () async {
        // Most of the list is a kind that a newer pack added: still no damage.
        final pack = await store.installZip(
          await makeArchive(
            places: [
              ...good(4),
              for (var i = 0; i < 6; i++)
                place('Clinic $i', 10.0, 76.3, type: 'hospital'),
            ],
          ),
        );
        expect(await store.ignoredPlaces(pack), 6);
        expect(await store.search([pack], 'clinic'), isEmpty);
        expect(await store.search([pack], 'good stop'), hasLength(4));
      },
    );

    test('a few malformed entries are skipped and the rest work', () async {
      final pack = await store.installZip(
        await makeArchive(places: [...good(80), ...malformed]),
      );
      expect(await store.ignoredPlaces(pack), malformed.length);
      expect(await store.search([pack], 'good stop 5'), isNotEmpty);
      final near = await store.nearby(
        [pack],
        TravelMode.bus,
        const LatLng(9.95, 76.3),
        radiusMetres: 2000,
      );
      expect(near, isNotEmpty);
    });

    test('a list that is mostly unusable is refused as damaged', () async {
      await expectLater(
        store.installZip(await makeArchive(places: [...good(5), ...malformed])),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('too many unusable'),
          ),
        ),
      );
      expect(await store.installed(), isEmpty);
    });

    test('one malformed place in ten is allowed, one more is not', () async {
      final bad = malformed.take(5).toList();
      // 5 malformed of 50 is exactly one in ten.
      final pack = await store.installZip(
        await makeArchive(places: [...good(45), ...bad]),
      );
      expect(await store.ignoredPlaces(pack), 5);
      await store.delete(pack);
      // 6 malformed of 50 is over the limit.
      await expectLater(
        store.installZip(
          await makeArchive(places: [...good(44), ...malformed.take(6)]),
        ),
        throwsFormatException,
      );
    });

    test('a refused update leaves the installed region untouched', () async {
      final first = await store.installZip(await makeArchive(places: good(20)));
      await expectLater(
        store.installZip(await makeArchive(places: [...good(2), ...malformed])),
        throwsFormatException,
      );
      final installed = await store.installed();
      expect(installed.single.id, first.id);
      expect(await store.search(installed, 'good stop 3'), isNotEmpty);
    });

    test('the declared count must still match what the file holds', () async {
      await expectLater(
        store.installZip(await makeArchive(places: good(10), placeCount: 12)),
        throwsFormatException,
      );
      await expectLater(
        store.installZip(await makeArchive(places: good(10), placeCount: 8)),
        throwsFormatException,
      );
    });

    test('the box test ignores the outline, and the outline test does not ignore the box', () {
      final pack = OfflinePack.fromJson({
        'schema': 1,
        'id': 'edge-region',
        'name': 'Edge region',
        'bounds': {'south': 9, 'west': 76, 'north': 12, 'east': 79},
        'minZoom': 7,
        'maxZoom': 14,
        'placeCount': 1,
        'coverage': outline,
      }, root);
      // In the box but in no part of the outline.
      expect(pack.withinBounds(11, 78), isTrue);
      expect(pack.contains(11, 78), isFalse);
      // Outside the box is outside both.
      expect(pack.withinBounds(20, 78), isFalse);
      expect(pack.contains(20, 78), isFalse);
    });
  });

  group('copying a download to disk', () {
    late File target;
    late IOSink sink;

    setUp(() {
      target = File('${root.path}/body.bin');
      sink = target.openWrite();
    });

    Stream<List<int>> chunks(int count, {void Function(int)? onSent}) async* {
      for (var i = 0; i < count; i++) {
        onSent?.call(i);
        yield List.filled(10, i);
        await Future<void>.delayed(Duration.zero);
      }
    }

    test('writes every chunk and reports progress', () async {
      final progress = <(int, int?)>[];
      await OfflinePackStore.copyBody(
        chunks(3),
        sink,
        maxBytes: 100,
        total: 30,
        onProgress: (received, total) => progress.add((received, total)),
      );
      await sink.close();
      expect(await target.length(), 30);
      expect(progress, [(10, 30), (20, 30), (30, 30)]);
    });

    test(
      'stops at the next chunk after a cancel and keeps nothing after it',
      () async {
        var cancelled = false;
        var sent = 0;
        final future = OfflinePackStore.copyBody(
          chunks(50, onSent: (i) => sent = i + 1),
          sink,
          maxBytes: 1000,
          isCancelled: () => cancelled,
          onProgress: (received, _) {
            if (received >= 20) cancelled = true;
          },
        );
        await expectLater(future, throwsA(isA<OfflineDownloadCancelled>()));
        await sink.close();
        expect(
          await target.length(),
          20,
          reason: 'nothing written after the cancel',
        );
        expect(sent, lessThan(10), reason: 'the body was not read to the end');
      },
    );

    test('a cancel before the first chunk writes nothing', () async {
      await expectLater(
        OfflinePackStore.copyBody(
          chunks(3),
          sink,
          maxBytes: 100,
          isCancelled: () => true,
        ),
        throwsA(isA<OfflineDownloadCancelled>()),
      );
      await sink.close();
      expect(await target.length(), 0);
    });

    test('refuses a body larger than the limit', () async {
      await expectLater(
        OfflinePackStore.copyBody(chunks(5), sink, maxBytes: 25),
        throwsFormatException,
      );
      await sink.close();
      expect(
        await target.length(),
        20,
        reason: 'the oversized chunk is not written',
      );
    });
  });

  group('size on disk', () {
    test('adds up every file in the region, including nested tiles', () async {
      final pack = await store.installZip(await makeArchive());
      var expected = 0;
      for (final entity in pack.directory.listSync(recursive: true)) {
        if (entity is File) expected += entity.lengthSync();
      }
      expect(expected, greaterThan(0));
      expect(await store.sizeOnDisk(pack), expected);
    });

    test('grows when files are added', () async {
      final pack = await store.installZip(await makeArchive());
      final before = await store.sizeOnDisk(pack);
      File('${pack.directory.path}/extra.bin')
          .writeAsBytesSync(List.filled(1000, 1));
      expect(await store.sizeOnDisk(pack), before + 1000);
    });

    test('is zero for a region whose files are gone', () async {
      final pack = await store.installZip(await makeArchive());
      await pack.directory.delete(recursive: true);
      expect(await store.sizeOnDisk(pack), 0);
    });
  });

  test('redirects must stay on HTTPS', () {
    final from = Uri.parse('https://github.com/o/r/releases/download/v1/k.zip');
    expect(
      OfflinePackStore.redirectTarget(
        from,
        'https://objects.githubusercontent.com/x.zip',
      ).host,
      'objects.githubusercontent.com',
    );
    expect(
      OfflinePackStore.redirectTarget(from, '/other/k.zip').toString(),
      'https://github.com/other/k.zip',
    );
    expect(
      () => OfflinePackStore.redirectTarget(from, 'http://example.com/k.zip'),
      throwsFormatException,
    );
    expect(
      () => OfflinePackStore.redirectTarget(from, 'ftp://example.com/k.zip'),
      throwsFormatException,
    );
    expect(
      () => OfflinePackStore.redirectTarget(from, null),
      throwsA(isA<HttpException>()),
    );
  });

  test('nearest matches come first when a reference point is given', () async {
    final pack = await store.installZip(await makeArchive());
    final nearEdappally = await store.search(
      [pack],
      'metro',
      near: const LatLng(10.025, 76.309),
    );
    expect(nearEdappally.first.name, 'Edappally Metro');
    final nearPalarivattom = await store.search(
      [pack],
      'metro',
      near: const LatLng(10.0, 76.304),
    );
    expect(nearPalarivattom.first.name, 'Palarivattom Metro');
  });

  test('without a reference point search stops at the limit', () async {
    final pack = await store.installZip(await makeArchive());
    final one = await store.search([pack], 'kochi', limit: 1);
    expect(one.map((place) => place.name), ['Edappally Metro']);
  });

  test('a failed place read is not cached and can be retried', () async {
    final pack = await store.installZip(await makeArchive());
    final places = File('${pack.directory.path}/places.json');
    final hidden = File('${pack.directory.path}/places.hidden');
    await places.rename(hidden.path);
    await expectLater(store.search([pack], 'edappally'), throwsA(anything));
    await hidden.rename(places.path);
    expect(await store.search([pack], 'edappally'), isNotEmpty);
  });

  test('reading a large place list does not freeze the UI isolate', () async {
    const count = 200000;
    final directory = Directory('${root.path}/packs/big-region')
      ..createSync(recursive: true);
    Directory('${directory.path}/tiles').createSync();
    File('${directory.path}/pack.json').writeAsStringSync(
      jsonEncode({
        'schema': 1,
        'id': 'big-region',
        'name': 'Big region',
        'bounds': {'south': 9.8, 'west': 76.2, 'north': 10.2, 'east': 76.5},
        'minZoom': 10,
        'maxZoom': 15,
        'placeCount': count,
      }),
    );
    File('${directory.path}/places.json').writeAsStringSync(
      jsonEncode([
        for (var i = 0; i < count; i++)
          {
            'id': 'n$i',
            'name': 'Place number $i',
            'address': 'Somewhere $i',
            'latitude': 10.0 + (i % 1000) / 10000,
            'longitude': 76.3 + (i % 700) / 10000,
            'type': 'bus',
          },
      ]),
    );
    // What parsing this list on the UI isolate costs on this machine right now,
    // so the check scales with a slow or busy machine instead of a fixed time.
    final parseCost = Stopwatch()..start();
    jsonDecode(File('${directory.path}/places.json').readAsStringSync());
    parseCost.stop();
    final limit = max(parseCost.elapsedMilliseconds * 0.4, 50);

    // The longest gap between ticks of a 5 ms timer while a fresh store reads
    // and searches the list.
    Future<int> longestStall() async {
      final fresh = OfflinePackStore(Directory('${root.path}/packs'));
      final pack = (await fresh.installed()).single;
      final clock = Stopwatch()..start();
      var last = clock.elapsedMilliseconds;
      var longest = 0;
      final timer = Timer.periodic(const Duration(milliseconds: 5), (_) {
        final now = clock.elapsedMilliseconds;
        if (now - last > longest) longest = now - last;
        last = now;
      });
      final results = await fresh.search([pack], 'place number 1999');
      timer.cancel();
      expect(results, isNotEmpty);
      return longest;
    }

    // A busy machine can delay any one run, so take the best of up to six. A read
    // that parses on this isolate stalls it on every run.
    var best = await longestStall();
    for (var attempt = 1; attempt < 6 && best >= limit; attempt++) {
      best = min(best, await longestStall());
    }
    // On a desktop VM the read stalls this isolate for about 27 ms in a
    // background isolate and about 140 ms when it runs here.
    expect(
      best,
      lessThan(limit),
      reason: 'a full parse here costs ${parseCost.elapsedMilliseconds} ms',
    );
  });

  test('state coverage excludes another location inside its bounding box', () {
    final pack = OfflinePack.fromJson({
      'schema': 1,
      'id': 'sample-state',
      'name': 'Sample State',
      'bounds': {'south': 9, 'west': 76, 'north': 12, 'east': 79},
      'minZoom': 7,
      'maxZoom': 14,
      'tileMaxZoom': 12,
      'placeCount': 1,
      'coverage': {
        'type': 'Polygon',
        'coordinates': [
          [
            [76, 9],
            [77, 9],
            [77, 10],
            [76, 10],
            [76, 9],
          ],
          [
            [76.3, 9.3],
            [76.7, 9.3],
            [76.7, 9.7],
            [76.3, 9.7],
            [76.3, 9.3],
          ],
        ],
      },
    }, root);
    expect(pack.tileMaxZoom, 12);
    expect(pack.contains(9.1, 76.1), true);
    expect(pack.contains(9.5, 76.5), false);
    expect(pack.contains(11, 78), false);
  });
}
