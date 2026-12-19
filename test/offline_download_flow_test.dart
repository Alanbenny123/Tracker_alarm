import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tracker_alarm/features/map/offline_maps_screen.dart';
import 'package:tracker_alarm/providers/offline_packs_provider.dart';
import 'package:tracker_alarm/services/offline_pack_store.dart';

const _megabyte = 1024 * 1024;

class _Controller extends OfflinePacksController {
  _Controller() {
    catalog = [
      OfflinePackListing(
        id: 'kerala',
        name: 'Kerala',
        url: Uri.parse('https://example.com/kerala.zip'),
        sha256: 'a' * 64,
        bytes: 150 * _megabyte,
      ),
      OfflinePackListing(
        id: 'goa',
        name: 'Goa',
        url: Uri.parse('https://example.com/goa.zip'),
        sha256: 'b' * 64,
      ),
    ];
  }

  final calls = <({Uri url, String? sha256, int? bytes, String? name})>[];

  @override
  Future<void> refreshCatalog() async {}

  @override
  Future<void> download(
    Uri url, {
    String? sha256,
    int? bytes,
    String? name,
  }) async {
    calls.add((url: url, sha256: sha256, bytes: bytes, name: name));
  }

  /// Changes state the way a running download would, then redraws.
  void show(void Function() change) {
    change();
    notifyListeners();
  }
}

OfflinePack _installedKerala() => OfflinePack(
  id: 'kerala',
  name: 'Kerala',
  directory: Directory('kerala'),
  south: 8,
  west: 74,
  north: 13,
  east: 77,
  minZoom: 7,
  maxZoom: 14,
  tileMaxZoom: 14,
  placeCount: 3,
);

void main() {
  late _Controller controller;

  /// Tall by default so every tile is built and tappable; pass a small [size]
  /// to make the list scroll.
  Future<void> openScreen(
    WidgetTester tester, {
    Size size = const Size(400, 1000),
  }) async {
    controller = _Controller();
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [offlinePacksProvider.overrideWith((ref) => controller)],
        child: const MaterialApp(home: OfflineMapsScreen()),
      ),
    );
    await tester.pump();
  }

  double top(WidgetTester tester, String text) =>
      tester.getTopLeft(find.text(text)).dy;

  group('confirming a download', () {
    testWidgets('tapping a region asks first, and Cancel downloads nothing', (
      tester,
    ) async {
      await openScreen(tester);
      await tester.tap(find.text('Kerala'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Download Kerala?'), findsOneWidget);
      expect(find.textContaining('about 150 MB'), findsOneWidget);
      expect(controller.calls, isEmpty, reason: 'a tap alone must not start it');

      await tester.tap(find.text('Cancel'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlertDialog), findsNothing);
      expect(controller.calls, isEmpty);
    });

    testWidgets('confirming downloads it with its checksum, size and name', (
      tester,
    ) async {
      await openScreen(tester);
      await tester.tap(find.text('Kerala'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(find.text('Download'));
      await tester.pump(const Duration(milliseconds: 400));

      final call = controller.calls.single;
      expect(call.url, Uri.parse('https://example.com/kerala.zip'));
      expect(call.sha256, 'a' * 64);
      expect(call.bytes, 150 * _megabyte);
      expect(call.name, 'Kerala');
      expect(find.text('Offline map installed.'), findsOneWidget);
    });

    testWidgets('a region with no listed size does not claim one', (
      tester,
    ) async {
      await openScreen(tester);
      await tester.tap(find.text('Goa'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Download Goa?'), findsOneWidget);
      expect(find.textContaining('about'), findsNothing);
    });

    testWidgets('an installed region asks to update instead', (tester) async {
      await openScreen(tester);
      controller.show(() => controller.packs = [_installedKerala()]);
      await tester.pump();
      await tester.tap(find.text('Installed · tap to update'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Update Kerala?'), findsOneWidget);
      expect(find.textContaining('replaced only after'), findsOneWidget);
      await tester.tap(find.text('Update'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.calls.single.name, 'Kerala');
    });

    testWidgets('regions cannot be tapped while a download is running', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() => controller.downloading = true);
      await tester.pump();
      await tester.tap(find.text('Goa'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byType(AlertDialog), findsNothing);
      expect(controller.calls, isEmpty);
    });
  });

  group('showing the download', () {
    testWidgets('progress sits at the top and stays while the list scrolls', (
      tester,
    ) async {
      await openScreen(tester, size: const Size(400, 500));
      controller.show(() {
        controller.downloading = true;
        controller.downloadName = 'Kerala';
        controller.receivedBytes = 35 * _megabyte;
        controller.totalBytes = 150 * _megabyte;
      });
      await tester.pump();

      expect(find.text('Downloading Kerala…'), findsOneWidget);
      expect(find.text('35.0 MB of 150 MB · 23%'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator).first,
            )
            .value,
        closeTo(35 / 150, 0.001),
      );

      // Above everything on the screen, including the first heading.
      final banner = top(tester, 'Downloading Kerala…');
      expect(banner, lessThan(top(tester, 'Installed regions')));
      expect(banner, lessThan(150));

      // Scroll the list well away: the banner must not move with it.
      expect(find.text('Installed regions').hitTestable(), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pump();
      expect(
        find.text('Installed regions').hitTestable(),
        findsNothing,
        reason: 'the list really did scroll away',
      );
      expect(top(tester, 'Downloading Kerala…'), banner);
      expect(find.text('Downloading Kerala…').hitTestable(), findsOneWidget);
    });

    testWidgets('an unknown size shows bytes received and a generic name', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() {
        controller.downloading = true;
        controller.receivedBytes = (12.5 * _megabyte).round();
        controller.totalBytes = null;
      });
      await tester.pump();
      expect(find.text('Downloading offline map…'), findsOneWidget);
      expect(find.text('12.5 MB downloaded'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('once it has arrived it says it is checking and installing', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() {
        controller.downloading = true;
        controller.installing = true;
        controller.downloadName = 'Kerala';
        controller.receivedBytes = 150 * _megabyte;
        controller.totalBytes = 150 * _megabyte;
      });
      await tester.pump();
      expect(find.text('Checking and installing Kerala…'), findsOneWidget);
      expect(find.textContaining('Keep the app open'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator).first,
            )
            .value,
        isNull,
        reason: 'a bar stuck at 100% would look frozen',
      );
    });

    testWidgets('a failed download is explained at the top, not the bottom', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(
        () => controller.error = 'Could not download offline map: boom',
      );
      await tester.pump();
      expect(
        find.text('Could not download offline map: boom'),
        findsOneWidget,
      );
      expect(
        top(tester, 'Could not download offline map: boom'),
        lessThan(top(tester, 'Installed regions')),
      );
    });

    testWidgets('nothing is shown at the top when idle', (tester) async {
      await openScreen(tester);
      expect(find.textContaining('Downloading'), findsNothing);
      expect(find.textContaining('Could not'), findsNothing);
      expect(find.byIcon(Icons.error_outline), findsNothing);
    });
  });
}
