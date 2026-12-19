class Place {
  const Place({
    required this.name,
    required this.address,
    required this.latitude,
    required this.longitude,
    this.id,
    this.googleFetchedAt,
    this.sourceTracked = true,
    this.coordinatesAvailable = true,
  });

  final String? id;

  /// When coordinates came from Google Places or a resolved Maps link.
  final DateTime? googleFetchedAt;

  /// False only for records saved before coordinate provenance was recorded.
  final bool sourceTracked;

  /// False when Android has removed stored coordinates from a finished alarm.
  final bool coordinatesAvailable;
  bool requiresReselectionAt(DateTime now) =>
      !sourceTracked || !coordinatesAvailable || expiredAt(now);
  /// How long Google-sourced coordinates may be kept before they must be
  /// chosen again.
  static const sourceLifetime = Duration(days: 30);

  /// When the coordinates expire; null for a place that never does.
  DateTime? get expiresAt => googleFetchedAt?.add(sourceLifetime);

  bool expiredAt(DateTime now) {
    final end = expiresAt;
    return end != null && !now.isBefore(end);
  }

  /// Time left before the coordinates expire, or null when they never do or
  /// already have.
  Duration? timeLeftAt(DateTime now) {
    final end = expiresAt;
    if (end == null || !now.isBefore(end)) return null;
    return end.difference(now);
  }
  final String name;
  final String address;
  final double latitude;
  final double longitude;

  Place copyWith({
    String? id,
    String? name,
    String? address,
    DateTime? googleFetchedAt,
  }) => Place(
    id: id ?? this.id,
    googleFetchedAt: googleFetchedAt ?? this.googleFetchedAt,
    sourceTracked: sourceTracked,
    coordinatesAvailable: coordinatesAvailable,
    name: name ?? this.name,
    address: address ?? this.address,
    latitude: latitude,
    longitude: longitude,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'googleFetchedAt': googleFetchedAt?.toIso8601String(),
    'coordinatesAvailable': coordinatesAvailable,
    'name': name,
    'address': address,
    'latitude': latitude,
    'longitude': longitude,
  };

  factory Place.fromJson(Map<String, dynamic> json) {
    final latitude = (json['latitude'] as num).toDouble();
    final longitude = (json['longitude'] as num).toDouble();
    if (!latitude.isFinite ||
        !longitude.isFinite ||
        latitude < -90 ||
        latitude > 90 ||
        longitude < -180 ||
        longitude > 180) {
      throw const FormatException('Invalid saved coordinates');
    }
    return Place(
      id: json['id'] as String?,
      googleFetchedAt: json['googleFetchedAt'] == null
          ? null
          : DateTime.parse(json['googleFetchedAt'] as String),
      sourceTracked: json.containsKey('googleFetchedAt'),
      coordinatesAvailable: json['coordinatesAvailable'] != false,
      name: json['name'] as String? ?? 'Selected location',
      address: json['address'] as String? ?? '',
      latitude: latitude,
      longitude: longitude,
    );
  }
}
