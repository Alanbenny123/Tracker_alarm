import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tracker_alarm/features/map/destination_picker_screen.dart';
import 'package:tracker_alarm/models/travel_mode.dart';
import 'package:tracker_alarm/providers/app_providers.dart';
import 'package:tracker_alarm/providers/offline_packs_provider.dart';
import 'package:tracker_alarm/services/connectivity_probe.dart';
import 'package:tracker_alarm/services/offline_pack_store.dart';

import 'helpers/alarm_fakes.dart';

OfflinePack _pack(
  String id,
  String name, {
  double south = 8,
  double west = 74,
  double north = 13,
  double east = 77,
}) => OfflinePack(
  id: id,
  name: name,
  directory: Directory.systemTemp,
  south: south,
  west: west,
  north: north,
  east: east,
  minZoom: 7,
  maxZoom: 14,
  tileMaxZoom: 14,
  placeCount: 10,
);

/// Kerala, covering the test position (9.9, 76.7).
final _kerala = _pack('kerala', 'Kerala');

/// Goa, which does not.
final _goa = _pack(
  'goa',
  'Goa',
  south: 14.8,
  west: 73.6,
  north: 15.9,
  east: 74.4,
);

class _Packs extends OfflinePacksController {
  _Packs(List<OfflinePack> installed) {
    packs = installed;
  }
  @override
  Future<void> load() async {}
}

class _Probe extends ConnectivityProbe {
  _Probe(this.online);
  final bool online;
  int checks = 0;
  @override
  Future<bool> isOnline() async {
    checks++;
    return online;
  }
}

void main() {
  late _Probe probe;

  Future<void> openPicker(
    WidgetTester tester, {
    List<OfflinePack> packs = const [],
    bool online = true,
    bool withPosition = true,
    String? initialPackId,
  }) async {
    probe = _Probe(online);
    tester.view.physicalSize = const Size(400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          locationProvider.overrideWith((ref) {
            final controller = LocationController(FakeLocation());
            if (withPosition) controller.position = positionAt(9.9, 76.7);
            return controller;
          }),
          offlinePacksProvider.overrideWith((ref) => _Packs(packs)),
          connectivityProbeProvider.overrideWithValue(probe),
        ],
        child: MaterialApp(
          home: DestinationPickerScreen(
            initialMode: TravelMode.other,
            initialOfflinePackId: initialPackId,
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
  }

  Finder control() => find.byTooltip('Choose map source');

  group('the map source control', () {
    testWidgets('says which map is in use and is a full-size tap target', (
      tester,
    ) async {
      await openPicker(tester);
      expect(find.text('Google · online'), findsOneWidget);
      expect(control(), findsOneWidget);
      expect(
        tester.getSize(control()).height,
        greaterThanOrEqualTo(48),
        reason: 'Android recommends tap targets of at least 48',
      );
      expect(find.byTooltip('Map source and offline maps'), findsNothing);
    });

    testWidgets('is announced with what it does, not as a bare icon', (
      tester,
    ) async {
      await openPicker(tester, packs: [_kerala]);
      expect(
        find.bySemanticsLabel('Map source: Google · online'),
        findsOneWidget,
      );
    });

    testWidgets('lists Google, each downloaded region, and the download page', (
      tester,
    ) async {
      await openPicker(tester, packs: [_kerala, _goa]);
      await tester.tap(control());
      await tester.pumpAndSettle();
      expect(find.text('Google Maps · online'), findsOneWidget);
      expect(find.text('Kerala · offline'), findsOneWidget);
      expect(find.text('Goa · offline'), findsOneWidget);
      expect(find.text('Download offline maps'), findsOneWidget);
    });

    testWidgets(
      'choosing a region switches the label, and Google switches back',
      (tester) async {
        await openPicker(tester, packs: [_kerala]);
        await tester.tap(control());
        await tester.pumpAndSettle();
        await tester.tap(find.text('Kerala · offline'));
        await tester.pumpAndSettle();
        expect(find.text('Kerala · offline'), findsOneWidget);
        expect(find.byIcon(Icons.offline_pin_outlined), findsOneWidget);

        await tester.tap(control());
        await tester.pumpAndSettle();
        await tester.tap(find.text('Google Maps · online'));
        await tester.pumpAndSettle();
        expect(find.text('Google · online'), findsOneWidget);
      },
    );
  });

  group('offering a downloaded map when there is no internet', () {
    testWidgets('offers the region that covers where you are', (tester) async {
      await openPicker(tester, packs: [_kerala, _goa], online: false);
      expect(find.text('No internet. Use the Kerala map?'), findsOneWidget);
      expect(probe.checks, 1);
    });

    testWidgets('Use switches to that map and the offer goes away', (
      tester,
    ) async {
      await openPicker(tester, packs: [_kerala], online: false);
      await tester.tap(find.text('Use'));
      await tester.pumpAndSettle();
      expect(find.text('Kerala · offline'), findsOneWidget);
      expect(find.textContaining('No internet'), findsNothing);
    });

    testWidgets('dismissing it keeps Google Maps and does not come back', (
      tester,
    ) async {
      await openPicker(tester, packs: [_kerala], online: false);
      await tester.tap(find.byTooltip('Dismiss'));
      await tester.pump();
      expect(find.textContaining('No internet'), findsNothing);
      expect(find.text('Google · online'), findsOneWidget);
    });

    testWidgets('says nothing when the internet works', (tester) async {
      await openPicker(tester, packs: [_kerala], online: true);
      expect(find.textContaining('No internet'), findsNothing);
      expect(probe.checks, 1);
    });

    testWidgets('does not even check without a downloaded region', (
      tester,
    ) async {
      await openPicker(tester, online: false);
      expect(probe.checks, 0);
      expect(find.textContaining('No internet'), findsNothing);
    });

    testWidgets('stays quiet when no region covers where you are', (
      tester,
    ) async {
      await openPicker(tester, packs: [_goa], online: false);
      expect(find.textContaining('No internet'), findsNothing);
    });

    testWidgets('without a position it offers a region only if it is the one', (
      tester,
    ) async {
      await openPicker(
        tester,
        packs: [_kerala],
        online: false,
        withPosition: false,
      );
      expect(find.text('No internet. Use the Kerala map?'), findsOneWidget);
    });

    testWidgets('without a position and with several regions it cannot guess', (
      tester,
    ) async {
      await openPicker(
        tester,
        packs: [_kerala, _goa],
        online: false,
        withPosition: false,
      );
      expect(find.textContaining('No internet'), findsNothing);
    });
  });

  group('opening straight onto a downloaded region', () {
    testWidgets('starts on that region and does not check the internet', (
      tester,
    ) async {
      await openPicker(tester, packs: [_kerala, _goa], initialPackId: 'goa');
      await tester.pumpAndSettle();
      expect(find.text('Goa · offline'), findsOneWidget);
      expect(probe.checks, 0);
    });

    testWidgets('an unknown region falls back to Google Maps', (tester) async {
      await openPicker(tester, packs: [_kerala], initialPackId: 'nowhere');
      await tester.pumpAndSettle();
      expect(find.text('Google · online'), findsOneWidget);
    });
  });
}
