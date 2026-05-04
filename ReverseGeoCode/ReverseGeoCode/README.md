# ReverseGeo 📍

**Automatic Photo Location Metadata Tool**

ReverseGeo automatically adds location metadata (city, country) to your photos based on their embedded GPS coordinates. It scans a directory for image files, reads GPS data from EXIF metadata, performs reverse geocoding using the OpenStreetMap Nominatim API, and writes the resulting location information back into the image's IPTC and XMP metadata fields.

## ✨ Features

- **Automatic GPS-to-Location Conversion**: Reads GPS coordinates from photo EXIF data and converts them to human-readable locations
- **Smart Clustering**: Groups nearby photos (within 20 meters) to minimize API calls and respect Nominatim's usage policy
- **Wide Format Support**: Works with JPEG, TIFF, and most RAW formats (DNG, NEF, CR2, CR3, ARW, ORF, RW2, and many more)
- **XMP Sidecar Support**: Creates sidecar files for RAW formats that don't support embedded metadata writing
- **Batch Processing**: Process entire directories of photos at once

## 📷 Supported Image Formats

### Standard Formats
- JPEG (.jpg, .jpeg)
- TIFF (.tiff, .tif)

### RAW Formats
| Format | Camera Brand |
|--------|-------------|
| DNG | Adobe Digital Negative |
| NEF, NRW | Nikon |
| CR2, CR3 | Canon |
| ARW, SR2, SRF | Sony |
| ORF | Olympus |
| RW2 | Panasonic |
| PEF | Pentax |
| SRW | Samsung |
| RAF | Fujifilm |
| RWL | Leica |
| DCS, KDC, DCR | Kodak |
| MRW | Minolta |
| 3FR | Hasselblad |
| MEF | Mamiya |
| X3F | Sigma |
| ERF | Epson |
| IIQ | Phase One |

## 🔧 Dependencies

- **Exiv2**: For reading/writing image metadata (EXIF, IPTC, XMP)
- **libcurl**: For making HTTP requests to the Nominatim API
- **nlohmann/json**: For parsing JSON responses from the API

### Install on macOS (Homebrew)

```bash
brew install exiv2 curl nlohmann-json
```

## 🛠️ Compilation

Using pkg-config (recommended):

```bash
g++ -std=c++17 reversegeo.cpp -o reversegeo \
    $(pkg-config --cflags --libs exiv2 libcurl) \
    -I$(brew --prefix nlohmann-json)/include
```

Or specify paths manually:

```bash
g++ -std=c++17 reversegeo.cpp -o reversegeo \
    -I$(brew --prefix)/include \
    -L$(brew --prefix)/lib \
    -lexiv2 -lcurl
```

## 🚀 Usage

```bash
./reversegeo <directory>
```

The program will:
1. Scan the directory for supported image files
2. Read GPS coordinates from each image's EXIF metadata
3. Cluster nearby photos to minimize API calls
4. Perform reverse geocoding using OpenStreetMap Nominatim
5. Write location data (city, country) to IPTC and XMP metadata fields

### Example

```bash
./reversegeo ~/Pictures/Vacation2025
```

## 📝 How It Works

1. **GPS Extraction**: Reads latitude and longitude from EXIF metadata
2. **Clustering**: Groups photos within 20 meters using the Haversine formula for distance calculation
3. **Reverse Geocoding**: Queries OpenStreetMap Nominatim API once per cluster
4. **Metadata Writing**: 
   - For JPEG, TIFF, and DNG: Writes directly to the image file
   - For other RAW formats: Creates an XMP sidecar file

## ⚠️ Notes

- The program respects Nominatim's usage policy by clustering nearby photos and limiting API requests
- RAW files (except DNG) receive XMP sidecar files to avoid potential corruption
- Photos without GPS data are skipped
