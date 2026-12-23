import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/offline_map_args.dart';
import '../../providers/offline_packs_provider.dart';
import '../../services/offline_pack_store.dart';

class OfflineMapsScreen extends ConsumerStatefulWidget {
  const OfflineMapsScreen({super.key});

  @override
  ConsumerState<OfflineMapsScreen> createState() => _OfflineMapsScreenState();
}

class _OfflineMapsScreenState extends ConsumerState<OfflineMapsScreen> {
  final link = TextEditingController();
  final regionSearch = TextEditingController();

  /// Whether the region list is in "pick several" mode, and which are picked.
  bool selecting = false;
  final selected = <String>{};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(offlinePacksProvider).refreshCatalog();
    });
  }

  @override
  void dispose() {
    link.dispose();
    regionSearch.dispose();
    super.dispose();
  }

  Future<void> _download() async {
    final uri = Uri.tryParse(link.text.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter an HTTPS offline pack link.')),
      );
      return;
    }
    await _install(uri);
  }

  Future<void> _install(Uri uri, {OfflinePackListing? listing}) async {
    final controller = ref.read(offlinePacksProvider);
    final before = {for (final pack in controller.packs) pack.id};
    try {
      final summary = await controller.download(
        uri,
        sha256: listing?.sha256,
        bytes: listing?.bytes,
        name: listing?.name,
      );
      if (!mounted) return;
      if (summary.installed.isNotEmpty) link.clear();
      // The region that just arrived, so the message can offer its map. A
      // typed link has no id, so it is whichever region is new.
      final arrived = summary.installed.isEmpty
          ? null
          : controller.packs
                .where(
                  (pack) => listing != null
                      ? pack.id == listing.id
                      : !before.contains(pack.id),
                )
                .firstOrNull;
      _report(summary, total: 1, name: listing?.name, openable: arrived);
    } catch (_) {
      // The controller shows the specific download/validation error.
    }
  }

  /// Tells the user how a run ended. Failures are explained in the banner at
  /// the top, so this only covers what the banner does not.
  void _report(
    OfflineDownloadSummary summary, {
    required int total,
    String? name,
    OfflinePack? openable,
  }) {
    final installed = summary.installed.length;
    final String? message;
    if (summary.cancelled) {
      message = installed == 0
          ? 'Download cancelled.'
          : 'Download cancelled. $installed of $total installed.';
    } else if (summary.allInstalled) {
      message = total == 1
          ? (name == null ? 'Offline map installed.' : '$name installed')
          : 'Installed all $total regions.';
    } else if (installed > 0) {
      message = 'Installed $installed of $total. See the top of the screen.';
    } else {
      message = null;
    }
    if (message == null) return;
    // Taken now: the message can outlive this screen.
    final router = GoRouter.maybeOf(context);
    final offer = router != null && summary.allInstalled ? openable : null;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        // Long enough to read and reach, as the button is the point.
        duration: Duration(seconds: offer == null ? 4 : 8),
        action: offer == null
            ? null
            : SnackBarAction(
                label: 'Use on map',
                onPressed: () =>
                    router!.push('/pick', extra: OfflineMapArgs(offer.id)),
              ),
      ),
    );
  }

  void _toggleSelecting() {
    setState(() {
      selecting = !selecting;
      selected.clear();
    });
  }

  void _toggle(String id) {
    setState(() {
      if (!selected.remove(id)) selected.add(id);
    });
  }

  /// The picked regions, in the order the catalog lists them.
  List<OfflinePackListing> _chosen(OfflinePacksController controller) => [
    for (final listing in controller.catalog)
      if (selected.contains(listing.id)) listing,
  ];

  Future<void> _confirmAndInstallSelected() async {
    final controller = ref.read(offlinePacksProvider);
    final chosen = _chosen(controller);
    if (chosen.isEmpty || controller.downloading) return;
    final replacing = chosen
        .where((listing) => controller.packs.any((p) => p.id == listing.id))
        .length;
    final sizes = chosen.map((listing) => listing.bytes).toList();
    final total = sizes.every((size) => size != null)
        ? sizes.fold<int>(0, (sum, size) => sum + size!)
        : null;
    final count = chosen.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Download $count regions?'),
        content: SingleChildScrollView(
          child: Text(
            '${_nameList(chosen.map((listing) => listing.name))}'
            '${total == null ? '' : ' (about ${_formatSize(total)} in all)'}.\n\n'
            '${replacing == 0 ? '' : '$replacing of them replace${replacing == 1 ? 's' : ''} a copy you already have, only after the new one passes its checks.\n\n'}'
            'They download one at a time. Packs can be large, so use Wi-Fi if you can, and keep the app open until they finish. You can cancel any time.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Download'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      selecting = false;
      selected.clear();
    });
    final summary = await controller.downloadAll(chosen);
    if (!mounted) return;
    _report(summary, total: count);
  }

  /// A region can be hundreds of megabytes, so a tap alone never starts one.
  Future<void> _confirmAndInstall(
    OfflinePackListing listing, {
    required bool installed,
  }) async {
    final size = listing.bytes == null
        ? ''
        : ' (about ${_formatSize(listing.bytes!)})';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
          installed ? 'Update ${listing.name}?' : 'Download ${listing.name}?',
        ),
        content: Text(
          installed
              ? 'This downloads ${listing.name}$size again. Your current copy is replaced only after the new one passes its checks.'
              : 'This downloads the offline map for ${listing.name}$size. Packs can be large, so use Wi-Fi if you can, and keep the app open until it finishes.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(installed ? 'Update' : 'Download'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _install(listing.url, listing: listing);
  }

  Future<void> _delete(OfflinePack pack) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${pack.name}?'),
        content: const Text(
          'Offline map and searchable places will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await ref.read(offlinePacksProvider).delete(pack);
  }

  @override
  Widget build(BuildContext context) {
    final controller = ref.watch(offlinePacksProvider);
    final query = regionSearch.text.trim().toLowerCase();
    bool matchesRegion(String name, String id) =>
        query.isEmpty ||
        name.toLowerCase().contains(query) ||
        id.replaceAll('-', ' ').toLowerCase().contains(query);
    final installed = controller.packs
        .where((pack) => matchesRegion(pack.name, pack.id))
        .toList();
    final available = controller.catalog
        .where((listing) => matchesRegion(listing.name, listing.id))
        .toList();
    final picked = _chosen(controller);
    final pickedSizes = picked.map((listing) => listing.bytes).toList();
    final pickedTotal =
        pickedSizes.isNotEmpty && pickedSizes.every((b) => b != null)
        ? pickedSizes.fold<int>(0, (sum, size) => sum + size!)
        : null;
    return Scaffold(
      appBar: AppBar(title: const Text('Offline maps')),
      bottomNavigationBar:
          selecting && picked.isNotEmpty && !controller.downloading
          ? Material(
              elevation: 8,
              color: Theme.of(context).colorScheme.surfaceContainer,
              child: SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: FilledButton.icon(
                    onPressed: _confirmAndInstallSelected,
                    icon: const Icon(Icons.download_outlined),
                    label: Text(
                      'Download ${picked.length} '
                      '${picked.length == 1 ? 'region' : 'regions'}'
                      '${pickedTotal == null ? '' : ' (about ${_formatSize(pickedTotal)})'}',
                    ),
                  ),
                ),
              ),
            )
          : null,
      body: Column(
        children: [
          // Above the scrolling list, so a download or failure is seen wherever
          // on the screen it was started from.
          _TransferBanner(controller: controller),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                const Text(
                  'Download a prepared OpenStreetMap pack while online. You can keep several regions on your phone. A pack includes map tiles and searchable places; GPS alarms use no map connection after a destination is set.',
                ),
                const SizedBox(height: 20),
                TextField(
                  controller: regionSearch,
                  onChanged: (_) => setState(() {}),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Search states or regions',
                    prefixIcon: const Icon(Icons.search),
                    suffixIcon: query.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Clear region search',
                            icon: const Icon(Icons.close),
                            onPressed: () {
                              regionSearch.clear();
                              setState(() {});
                            },
                          ),
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  'Installed regions',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                if (controller.packs.isNotEmpty &&
                    controller.totalPackBytes != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'On this phone: ${_formatSize(controller.totalPackBytes!)} '
                      'in ${controller.packs.length} '
                      '${controller.packs.length == 1 ? 'region' : 'regions'}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                if (controller.packs.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('No offline regions installed yet.'),
                  ),
                if (controller.packs.isNotEmpty && installed.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 12),
                    child: Text('No installed regions match your search.'),
                  ),
                for (final pack in installed)
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.offline_pin_outlined),
                      title: Text(pack.name),
                      subtitle: Text(
                        '${controller.packBytes[pack.id] == null ? '' : '${_formatSize(controller.packBytes[pack.id]!)} · '}'
                        '${_thousands(pack.placeCount)} places · zoom ${pack.minZoom}–${pack.maxZoom}',
                      ),
                      trailing: IconButton(
                        tooltip: 'Delete ${pack.name}',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => _delete(pack),
                      ),
                    ),
                  ),
                const SizedBox(height: 24),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Available regions',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    if (controller.catalog.isNotEmpty)
                      TextButton(
                        onPressed: controller.downloading
                            ? null
                            : _toggleSelecting,
                        child: Text(selecting ? 'Done' : 'Select several'),
                      ),
                    IconButton(
                      tooltip: 'Refresh region list',
                      onPressed: controller.loadingCatalog
                          ? null
                          : controller.refreshCatalog,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                if (selecting && available.isNotEmpty)
                  Row(
                    children: [
                      TextButton(
                        onPressed: () => setState(
                          () => selected.addAll(available.map((l) => l.id)),
                        ),
                        child: const Text('Select all'),
                      ),
                      TextButton(
                        onPressed: selected.isEmpty
                            ? null
                            : () => setState(selected.clear),
                        child: const Text('Clear'),
                      ),
                    ],
                  ),
                if (controller.loadingCatalog) const LinearProgressIndicator(),
                if (controller.catalogError case final message?)
                  Text(
                    message,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (!controller.loadingCatalog &&
                    controller.catalog.isEmpty &&
                    controller.catalogError == null)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No regional packs have been published yet.'),
                  ),
                if (!controller.loadingCatalog &&
                    controller.catalog.isNotEmpty &&
                    available.isEmpty)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 8),
                    child: Text('No available regions match your search.'),
                  ),
                for (final listing in available)
                  if (selecting)
                    CheckboxListTile(
                      value: selected.contains(listing.id),
                      onChanged: (_) => _toggle(listing.id),
                      controlAffinity: ListTileControlAffinity.leading,
                      title: Text(listing.name),
                      subtitle: Text(
                        '${controller.packs.any((pack) => pack.id == listing.id) ? 'Installed · will be updated' : 'Not downloaded'}'
                        '${listing.bytes == null ? '' : ' · ${_formatSize(listing.bytes!)}'}',
                      ),
                    )
                  else
                    ListTile(
                      leading: const Icon(Icons.map_outlined),
                      title: Text(listing.name),
                      subtitle: Text(
                        controller.packs.any((pack) => pack.id == listing.id)
                            ? 'Installed · tap to update'
                            : 'Download for offline use',
                      ),
                      trailing: const Icon(Icons.download_outlined),
                      onTap: controller.downloading
                          ? null
                          : () => _confirmAndInstall(
                              listing,
                              installed: controller.packs.any(
                                (pack) => pack.id == listing.id,
                              ),
                            ),
                    ),
                const SizedBox(height: 24),
                Text(
                  'Add from a link',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Use a prepared regional pack link if it is not in the list above. Links you add yourself cannot be checked against the region list, so only use a source you trust.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: link,
                  enabled: !controller.downloading,
                  keyboardType: TextInputType.url,
                  autocorrect: false,
                  decoration: const InputDecoration(
                    labelText: 'Pack link (HTTPS)',
                    prefixIcon: Icon(Icons.link),
                  ),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: controller.downloading ? null : _download,
                  icon: const Icon(Icons.download_outlined),
                  label: const Text('Download pack'),
                ),
                const SizedBox(height: 24),
                const Text(
                  'Map and place data © OpenStreetMap contributors · ODbL',
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton(
                    onPressed: () => launchUrl(
                      Uri.parse('https://www.openstreetmap.org/copyright'),
                      mode: LaunchMode.externalApplication,
                    ),
                    child: const Text('OpenStreetMap licence'),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A running download with its progress, or the reason the last one failed.
/// Shows nothing when idle.
class _TransferBanner extends StatelessWidget {
  const _TransferBanner({required this.controller});

  final OfflinePacksController controller;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final title = Theme.of(context).textTheme.titleSmall;
    if (controller.downloading) {
      final received = controller.receivedBytes;
      final total = controller.totalBytes;
      final installing = controller.installing;
      final progress = installing || total == null || total <= 0
          ? null
          : (received / total).clamp(0.0, 1.0);
      final name = controller.downloadName ?? 'offline map';
      final style = TextStyle(color: scheme.onPrimaryContainer);
      // "2 of 5" only when several regions are queued.
      final place = controller.queueLength > 1
          ? ' (${controller.queuePosition} of ${controller.queueLength})'
          : '';
      // A region that is already being unpacked cannot be stopped halfway, so
      // from then on the button only skips what is still queued.
      final lastOne = controller.queuePosition >= controller.queueLength;
      final String? cancelLabel = controller.cancelRequested
          ? null
          : installing
          ? (lastOne ? null : 'Stop after this one')
          : 'Cancel';
      return Material(
        color: scheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Announced once by screen readers when the download starts.
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      liveRegion: true,
                      child: Text(
                        controller.cancelRequested
                            ? 'Cancelling…'
                            : installing
                            ? 'Checking and installing $name$place…'
                            : 'Downloading $name$place…',
                        style: title?.copyWith(
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    ),
                  ),
                  if (cancelLabel != null)
                    TextButton(
                      onPressed: controller.cancelDownload,
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onPrimaryContainer,
                      ),
                      child: Text(cancelLabel),
                    ),
                ],
              ),
              const SizedBox(height: 8),
              LinearProgressIndicator(
                value: progress,
                semanticsLabel: 'Download progress',
              ),
              const SizedBox(height: 6),
              Text(
                installing
                    ? 'Almost done. Keep the app open until it finishes.'
                    : progress == null
                    ? '${_formatSize(received)} downloaded'
                    : '${_formatSize(received)} of ${_formatSize(total!)} · ${(progress * 100).round()}%',
                style: style,
              ),
            ],
          ),
        ),
      );
    }
    final error = controller.error;
    if (error == null) return const SizedBox.shrink();
    return Material(
      color: scheme.errorContainer,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 4, 4),
        child: Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Icon(Icons.error_outline, color: scheme.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    error,
                    style: TextStyle(color: scheme.onErrorContainer),
                  ),
                ),
              ),
              // An old failure should not sit on the screen until the next
              // download starts.
              IconButton(
                tooltip: 'Dismiss',
                icon: Icon(Icons.close, color: scheme.onErrorContainer),
                onPressed: controller.dismissError,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "Kerala", "Kerala and Goa", "Kerala, Goa and Assam", or the first five and
/// a count when the list is long.
String _nameList(Iterable<String> names) {
  final all = names.toList();
  if (all.length == 1) return all.single;
  if (all.length > 5) {
    return '${all.take(5).join(', ')} and ${all.length - 5} more';
  }
  return '${all.take(all.length - 1).join(', ')} and ${all.last}';
}

/// 52000 becomes 52,000.
String _thousands(int value) => value.toString().replaceAllMapped(
  RegExp(r'\B(?=(\d{3})+(?!\d))'),
  (_) => ',',
);

String _formatSize(int bytes) {
  const megabyte = 1024 * 1024;
  if (bytes >= 1024 * megabyte) {
    return '${(bytes / (1024 * megabyte)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 100 * megabyte) return '${(bytes / megabyte).round()} MB';
  return '${(bytes / megabyte).toStringAsFixed(1)} MB';
}
