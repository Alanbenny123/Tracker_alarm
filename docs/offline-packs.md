# Offline India region packs

The app supports separate downloadable OpenStreetMap packs for India's 28 states and 8 union territories. A user can open **Offline maps** from the home map preview or Settings, search for a state or region, and install several packs such as Kerala and Tamil Nadu independently. Each pack contains a searchable place list and locally rendered map tiles. Google Maps and Places remain the online option. GPS alarms use the stored destination coordinates after setup and do not require map data or a Places request.

The pack files are built locally under `offline-packs/builds/` and excluded from Git. The app reads the catalog from the public `Alanbenny123/offline_maps` repository at `offline-packs/catalog.json` on its `main` branch. The ZIP files are hosted as assets of its `offline-india-2026-10` release. The `offline-packs/catalog.json` file in this private app repository is not used by the app. Users may also paste a direct HTTPS pack link.

## Build all regions

`tools/build_india_offline_packs.py` lists all 36 regions and uses the per-region PBF extracts and polygons from [OSM.fr](https://download.openstreetmap.fr/extracts/asia/india/). Install Python packages `osmium`, `Pillow`, and `Shapely`, then run:

```sh
python3 tools/build_india_offline_packs.py download --jobs 3
python3 tools/build_india_offline_packs.py build --jobs 2 --tile-budget 20000
python3 tools/build_india_offline_packs.py manifest
```

Use `--region kerala` (or another ID from the script) for a single region. Downloads are checked against the source's MD5 file. Completed ZIPs are validated before being listed in `offline-packs/builds/manifest.json`; the manifest includes sizes and SHA-256 checksums. The builder renders schematic roads, rail lines, waterways, and major labels from raw OSM data. It never fetches public OSM tile-server tiles. Each pack retains precise place coordinates even when the tile budget lowers the map's native zoom. The map can zoom further by enlarging the last rendered zoom, with less detail.

The ZIP root contains `pack.json`, `places.json`, and `tiles/{zoom}/{x}/{y}.png`. `pack.json` declares the region ID, name, bounds, exact polygon coverage, zoom range, native tile zoom, and place count. `places.json` includes named bus stops, metro and railway stations, shops, landmarks, and other mapped places with coordinates. Place completeness depends on local OpenStreetMap coverage and can differ from Google search.

## Publish one-tap downloads

1. Upload each ZIP as a separate static HTTPS asset, for example to a public GitHub Release. Keep the files out of the Git repository itself.
2. Verify every asset URL downloads the correct ZIP. Use the manifest's SHA-256 digest to check uploads.
3. Generate a catalog draft using the release asset directory URL, verify its links, and copy it to `offline-packs/catalog.json` on the public `offline_maps` repository's `main` branch:

```sh
python3 tools/build_india_offline_packs.py catalog \
  --base-url https://github.com/Alanbenny123/offline_maps/releases/download/offline-india-2026-10
```

The draft is saved as `offline-packs/builds/catalog-to-publish.json`. An individual entry looks like:

```json
{"schema":1,"packs":[{"id":"kerala","name":"Kerala","url":"https://example.com/kerala-20261027.zip","sha256":"<64 hex characters>","bytes":123456789}]}
```

`sha256` is required. The app refuses to list a catalog whose entries lack it, and it deletes any download whose SHA-256 (or `bytes`, when listed) does not match, before unpacking anything. The `catalog` command fills both values from the built ZIPs, so re-run it and republish `catalog.json` whenever a pack changes. Downloads and every redirect must use HTTPS. Links a user types in themselves have no checksum to compare, so they are only structure-checked.

The example URL is a placeholder, not a working download. The catalog may contain all 36 regions. A user can install any combination; they do not need a single full-India ZIP. Update the packs and catalog as map data changes. Downloading a prepared pack does not call Google Maps APIs.

## Check every pack before publishing

Install every built pack with the app's own code before you publish or update the catalog. This finds a pack the app would refuse before a person taps Download:

```sh
flutter test test/offline_pack_artifact_test.dart \
  --dart-define=OFFLINE_PACK_DIR=$PWD/offline-packs/builds
```

It takes about a minute and a half for all 36 regions. It reports a pack the app would refuse, and also a pack that makes the app leave out even one place, because that points to a problem in the builder. Use `OFFLINE_PACK_PATH` instead to check one ZIP. Old ZIPs left in the folder are checked too, so delete ones you will not publish.

What the app tolerates, and what it refuses:

- A place only has to be inside the region's **bounding box**. The outline stored in `pack.json` is a simplified copy of the real border (`simplify(0.0005)`, about 55 m), so a few places right at the border can sit just outside it. Those are kept. Before this was fixed, such a place made the whole region fail with "Offline place outside pack" (Andhra Pradesh, Bihar and West Bengal each had one to three).
- A place that is malformed, outside the box, or of a kind this version does not know is left out, and the region still installs.
- The region is refused as damaged if more than one place in ten is malformed (kinds the app does not know are not counted), if the file holds a different number of places than `placeCount` says, or if anything else in the archive is invalid.

## Validation and licensing

The app checks archive paths, size, tile format, metadata, and the place count before installation. A previously installed pack is retained if a replacement fails validation. Verify a real ZIP with:

```sh
flutter test test/offline_pack_artifact_test.dart \
  --dart-define=OFFLINE_PACK_PATH=/absolute/path/to/region.zip
```

The map and place data are derived from OpenStreetMap. Keep the **© OpenStreetMap contributors** attribution and comply with the ODbL when distributing packs. Do not create these packs from Google Maps or Google Places results. [OSM's public tile policy](https://operations.osmfoundation.org/policies/tiles/) prohibits bulk downloading their tiles for offline use. Test offline search, map display, and locked-screen GPS alarms on a physical phone before a Play release.
