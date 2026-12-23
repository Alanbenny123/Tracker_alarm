/// Opens the destination picker already showing one downloaded region's map.
class OfflineMapArgs {
  const OfflineMapArgs(this.packId);

  /// The `id` of an installed offline pack, such as `kerala`.
  final String packId;
}
