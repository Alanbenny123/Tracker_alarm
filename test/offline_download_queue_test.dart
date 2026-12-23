import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:tracker_alarm/providers/offline_packs_provider.dart';
import 'package:tracker_alarm/services/offline_pack_store.dart';

const _megabyte = 1024 * 1024;

OfflinePack _pack(String id) => OfflinePack(
  id: id,
  name: id,
  directory: Directory(id),
  south: 8,
  west: 74,
  north: 13,
  east: 77,
  minZoom: 7,
  maxZoom: 14,
  tileMaxZoom: 14,
  placeCount: 1,
);

OfflinePackListing _listing(String id, String name, int? bytes) =>
    OfflinePackListing(
      id: id,
      name: name,
      url: Uri.parse('https://example.com/$id.zip'),
      sha256: id
          .padRight(64, '0')
          .substring(0, 64)
          .replaceAll(RegExp('[^0-9a-f]'), 'a'),
      bytes: bytes,
    );

typedef _Behaviour = Future<void> Function(
  String id,
  bool Function() cancelled,
  void Function() installing,
  void Function(int received, int? total) progress,
);

/// A store that never touches the network or the disk. What each download
/// does is decided by [behave].
class _FakeStore extends OfflinePackStore {
  _FakeStore() : super(Directory('unused'));

  final installedIds = <String>[];
  final started = <String>[];
  final checksums = <String?>[];
  final sizes = <int?>[];
  var running = 0;
  var mostAtOnce = 0;

  /// What [sizeOnDisk] reports, per region id.
  final diskBytes = <String, int>{};
  final measured = <String>[];
  final unreadable = <String>{};

  /// While set, each size reading waits for the test to answer it.
  bool gateSizes = false;
  final gates = <Completer<int>>[];

  @override
  Future<int> sizeOnDisk(OfflinePack pack) async {
    measured.add(pack.id);
    if (unreadable.contains(pack.id)) throw const FileSystemException('gone');
    if (gateSizes) {
      final gate = Completer<int>();
      gates.add(gate);
      return gate.future;
    }
    return diskBytes[pack.id] ?? 1000;
  }

  @override
  Future<void> delete(OfflinePack pack) async => installedIds.remove(pack.id);

  _Behaviour behave = (id, cancelled, installing, progress) async {
    progress(10, 100);
  };

  @override
  Future<List<OfflinePack>> installed() async => [
    for (final id in installedIds) _pack(id),
  ];

  @override
  Future<OfflinePack> download(
    Uri url, {
    String? expectedSha256,
    int? expectedBytes,
    void Function(int received, int? total)? onProgress,
    void Function()? onInstalling,
    bool Function()? isCancelled,
  }) async {
    final id = url.pathSegments.last.replaceAll('.zip', '');
    started.add(id);
    checksums.add(expectedSha256);
    sizes.add(expectedBytes);
    running++;
    mostAtOnce = max(mostAtOnce, running);
    try {
      await behave(
        id,
        isCancelled ?? () => false,
        onInstalling ?? () {},
        onProgress ?? (_, _) {},
      );
      installedIds.add(id);
      return _pack(id);
    } finally {
      running--;
    }
  }
}

/// Waits until [condition] holds, giving the running download time to act.
Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 400 && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  expect(condition(), isTrue, reason: 'timed out waiting');
}

void main() {
  late _FakeStore store;
  late OfflinePacksController controller;
  final kerala = _listing('kerala', 'Kerala', 150 * _megabyte);
  final goa = _listing('goa', 'Goa', 20 * _megabyte);
  final assam = _listing('assam', 'Assam', 40 * _megabyte);

  setUp(() {
    store = _FakeStore();
    controller = OfflinePacksController(store: store);
  });

  test(
    'regions download one at a time, in order, with their own checks',
    () async {
      // Every redraw while a run is going, with consecutive repeats collapsed.
      final seen = <String>[];
      controller.addListener(() {
        if (!controller.downloading) return;
        final label =
            '${controller.queuePosition}/${controller.queueLength} '
            '${controller.downloadName}';
        if (seen.isEmpty || seen.last != label) seen.add(label);
      });
      final summary = await controller.downloadAll([kerala, goa, assam]);

      expect(store.started, ['kerala', 'goa', 'assam']);
      expect(store.mostAtOnce, 1, reason: 'never two at once');
      expect(store.checksums, [kerala.sha256, goa.sha256, assam.sha256]);
      expect(store.sizes, [150 * _megabyte, 20 * _megabyte, 40 * _megabyte]);
      expect(summary.installed, ['Kerala', 'Goa', 'Assam']);
      expect(summary.allInstalled, isTrue);
      expect(controller.packs.map((p) => p.id), ['kerala', 'goa', 'assam']);
      expect(seen, ['1/3 Kerala', '2/3 Goa', '3/3 Assam']);
      expect(controller.downloading, isFalse);
      expect(controller.queuePosition, 0);
      expect(controller.queueLength, 0);
      expect(controller.error, isNull);
    },
  );

  test('a finished region is listed at once, not only at the end', () async {
    final packsDuringRun = <int>[];
    store.behave = (id, cancelled, installing, progress) async {
      packsDuringRun.add(controller.packs.length);
    };
    await controller.downloadAll([kerala, goa, assam]);
    expect(packsDuringRun, [0, 1, 2]);
    expect(controller.packs, hasLength(3));
  });

  test(
    'progress falls back to the listed size until the server gives one',
    () async {
      final totals = <int?>[];
      store.behave = (id, cancelled, installing, progress) async {
        progress(30, null);
        totals.add(controller.totalBytes);
        progress(60, 999);
        totals.add(controller.totalBytes);
      };
      await controller.downloadAll([kerala]);
      expect(totals, [150 * _megabyte, 999]);
    },
  );

  test(
    'a region that fails its checks is reported and the rest still install',
    () async {
      store.behave = (id, cancelled, installing, progress) async {
        if (id == 'goa') {
          throw const FormatException(
            'Offline pack failed its integrity check',
          );
        }
      };
      final summary = await controller.downloadAll([kerala, goa, assam]);
      expect(store.started, ['kerala', 'goa', 'assam']);
      expect(summary.installed, ['Kerala', 'Assam']);
      expect(summary.failed, ['Goa: Offline pack failed its integrity check']);
      expect(summary.notDownloaded, isEmpty);
      expect(summary.allInstalled, isFalse);
      expect(controller.packs.map((p) => p.id), ['kerala', 'assam']);
      expect(controller.error, contains('Could not install 1 of 3 regions'));
      expect(
        controller.error,
        contains('Goa: Offline pack failed its integrity check'),
      );
    },
  );

  group('when to stop the whole queue', () {
    final cases = <String, (Object, bool)>{
      'a lost connection': (const SocketException('no route'), true),
      'a timeout': (TimeoutException('slow'), true),
      'a TLS failure': (const HandshakeException('bad'), true),
      'a full disk': (const FileSystemException('no space'), true),
      'one missing file (HTTP 404)': (
        const HttpException('Pack download failed (404)'),
        false,
      ),
      'a damaged archive': (
        const FormatException('Invalid offline pack archive'),
        false,
      ),
    };
    for (final MapEntry(:key, value: (error, stops)) in cases.entries) {
      test('$key ${stops ? 'ends it' : 'does not'}', () async {
        store.behave = (id, cancelled, installing, progress) async {
          if (id == 'goa') throw error;
        };
        final summary = await controller.downloadAll([kerala, goa, assam]);
        if (stops) {
          expect(store.started, ['kerala', 'goa'], reason: 'Assam never tried');
          expect(summary.notDownloaded, ['Assam']);
          expect(controller.error, contains('Not downloaded: Assam'));
        } else {
          expect(store.started, ['kerala', 'goa', 'assam']);
          expect(summary.notDownloaded, isEmpty);
          expect(summary.installed, ['Kerala', 'Assam']);
        }
        expect(summary.failed, hasLength(1));
        expect(controller.downloading, isFalse);
      });
    }
  });

  test(
    'cancelling stops the download in progress and skips the queue',
    () async {
      store.behave = (id, cancelled, installing, progress) async {
        while (!cancelled()) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        throw const OfflineDownloadCancelled();
      };
      final run = controller.downloadAll([kerala, goa, assam]);
      await _until(() => store.started.contains('kerala'));
      expect(controller.cancelRequested, isFalse);
      controller.cancelDownload();
      expect(controller.cancelRequested, isTrue);

      final summary = await run;
      expect(summary.cancelled, isTrue);
      expect(summary.installed, isEmpty);
      expect(summary.notDownloaded, ['Kerala', 'Goa', 'Assam']);
      expect(store.started, ['kerala'], reason: 'nothing else was started');
      expect(controller.packs, isEmpty);
      expect(controller.error, isNull, reason: 'cancelling is not an error');
      expect(controller.downloading, isFalse);
      expect(controller.cancelRequested, isFalse);
    },
  );

  test(
    'cancelling while a region unpacks lets it finish, then stops',
    () async {
      final unpack = Completer<void>();
      store.behave = (id, cancelled, installing, progress) async {
        installing();
        await unpack.future;
      };
      final run = controller.downloadAll([kerala, goa, assam]);
      await _until(() => controller.installing);
      controller.cancelDownload();
      unpack.complete();

      final summary = await run;
      expect(summary.installed, [
        'Kerala',
      ], reason: 'the unpack was not abandoned');
      expect(summary.notDownloaded, ['Goa', 'Assam']);
      expect(summary.cancelled, isTrue);
      expect(store.started, ['kerala']);
      expect(controller.packs.map((p) => p.id), ['kerala']);
    },
  );

  test('cancelling with nothing running does nothing', () {
    var changes = 0;
    controller.addListener(() => changes++);
    controller.cancelDownload();
    expect(controller.cancelRequested, isFalse);
    expect(changes, 0);
  });

  test('a second run is ignored while one is going', () async {
    final release = Completer<void>();
    store.behave = (id, cancelled, installing, progress) => release.future;
    final first = controller.downloadAll([kerala]);
    await _until(() => store.started.isNotEmpty);

    final second = await controller.downloadAll([goa, assam]);
    expect(second.installed, isEmpty);
    expect(store.started, ['kerala'], reason: 'the second run never started');
    release.complete();
    expect((await first).installed, ['Kerala']);
  });

  test('an empty list does nothing', () async {
    var changes = 0;
    controller.addListener(() => changes++);
    final summary = await controller.downloadAll([]);
    expect(summary.installed, isEmpty);
    expect(summary.allInstalled, isTrue);
    expect(changes, 0);
  });

  test('a single typed link reports its failure plainly', () async {
    store.behave = (id, cancelled, installing, progress) async {
      throw const FormatException('Offline pack is too large');
    };
    final summary = await controller.download(
      Uri.parse('https://example.com/custom.zip'),
    );
    expect(summary.installed, isEmpty);
    expect(
      controller.error,
      'Could not download offline map: Offline pack is too large',
    );
    expect(store.checksums, [null], reason: 'a typed link has no checksum');
  });

  test('a failed single region is named in the message', () async {
    store.behave = (id, cancelled, installing, progress) async {
      throw const FormatException('Offline pack has too many unusable places');
    };
    final summary = await controller.downloadAll([goa]);
    expect(summary.installed, isEmpty);
    expect(
      controller.error,
      'Could not download Goa: Offline pack has too many unusable places',
    );
  });

  test('a failure message can be dismissed', () async {
    store.behave = (id, cancelled, installing, progress) async {
      throw const FormatException('boom');
    };
    await controller.downloadAll([goa]);
    expect(controller.error, isNotNull);
    var changes = 0;
    controller.addListener(() => changes++);
    controller.dismissError();
    expect(controller.error, isNull);
    expect(changes, 1);
    controller.dismissError();
    expect(changes, 1, reason: 'nothing to dismiss, nothing to redraw');
  });

  test('a later run starts clean after a failed one', () async {
    store.behave = (id, cancelled, installing, progress) async {
      throw const SocketException('offline');
    };
    await controller.downloadAll([kerala, goa]);
    expect(controller.error, isNotNull);

    store.behave = (id, cancelled, installing, progress) async {};
    final summary = await controller.downloadAll([kerala]);
    expect(summary.allInstalled, isTrue);
    expect(controller.error, isNull);
  });

  group('sizes on disk', () {
    test('appear for each region, and the total waits for every one', () async {
      store.diskBytes.addAll({'kerala': 38 * _megabyte, 'goa': 12 * _megabyte});
      await controller.downloadAll([kerala, goa]);
      await _until(() => controller.totalPackBytes != null);
      expect(controller.packBytes, {
        'kerala': 38 * _megabyte,
        'goa': 12 * _megabyte,
      });
      expect(controller.totalPackBytes, 50 * _megabyte);
    });

    test('there is no total while a region is still being measured', () async {
      store.gateSizes = true;
      await controller.downloadAll([kerala, goa]);
      await _until(() => store.gates.isNotEmpty);
      expect(controller.totalPackBytes, isNull);
      store.gates.first.complete(5);
      await _until(() => store.gates.length == 2);
      expect(
        controller.totalPackBytes,
        isNull,
        reason: 'Goa is not counted yet',
      );
      store.gates.last.complete(7);
      await _until(() => controller.totalPackBytes != null);
      expect(controller.totalPackBytes, 12);
      expect(store.measured, [
        'kerala',
        'goa',
      ], reason: 'installing Goa did not make Kerala be counted twice');
    });

    test('there is no total with nothing installed', () {
      expect(controller.totalPackBytes, isNull);
    });

    test('a region that is installed again is measured again', () async {
      store.diskBytes['kerala'] = 100;
      await controller.downloadAll([kerala]);
      await _until(() => controller.packBytes['kerala'] == 100);
      store.diskBytes['kerala'] = 250;
      await controller.downloadAll([kerala]);
      await _until(() => controller.packBytes['kerala'] == 250);
    });

    test(
      'a reading that began before a reinstall cannot store the old size',
      () async {
        final seen = <int?>[];
        controller.addListener(() => seen.add(controller.packBytes['kerala']));
        store.gateSizes = true;
        await controller.downloadAll([kerala]);
        await _until(() => store.gates.length == 1); // measuring the first copy
        await controller.downloadAll([kerala]); // replaces it meanwhile
        store.gates[0].complete(100); // the old copy's size arrives late
        await _until(() => store.gates.length == 2); // measured again
        store.gates[1].complete(250);
        await _until(() => controller.packBytes['kerala'] == 250);
        expect(
          seen,
          isNot(contains(100)),
          reason: 'the stale size was never shown',
        );
      },
    );

    test('deleting a region forgets its size and the total follows', () async {
      store.diskBytes.addAll({'kerala': 40, 'goa': 2});
      await controller.downloadAll([kerala, goa]);
      await _until(() => controller.totalPackBytes == 42);
      await controller.delete(controller.packs.first);
      expect(controller.packBytes.containsKey('kerala'), isFalse);
      expect(controller.totalPackBytes, 2);
    });

    test(
      'an unreadable region is skipped without blocking or looping',
      () async {
        store.diskBytes['kerala'] = 9;
        store.unreadable.add('goa');
        await controller.downloadAll([kerala, goa]);
        await _until(() => controller.packBytes.containsKey('kerala'));
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(controller.packBytes.containsKey('goa'), isFalse);
        expect(controller.totalPackBytes, isNull);
        expect(
          store.measured.where((id) => id == 'goa'),
          hasLength(1),
          reason: 'tried once, not again and again',
        );
      },
    );

    test(
      'measuring that finishes after the controller is gone is harmless',
      () async {
        store.gateSizes = true;
        await controller.downloadAll([kerala]);
        await _until(() => store.gates.isNotEmpty);
        controller.dispose();
        store.gates.first.complete(5);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      },
    );
  });
}
