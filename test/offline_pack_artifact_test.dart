import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tracker_alarm/services/offline_pack_store.dart';

/// One built ZIP to check.
const artifactPath = String.fromEnvironment('OFFLINE_PACK_PATH');

/// A folder of built ZIPs to check, such as offline-packs/builds.
const artifactDirectory = String.fromEnvironment('OFFLINE_PACK_DIR');

void main() {
  test(
    'a built offline pack installs and reads in the app',
    () async {
      final temp = await Directory.systemTemp.createTemp(
        'verify-offline-pack-',
      );
      try {
        final store = OfflinePackStore(Directory('${temp.path}/packs'));
        final pack = await store.installZip(File(artifactPath));
        final installed = await store.installed();
        expect(installed.length, 1);
        expect(installed.single.id, pack.id);
        expect(installed.single.placeCount, greaterThan(0));
        expect(
          await store.ignoredPlaces(pack),
          0,
          reason: 'places the app would leave out',
        );
      } finally {
        await temp.delete(recursive: true);
      }
    },
    skip: artifactPath.isEmpty
        ? 'Pass OFFLINE_PACK_PATH to verify a built pack'
        : null,
  );

  // Run this before publishing a catalog. It installs every pack the way the
  // app does, so a pack the app would refuse is found here, not by a person
  // tapping Download. It is also stricter than the app: a pack that makes the
  // app leave out even one place is reported, so builder problems show up.
  test(
    'every built pack in a folder installs, with no place left out',
    () async {
      final zips =
          Directory(artifactDirectory)
              .listSync()
              .whereType<File>()
              .where((file) => file.path.endsWith('.zip'))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
      expect(zips, isNotEmpty, reason: 'no .zip files in $artifactDirectory');
      final temp = await Directory.systemTemp.createTemp(
        'verify-offline-packs-',
      );
      final problems = <String>[];
      try {
        for (var i = 0; i < zips.length; i++) {
          final name = zips[i].path.split('/').last;
          final store = OfflinePackStore(Directory('${temp.path}/$i'));
          try {
            final pack = await store.installZip(zips[i]);
            final ignored = await store.ignoredPlaces(pack);
            if (ignored > 0) {
              problems.add('$name: the app would leave out $ignored places');
            }
            if (pack.placeCount == 0) problems.add('$name: it has no places');
          } catch (e) {
            problems.add('$name: the app would refuse it ($e)');
          } finally {
            final root = Directory('${temp.path}/$i');
            if (await root.exists()) await root.delete(recursive: true);
          }
        }
      } finally {
        await temp.delete(recursive: true);
      }
      expect(problems, isEmpty, reason: '\n${problems.join('\n')}');
    },
    timeout: const Timeout(Duration(minutes: 30)),
    skip: artifactDirectory.isEmpty
        ? 'Pass OFFLINE_PACK_DIR to verify every built pack'
        : null,
  );
}
