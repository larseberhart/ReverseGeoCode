# ReverseGeoCode

A two-part toolkit for working with GPS-tagged photos on macOS:

- **ReverseGeoCode** — a native macOS app for browsing photos and visualizing their GPS locations on an interactive map
- **reversegeo** — a C++ CLI tool that batch reverse-geocodes a directory of photos and writes human-readable location metadata (city, country, sublocation) back into each file

Both tools are designed to work together: run `reversegeo` on a folder to enrich your photos with location names, then open that folder in the app to browse and verify the results on a map.

---

## macOS App

Built with SwiftUI and MapKit. The app provides a three-pane layout that lets you navigate your file system, inspect image metadata, and see all geotagged photos plotted on a map simultaneously.

### Screenshot

![ReverseGeoCode app showing the folder browser and empty state](images/sshot1.png)

### Interface

The window is divided into three panes: a folder browser on the left, and a vertically split right side showing a file/thumbnail view on top and an interactive map on the bottom.

#### Folder Browser (left sidebar)
- Native `NSOutlineView`-backed folder tree with lazy child loading
- Pre-populated with Home, Desktop, Documents, Downloads, Pictures, and any mounted external volumes
- Refresh button to re-scan mount points without restarting the app

#### File View (top right)
- Toggle between **list** and **thumbnail grid** view modes
- Per-file status badges showing whether GPS coordinates and IPTC/XMP location fields are present
- Summary statistics: total files, files with GPS, files with written location data
- Supports JPEG, TIFF, HEIC, HEIF, WebP, PNG, and all major RAW formats

#### Map View (bottom right)
- All geotagged images in the selected folder are plotted as photo thumbnail annotations
- Thumbnails are generated via QuickLook so previews appear even for RAW formats
- Camera auto-fits to a bounding box that contains all visible image locations (with 30 % padding)
- Zoom and pan freely; the fit button re-centers at any time
- Three map styles: **Standard**, **Satellite**, and **Hybrid**, switchable via a toolbar menu

### Metadata Reading

The app reads location information from multiple sources per file, in priority order:

1. **XMP sidecar** (`.xmp` alongside the image) — checked first for RAW files
2. **Embedded EXIF GPS** tags (`GPSLatitude`, `GPSLongitude`, hemisphere references)
3. **Embedded IPTC** fields (City, Country, Province/State, SubLocation)
4. **Embedded XMP** fields (`photoshop:City`, `photoshop:Country`, `Iptc4xmpCore:Location`, etc.)

This means photos processed by `reversegeo` will immediately show their location badges and map pins when the folder is opened in the app.

### Requirements

- macOS 14 Sonoma or later
- Xcode 15 or later (to build from source)

### Building

Open `ReverseGeoCode.xcodeproj` in Xcode and build the **ReverseGeoCode** scheme (⌘B). No additional dependencies are required — the app uses only system frameworks (SwiftUI, MapKit, ImageIO, QuickLookThumbnailing).

---

## CLI Tool — `reversegeo`

Automatically enriches photo metadata by reverse geocoding embedded GPS coordinates using the [OpenStreetMap Nominatim](https://nominatim.openstreetmap.org/) API. Designed for batch processing: point it at a folder and it handles everything automatically.

### What it does

1. **Scans** a directory recursively for all supported image files
2. **Reads** GPS coordinates from each file's EXIF metadata (`GPSLatitude` / `GPSLongitude`)
3. **Clusters** nearby photos using the [Haversine formula](https://en.wikipedia.org/wiki/Haversine_formula) — images within 20 m of each other share one API call
4. **Queries** the Nominatim reverse geocoding API once per cluster (with a polite `User-Agent` header and a 10-second timeout)
5. **Writes** the resolved location back into each image's metadata

At the end of a run, a summary reports how many files were written, how many used embedded metadata vs. XMP sidecars, and how many API lookups were saved by clustering.

### Metadata Written

The following fields are populated wherever the Nominatim response contains the relevant data:

| Standard | Field written |
|---|---|
| IPTC | `SubLocation`, `City`, `CountryName`, `CountryCode` |
| XMP (IPTC Core) | `Iptc4xmpCore:Location`, `Iptc4xmpCore:City` *(via photoshop ns)*, `iptc:CountryName`, `iptc:CountryCode` |
| XMP (Photoshop) | `photoshop:City`, `photoshop:Country` |

The **sublocation / location** field is populated with the most specific available name from the Nominatim response — checked in this order: named place (POI), road, pedestrian way, footway, path, amenity, tourism feature, leisure area, building, neighbourhood, suburb.

### Metadata Strategy by Format

| Format | Strategy |
|---|---|
| JPEG, TIFF, DNG | Metadata written **directly into the image file** (IPTC + XMP) |
| All other RAW formats | An **XMP sidecar** (`.xmp`) is created or updated alongside the original, leaving the raw data untouched |

Existing XMP sidecar files are read and merged rather than overwritten, so no previously written fields are lost.

### Clustering Details

Photos are grouped using a greedy centroid-based algorithm:

- Iterate images in scan order
- If a new image falls within 20 m of an existing cluster's centroid, add it to that cluster and recalculate the centroid as the mean of all member coordinates
- Otherwise, start a new cluster

This approach typically reduces API calls dramatically for burst shots or bracketed exposures taken at the same location.

### Supported Formats

JPEG, TIFF, DNG, NEF, NRW, CR2, CR3, ARW, SR2, SRF, ORF, RW2, PEF, SRW, RAF, RWL, DCS, KDC, DCR, MRW, 3FR, MEF, X3F, ERF, IIQ

### Dependencies

| Library | Purpose |
|---|---|
| [Exiv2](https://exiv2.org) | Read/write EXIF, IPTC, XMP metadata |
| [libcurl](https://curl.se/libcurl/) | HTTP requests to Nominatim |
| [nlohmann/json](https://github.com/nlohmann/json) | JSON parsing |

Install on macOS with Homebrew:

```bash
brew install exiv2 curl nlohmann-json
```

### Compilation

```bash
g++ -std=c++17 ReverseGeoCode/reversegeo.cpp -o ReverseGeoCode/reversegeo \
    $(pkg-config --cflags --libs exiv2 libcurl) \
    -I$(brew --prefix nlohmann-json)/include
```

### Usage

```bash
./reversegeo <directory>
```

```bash
# Example — process an entire holiday folder
./reversegeo ~/Pictures/Vacation2025
```

**Example output:**

```
Searching for image files in: /Users/you/Pictures/Vacation2025
Found 847 image file(s)

Reading GPS data from images...
  Images with GPS: 761
  Images without GPS: 86

Clustering images by location (within 20m)...
  Created 94 location cluster(s)
  API calls needed: 94 (saved 667 lookups)

[Cluster 1/94] lat=48.8584, lon=2.2945 (12 images)
  → Eiffel Tower, Paris, France (FR)
  Writing metadata to IMG_0042.jpg ... OK (embedded)
  ...
```

### Notes on Nominatim Usage

The tool complies with the [Nominatim usage policy](https://operations.osmfoundation.org/policies/nominatim/): it identifies itself with a descriptive `User-Agent` (`ReverseGeo/1.0 (photo metadata tool)`) and the clustering step ensures at most one request is made per unique location, keeping request volume low.

---

## Typical Workflow

```
1. Import photos from camera to ~/Pictures/Vacation2025/
2. Run: ./reversegeo ~/Pictures/Vacation2025
3. Open ReverseGeoCode.app → navigate to ~/Pictures/Vacation2025
4. Verify all photos appear on the map with correct pins
5. Import into Lightroom / Photos — location fields are already populated
```

---

## Project Structure

```
ReverseGeoCode/               SwiftUI macOS app source
  ContentView.swift           All UI: folder browser, file grid, map, annotations
  ReverseGeoCodeApp.swift     App entry point
  Item.swift                  SwiftData model (scaffold)
  Assets.xcassets/            App icon and accent colour
  ReverseGeoCode/             CLI tool
    reversegeo.cpp            C++ source
    reversegeo                Compiled binary (not committed to version control)
ReverseGeoCode.xcodeproj/     Xcode project and schemes
```

---

## License

Written by Lars EBERHART. Licensed under the [GNU General Public License v3.0](https://www.gnu.org/licenses/gpl-3.0.html).
