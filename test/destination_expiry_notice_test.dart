import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:tracker_alarm/features/home/home_screen.dart';
import 'package:tracker_alarm/models/destination_alarm.dart';
import 'package:tracker_alarm/models/place.dart';
import 'package:tracker_alarm/providers/app_providers.dart';

import 'helpers/alarm_fakes.dart';

class _VisibleLocation extends FakeLocation {
  @override
  Stream<Position> visibleUpdates() => const Stream.empty();
}

void main() {
  final now = DateTime(2026, 12, 20, 12);
  Place fetchedAgo(Duration age) => Place(
    name: 'Stop',
    address: '',
    latitude: 10,
    longitude: 76,
    googleFetchedAt: now.subtract(age),
  );

  group('Google destination expiry', () {
    test('a place without a Google source never expires', () {
      const place = Place(name: 'Home', address: '', latitude: 1, longitude: 2);
      expect(place.expiresAt, isNull);
      expect(place.timeLeftAt(now), isNull);
      expect(place.expiredAt(now), isFalse);
      expect(destinationExpiryNotice(place, now), isNull);
    });

    test('coordinates expire 30 days after they were fetched', () {
      final place = fetchedAgo(const Duration(days: 27));
      expect(place.expiresAt, now.add(const Duration(days: 3)));
      expect(place.timeLeftAt(now), const Duration(days: 3));
      expect(place.expiredAt(now), isFalse);
    });

    test('a place is expired exactly at, and after, its expiry', () {
      for (final age in [30, 31, 90]) {
        final place = fetchedAgo(Duration(days: age));
        expect(place.expiredAt(now), isTrue, reason: '$age days old');
        expect(place.timeLeftAt(now), isNull, reason: '$age days old');
        expect(destinationExpiryNotice(place, now), isNull);
      }
      expect(fetchedAgo(const Duration(days: 29, hours: 23)).expiredAt(now),
          isFalse);
    });

    test('the notice appears only in the final week and rounds days up', () {
      String? notice(Duration left) =>
          destinationExpiryNotice(fetchedAgo(Place.sourceLifetime - left), now);
      expect(notice(const Duration(days: 8)), isNull);
      expect(notice(const Duration(days: 7, hours: 1)), isNull);
      expect(notice(const Duration(days: 7)), contains('expires in 7 days'));
      expect(notice(const Duration(days: 3)), contains('expires in 3 days'));
      expect(
        notice(const Duration(days: 2, hours: 12)),
        contains('expires in 3 days'),
      );
      expect(notice(const Duration(days: 2)), contains('expires in 2 days'));
      expect(notice(const Duration(hours: 24)), contains('within a day'));
      expect(notice(const Duration(hours: 2)), contains('within a day'));
      expect(
        notice(const Duration(days: 3)),
        contains('Edit the alarm and choose it again'),
      );
    });
  });

  Future<void> showAlarms(
    WidgetTester tester, {
    Duration? expiresIn,
    String status = 'active',
  }) async {
    final store = MemoryStorage();
    final native = FakeNative();
    await native.multiRegister(
      DestinationAlarm(
        id: 'trip',
        place: stationA,
        radius: 500,
        vibration: true,
        sound: 'Bell',
        startedAt: DateTime.now(),
      ),
    );
    native.entry('trip')['status'] = status;
    if (expiresIn != null) {
      native.entry('trip')['sourceExpiresAt'] = DateTime.now()
          .add(expiresIn)
          .millisecondsSinceEpoch;
    }
    final location = _VisibleLocation();
    final controller = AlarmController(
      store,
      native,
      location,
      HistoryController(store),
    );
    await controller.restore();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          storageProvider.overrideWith((ref) => store),
          alarmProvider.overrideWith((ref) => controller),
          locationServiceProvider.overrideWithValue(location),
        ],
        child: const MaterialApp(home: HomeScreen(initialIndex: 1)),
      ),
    );
    await tester.pump();
  }

  testWidgets('the Alarms list warns when a Google destination is expiring', (
    tester,
  ) async {
    await showAlarms(tester, expiresIn: const Duration(days: 2, hours: 12));
    expect(find.textContaining('expires in 3 days'), findsOneWidget);
    expect(
      find.textContaining('Edit the alarm and choose it again'),
      findsOneWidget,
    );
    expect(find.textContaining('Monitoring'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a paused alarm is warned too, because it expires as well', (
    tester,
  ) async {
    await showAlarms(
      tester,
      expiresIn: const Duration(hours: 5),
      status: 'paused',
    );
    expect(find.textContaining('expires within a day'), findsOneWidget);
    expect(find.textContaining('Paused'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('there is no warning with plenty of time left or no expiry', (
    tester,
  ) async {
    await showAlarms(tester, expiresIn: const Duration(days: 20));
    expect(find.textContaining('Google destination'), findsNothing);
    await tester.pumpWidget(const SizedBox());

    await showAlarms(tester);
    expect(find.textContaining('Google destination'), findsNothing);
    expect(find.textContaining('Monitoring'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
