import 'package:flutter_test/flutter_test.dart';
import 'package:tracker_alarm/models/place.dart';
import 'package:tracker_alarm/models/shared_place_search_args.dart';

void main() {
  const canada = Place(
    name: '1',
    address: '1 Example Road, Samplecity, XX 00000, Canada',
    latitude: 44.65,
    longitude: -63.63,
  );
  test('a matching area alone is not the shared business', () {
    const args = SharedPlaceSearchArgs('Example Shop, Sampleward, Edappally');
    const area = Place(
      name: 'Sampleward',
      address: 'Edappally, Kerala',
      latitude: 9.98,
      longitude: 76.29,
    );
    expect(args.matches(area), isFalse);
  });
  test('name punctuation does not prevent a shared-place match', () {
    const args = SharedPlaceSearchArgs(
      "Example Church, Samplepura",
    );
    const church = Place(
      name: 'Example Church',
      address: 'Samplepura, Kerala',
      latitude: 10,
      longitude: 76,
    );
    expect(args.matches(church), isTrue);
  });
  test('a shared business in a different locality is filtered out', () {
    const args = SharedPlaceSearchArgs(
      'Example Shop, Sampleward, Edappally, Ernakulam',
    );
    const differentBranch = Place(
      name: 'Example Shop',
      address: 'Kozhikode, Kerala',
      latitude: 11.25,
      longitude: 75.77,
    );
    expect(args.matches(differentBranch), isFalse);
  });
  test(
    'business name fallback does not accept an unrelated numbered address',
    () {
      expect(
        const SharedPlaceSearchArgs('Example Shop').matches(canada),
        isFalse,
      );
      expect(
        const SharedPlaceSearchArgs(
          'Example Shop, Sampleward, Edappally, Ernakulam, Keralam 600001',
        ).matches(canada),
        isFalse,
      );
    },
  );
  test(
    'address matching supports intentionally shared distant destinations',
    () {
      final halifaxBranch = canada.copyWith(name: 'Example Shop');
      expect(
        const SharedPlaceSearchArgs('Example Shop, Samplecity, Canada')
            .matches(halifaxBranch),
        isTrue,
      );
    },
  );
}
