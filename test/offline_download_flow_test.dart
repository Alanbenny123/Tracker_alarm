import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:tracker_alarm/features/map/offline_maps_screen.dart';
import 'package:tracker_alarm/models/offline_map_args.dart';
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
      OfflinePackListing(
        id: 'assam',
        name: 'Assam',
        url: Uri.parse('https://example.com/assam.zip'),
        sha256: 'c' * 64,
        bytes: 40 * _megabyte,
      ),
    ];
  }

  final calls = <({Uri url, String? sha256, int? bytes, String? name})>[];

  @override
  Future<void> refreshCatalog() async {}

  /// The ids passed to each [downloadAll], in catalog order as received.
  final batches = <List<String>>[];
  var cancels = 0;

  @override
  Future<OfflineDownloadSummary> download(
    Uri url, {
    String? sha256,
    int? bytes,
    String? name,
  }) async {
    calls.add((url: url, sha256: sha256, bytes: bytes, name: name));
    if (addsRegion) {
      final id = url.pathSegments.last.replaceAll('.zip', '');
      if (!packs.any((pack) => pack.id == id)) {
        packs = [...packs, _installedRegion(id, name ?? id)];
      }
    }
    return OfflineDownloadSummary(installed: [name ?? 'offline map']);
  }

  /// When true, a download leaves its region installed, as a real one does.
  bool addsRegion = false;

  @override
  Future<OfflineDownloadSummary> downloadAll(
    List<OfflinePackListing> listings,
  ) async {
    batches.add([for (final listing in listings) listing.id]);
    return OfflineDownloadSummary(
      installed: [for (final listing in listings) listing.name],
    );
  }

  @override
  void cancelDownload() => cancels++;

  /// Changes state the way a running download would, then redraws.
  void show(void Function() change) {
    change();
    notifyListeners();
  }
}

OfflinePack _installedRegion(String id, String name, {int places = 3}) =>
    OfflinePack(
      id: id,
      name: name,
      directory: Directory(id),
      south: 8,
      west: 74,
      north: 13,
      east: 77,
      minZoom: 7,
      maxZoom: 14,
      tileMaxZoom: 14,
      placeCount: places,
    );

OfflinePack _installedKerala() => _installedRegion('kerala', 'Kerala');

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
      expect(
        controller.calls,
        isEmpty,
        reason: 'a tap alone must not start it',
      );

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
      expect(find.text('Kerala installed'), findsOneWidget);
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
      expect(find.text('Could not download offline map: boom'), findsOneWidget);
      expect(
        top(tester, 'Could not download offline map: boom'),
        lessThan(top(tester, 'Installed regions')),
      );
    });

    testWidgets('a failure can be dismissed, and stays gone', (tester) async {
      await openScreen(tester);
      controller.show(
        () => controller.error = 'Could not download Bihar: boom',
      );
      await tester.pump();
      expect(find.text('Could not download Bihar: boom'), findsOneWidget);
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump();
      expect(find.text('Could not download Bihar: boom'), findsNothing);
      expect(find.byTooltip('Dismiss'), findsNothing);
      expect(controller.error, isNull);
    });

    testWidgets('nothing is shown at the top when idle', (tester) async {
      await openScreen(tester);
      expect(find.textContaining('Downloading'), findsNothing);
      expect(find.textContaining('Could not'), findsNothing);
      expect(find.byIcon(Icons.error_outline), findsNothing);
    });
  });

  group('choosing several regions', () {
    Finder inDialog(String text) => find.descendant(
      of: find.byType(AlertDialog),
      matching: find.text(text),
    );

    Future<void> startSelecting(WidgetTester tester) async {
      await openScreen(tester);
      await tester.tap(find.text('Select several'));
      await tester.pump();
    }

    testWidgets(
      'shows a checkbox per region and no Download bar until one is picked',
      (tester) async {
        await startSelecting(tester);
        expect(find.byType(CheckboxListTile), findsNWidgets(3));
        expect(find.text('Done'), findsOneWidget);
        expect(find.textContaining('Download 1 region'), findsNothing);
        expect(find.textContaining('Download 0'), findsNothing);
      },
    );

    testWidgets('the Download bar counts and sizes what is picked', (
      tester,
    ) async {
      await startSelecting(tester);
      await tester.tap(find.text('Kerala'));
      await tester.pump();
      expect(find.text('Download 1 region (about 150 MB)'), findsOneWidget);
      await tester.tap(find.text('Assam'));
      await tester.pump();
      expect(find.text('Download 2 regions (about 190 MB)'), findsOneWidget);
      await tester.tap(find.text('Kerala'));
      await tester.pump();
      expect(find.text('Download 1 region (about 40.0 MB)'), findsOneWidget);
    });

    testWidgets('confirming starts one queued run, in catalog order', (
      tester,
    ) async {
      await startSelecting(tester);
      await tester.tap(find.text('Assam'));
      await tester.tap(find.text('Kerala'));
      await tester.pump();
      await tester.tap(find.textContaining('Download 2 regions'));
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.text('Download 2 regions?'), findsOneWidget);
      expect(
        find.textContaining('Kerala and Assam (about 190 MB in all)'),
        findsOneWidget,
      );
      expect(find.textContaining('one at a time'), findsOneWidget);
      expect(controller.batches, isEmpty, reason: 'not before confirming');

      await tester.tap(inDialog('Download'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(controller.batches, [
        ['kerala', 'assam'],
      ], reason: 'catalog order, not tap order');
      expect(find.text('Installed all 2 regions.'), findsOneWidget);
      expect(
        find.byType(CheckboxListTile),
        findsNothing,
        reason: 'back to normal',
      );
      expect(find.text('Select several'), findsOneWidget);
    });

    testWidgets(
      'cancelling the question downloads nothing and keeps the picks',
      (tester) async {
        await startSelecting(tester);
        await tester.tap(find.text('Kerala'));
        await tester.tap(find.text('Goa'));
        await tester.pump();
        await tester.tap(find.textContaining('Download 2 regions'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.tap(inDialog('Cancel'));
        await tester.pump(const Duration(milliseconds: 400));
        expect(controller.batches, isEmpty);
        expect(find.textContaining('Download 2 regions'), findsOneWidget);
        expect(find.byType(CheckboxListTile), findsNWidgets(3));
      },
    );

    testWidgets('a region with no listed size means the total is not claimed', (
      tester,
    ) async {
      await startSelecting(tester);
      await tester.tap(find.text('Kerala'));
      await tester.tap(find.text('Goa'));
      await tester.pump();
      expect(find.text('Download 2 regions'), findsOneWidget);
      await tester.tap(find.text('Download 2 regions'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.textContaining('Kerala and Goa.'), findsOneWidget);
      expect(find.textContaining('in all'), findsNothing);
    });

    testWidgets(
      'an installed region is marked as an update and the question says so',
      (tester) async {
        await startSelecting(tester);
        controller.show(() => controller.packs = [_installedKerala()]);
        await tester.pump();
        expect(
          find.textContaining('Installed · will be updated'),
          findsOneWidget,
        );
        await tester.tap(find.widgetWithText(CheckboxListTile, 'Kerala'));
        await tester.tap(find.text('Assam'));
        await tester.pump();
        await tester.tap(find.textContaining('Download 2 regions'));
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          find.textContaining('1 of them replaces a copy you already have'),
          findsOneWidget,
        );
      },
    );

    testWidgets('Select all, Clear and Done', (tester) async {
      await startSelecting(tester);
      await tester.tap(find.text('Select all'));
      await tester.pump();
      expect(find.textContaining('Download 3 regions'), findsOneWidget);
      await tester.tap(find.text('Clear'));
      await tester.pump();
      expect(find.textContaining('Download 3'), findsNothing);
      await tester.tap(find.text('Select all'));
      await tester.pump();
      await tester.tap(find.text('Done'));
      await tester.pump();
      expect(find.byType(CheckboxListTile), findsNothing);
      expect(find.textContaining('Download 3'), findsNothing);
      // Starting again begins with nothing picked.
      await tester.tap(find.text('Select several'));
      await tester.pump();
      expect(find.textContaining('Download 3'), findsNothing);
    });

    testWidgets('Select all covers only the regions the search shows', (
      tester,
    ) async {
      await startSelecting(tester);
      await tester.enterText(find.byType(TextField).first, 'ker');
      await tester.pump();
      await tester.tap(find.text('Select all'));
      await tester.pump();
      expect(find.text('Download 1 region (about 150 MB)'), findsOneWidget);
    });

    testWidgets('selecting cannot start while a download is running', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() => controller.downloading = true);
      await tester.pump();
      final button = tester.widget<TextButton>(
        find.widgetWithText(TextButton, 'Select several'),
      );
      expect(button.onPressed, isNull);
    });

    testWidgets('there is nothing to select before the list has loaded', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() => controller.catalog = []);
      await tester.pump();
      expect(find.text('Select several'), findsNothing);
    });
  });

  group('the queue banner', () {
    void running(void Function() change, {int position = 2, int length = 5}) {
      controller.show(() {
        controller.downloading = true;
        controller.downloadName = 'Goa';
        controller.queuePosition = position;
        controller.queueLength = length;
        controller.receivedBytes = 5 * _megabyte;
        controller.totalBytes = 20 * _megabyte;
        change();
      });
    }

    testWidgets('says which region it is on, and Cancel stops the run', (
      tester,
    ) async {
      await openScreen(tester);
      running(() {});
      await tester.pump();
      expect(find.text('Downloading Goa (2 of 5)…'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pump();
      expect(controller.cancels, 1);
    });

    testWidgets('a single download shows no count', (tester) async {
      await openScreen(tester);
      running(() {}, position: 1, length: 1);
      await tester.pump();
      expect(find.text('Downloading Goa…'), findsOneWidget);
      expect(find.textContaining('of 1'), findsNothing);
    });

    testWidgets('while unpacking, more queued means Stop after this one', (
      tester,
    ) async {
      await openScreen(tester);
      running(() => controller.installing = true);
      await tester.pump();
      expect(
        find.text('Checking and installing Goa (2 of 5)…'),
        findsOneWidget,
      );
      expect(find.text('Cancel'), findsNothing);
      await tester.tap(find.text('Stop after this one'));
      await tester.pump();
      expect(controller.cancels, 1);
    });

    testWidgets(
      'while unpacking the last one there is nothing left to cancel',
      (tester) async {
        await openScreen(tester);
        running(() => controller.installing = true, position: 5, length: 5);
        await tester.pump();
        expect(find.text('Cancel'), findsNothing);
        expect(find.text('Stop after this one'), findsNothing);
      },
    );

    testWidgets('after Cancel it says so and offers nothing more', (
      tester,
    ) async {
      await openScreen(tester);
      running(() => controller.cancelRequested = true);
      await tester.pump();
      expect(find.text('Cancelling…'), findsOneWidget);
      expect(find.text('Cancel'), findsNothing);
    });
  });

  group('what is installed', () {
    testWidgets('a region shows its size and a readable place count', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() {
        controller.packs = [
          _installedRegion('kerala', 'Kerala', places: 52000),
        ];
        controller.packBytes['kerala'] = 38 * _megabyte;
      });
      await tester.pump();
      expect(find.text('38.0 MB · 52,000 places · zoom 7–14'), findsOneWidget);
    });

    testWidgets('without a size yet it still shows the places and zoom', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() {
        controller.packs = [
          _installedRegion('kerala', 'Kerala', places: 1234567),
        ];
      });
      await tester.pump();
      expect(find.text('1,234,567 places · zoom 7–14'), findsOneWidget);
    });

    testWidgets('a total line says how much room the regions take', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() {
        controller.packs = [_installedKerala()];
        controller.packBytes['kerala'] = 38 * _megabyte;
      });
      await tester.pump();
      expect(find.text('On this phone: 38.0 MB in 1 region'), findsOneWidget);

      controller.show(() {
        controller.packs = [_installedKerala(), _installedRegion('goa', 'Goa')];
        controller.packBytes['goa'] = 120 * _megabyte;
      });
      await tester.pump();
      expect(find.text('On this phone: 158 MB in 2 regions'), findsOneWidget);
    });

    testWidgets('no total is claimed while any region is unmeasured', (
      tester,
    ) async {
      await openScreen(tester);
      controller.show(() {
        controller.packs = [_installedKerala(), _installedRegion('goa', 'Goa')];
        controller.packBytes['kerala'] = 38 * _megabyte;
      });
      await tester.pump();
      expect(find.textContaining('On this phone'), findsNothing);
    });

    testWidgets('no total line with nothing installed', (tester) async {
      await openScreen(tester);
      expect(find.textContaining('On this phone'), findsNothing);
    });
  });

  group('offering the map after a download', () {
    String? pickedRegion;

    Future<void> openWithRouter(WidgetTester tester) async {
      controller = _Controller()..addsRegion = true;
      pickedRegion = null;
      tester.view.physicalSize = const Size(400, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      final router = GoRouter(
        routes: [
          GoRoute(path: '/', builder: (_, _) => const OfflineMapsScreen()),
          GoRoute(
            path: '/pick',
            builder: (_, state) {
              pickedRegion = (state.extra as OfflineMapArgs).packId;
              return const Scaffold(body: Text('The map screen'));
            },
          ),
        ],
      );
      await tester.pumpWidget(
        ProviderScope(
          overrides: [offlinePacksProvider.overrideWith((ref) => controller)],
          child: MaterialApp.router(routerConfig: router),
        ),
      );
      await tester.pump();
    }

    Future<void> downloadKerala(WidgetTester tester) async {
      await tester.tap(find.text('Kerala'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Download'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
    }

    testWidgets('the message names the region and opens its map', (
      tester,
    ) async {
      await openWithRouter(tester);
      await downloadKerala(tester);
      expect(find.text('Kerala installed'), findsOneWidget);
      // The message slides up from the screen edge before it can be tapped.
      await tester.pump(const Duration(milliseconds: 600));
      expect(find.text('Use on map'), findsOneWidget);

      await tester.tap(find.text('Use on map'));
      await tester.pumpAndSettle();
      expect(find.text('The map screen'), findsOneWidget);
      expect(pickedRegion, 'kerala');
    });

    testWidgets('a pasted link also offers the region that arrived', (
      tester,
    ) async {
      await openWithRouter(tester);
      final linkField = find.widgetWithText(TextField, 'Pack link (HTTPS)');
      // The list is built lazily, so the field only exists once scrolled to.
      await tester.scrollUntilVisible(
        linkField,
        300,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(linkField, 'https://example.com/custom.zip');
      await tester.ensureVisible(find.text('Download pack'));
      await tester.tap(find.text('Download pack'));
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Offline map installed.'), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.text('Use on map'));
      await tester.pumpAndSettle();
      expect(pickedRegion, 'custom');
    });

    testWidgets('picking several regions offers no single map', (tester) async {
      await openWithRouter(tester);
      await tester.tap(find.text('Select several'));
      await tester.pump();
      await tester.tap(find.text('Kerala'));
      await tester.tap(find.text('Assam'));
      await tester.pump();
      await tester.tap(find.textContaining('Download 2 regions'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Download'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Installed all 2 regions.'), findsOneWidget);
      expect(find.text('Use on map'), findsNothing);
    });

    testWidgets('no button when the region did not actually arrive', (
      tester,
    ) async {
      await openWithRouter(tester);
      controller.addsRegion =
          false; // the download "succeeds" but nothing is installed
      await downloadKerala(tester);
      expect(find.text('Kerala installed'), findsOneWidget);
      expect(find.text('Use on map'), findsNothing);
    });

    testWidgets('without a router there is still a message, just no button', (
      tester,
    ) async {
      await openScreen(tester);
      controller.addsRegion = true;
      await tester.tap(find.text('Kerala'));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.tap(
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Download'),
        ),
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Kerala installed'), findsOneWidget);
      expect(find.text('Use on map'), findsNothing);
    });
  });
}
