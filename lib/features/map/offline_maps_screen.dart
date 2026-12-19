import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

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
    try {
      await ref
          .read(offlinePacksProvider)
          .download(
            uri,
            sha256: listing?.sha256,
            bytes: listing?.bytes,
            name: listing?.name,
          );
      if (!mounted) return;
      link.clear();
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Offline map installed.')));
    } catch (_) {
      // The controller shows the specific download/validation error.
    }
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
    return Scaffold(
      appBar: AppBar(title: const Text('Offline maps')),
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
                        '${pack.placeCount} places · zoom ${pack.minZoom}–${pack.maxZoom}',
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
                    IconButton(
                      tooltip: 'Refresh region list',
                      onPressed: controller.loadingCatalog
                          ? null
                          : controller.refreshCatalog,
                      icon: const Icon(Icons.refresh),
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
      return Material(
        color: scheme.primaryContainer,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Announced once by screen readers when the download starts.
              Semantics(
                liveRegion: true,
                child: Text(
                  installing
                      ? 'Checking and installing $name…'
                      : 'Downloading $name…',
                  style: title?.copyWith(color: scheme.onPrimaryContainer),
                ),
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
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: Semantics(
          liveRegion: true,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.error_outline, color: scheme.onErrorContainer),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  error,
                  style: TextStyle(color: scheme.onErrorContainer),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _formatSize(int bytes) {
  const megabyte = 1024 * 1024;
  if (bytes >= 1024 * megabyte) {
    return '${(bytes / (1024 * megabyte)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 100 * megabyte) return '${(bytes / megabyte).round()} MB';
  return '${(bytes / megabyte).toStringAsFixed(1)} MB';
}
