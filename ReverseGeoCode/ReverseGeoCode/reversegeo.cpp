// Written by Lars EBERHART. Licensed under the GNU General Public License v3.0.

#include <iostream>
#include <string>
#include <filesystem>
#include <vector>
#include <algorithm>
#include <set>
#include <optional>
#include <cmath>
#include <thread>
#include <chrono>
#include <fstream>
#include <sstream>
#include <exiv2/exiv2.hpp>
#include <curl/curl.h>
#include <nlohmann/json.hpp>

namespace fs = std::filesystem;
using json = nlohmann::json;

const double CLUSTER_DISTANCE_METERS = 20.0;
const double EARTH_RADIUS_METERS = 6371000.0;

const std::set<std::string> IMAGE_EXTENSIONS = {
    ".jpg", ".jpeg", ".tiff", ".tif",
    ".dng", ".nef", ".cr2", ".cr3", ".arw", ".orf", ".rw2", ".pef",
    ".srw", ".raf", ".raw", ".rwl", ".dcs", ".kdc", ".dcr", ".mrw",
    ".3fr", ".mef", ".nrw", ".x3f", ".erf", ".sr2", ".srf", ".iiq"};

const std::set<std::string> EMBEDDABLE_EXTENSIONS = {
    ".jpg", ".jpeg", ".tiff", ".tif", ".dng"};

struct GPSCoordinates
{
    double latitude;
    double longitude;
};

struct LocationInfo
{
    std::string displayName;
    std::string location;
    std::string city;
    std::string country;
    std::string countryCode;
};

struct ImageWithGPS
{
    fs::path path;
    GPSCoordinates coords;
};

struct LocationCluster
{
    GPSCoordinates centroid;
    std::vector<ImageWithGPS> images;
};

double haversineDistance(const GPSCoordinates &a, const GPSCoordinates &b)
{
    double lat1 = a.latitude * M_PI / 180.0;
    double lat2 = b.latitude * M_PI / 180.0;

    double deltaLat = (b.latitude - a.latitude) * M_PI / 180.0;
    double deltaLon = (b.longitude - a.longitude) * M_PI / 180.0;

    double h = std::sin(deltaLat / 2) * std::sin(deltaLat / 2) +
               std::cos(lat1) * std::cos(lat2) *
                   std::sin(deltaLon / 2) * std::sin(deltaLon / 2);

    double c = 2 * std::atan2(std::sqrt(h), std::sqrt(1 - h));
    return EARTH_RADIUS_METERS * c;
}

std::vector<LocationCluster> clusterImagesByLocation(const std::vector<ImageWithGPS> &images)
{
    std::vector<LocationCluster> clusters;

    for (const auto &img : images)
    {
        bool addedToCluster = false;

        for (auto &cluster : clusters)
        {
            if (haversineDistance(img.coords, cluster.centroid) <= CLUSTER_DISTANCE_METERS)
            {
                cluster.images.push_back(img);

                double sumLat = 0.0, sumLon = 0.0;
                for (const auto &clusterImg : cluster.images)
                {
                    sumLat += clusterImg.coords.latitude;
                    sumLon += clusterImg.coords.longitude;
                }
                cluster.centroid.latitude = sumLat / static_cast<double>(cluster.images.size());
                cluster.centroid.longitude = sumLon / static_cast<double>(cluster.images.size());

                addedToCluster = true;
                break;
            }
        }

        if (!addedToCluster)
        {
            LocationCluster newCluster;
            newCluster.centroid = img.coords;
            newCluster.images.push_back(img);
            clusters.push_back(std::move(newCluster));
        }
    }

    return clusters;
}

size_t WriteCallback(void *contents, size_t size, size_t nmemb, std::string *userp)
{
    size_t totalSize = size * nmemb;
    userp->append(static_cast<char *>(contents), totalSize);
    return totalSize;
}

std::string toLower(const std::string &str)
{
    std::string result = str;
    std::transform(result.begin(), result.end(), result.begin(), ::tolower);
    return result;
}

bool isImageFile(const fs::path &path)
{
    if (!fs::is_regular_file(path))
    {
        return false;
    }
    std::string ext = toLower(path.extension().string());
    return IMAGE_EXTENSIONS.find(ext) != IMAGE_EXTENSIONS.end();
}

bool supportsEmbeddedMetadata(const fs::path &path)
{
    std::string ext = toLower(path.extension().string());
    return EMBEDDABLE_EXTENSIONS.find(ext) != EMBEDDABLE_EXTENSIONS.end();
}

fs::path getXmpSidecarPath(const fs::path &imagePath)
{
    fs::path sidecarPath = imagePath;
    sidecarPath.replace_extension(".xmp");
    return sidecarPath;
}

double convertToDecimalDegrees(const Exiv2::Value &value)
{
    if (value.count() < 3)
    {
        return 0.0;
    }

    auto degRational = value.toRational(0);
    double degrees = (degRational.second != 0)
                         ? degRational.first / static_cast<double>(degRational.second)
                         : 0.0;

    auto minRational = value.toRational(1);
    double minutes = (minRational.second != 0)
                         ? minRational.first / static_cast<double>(minRational.second)
                         : 0.0;

    auto secRational = value.toRational(2);
    double seconds = (secRational.second != 0)
                         ? secRational.first / static_cast<double>(secRational.second)
                         : 0.0;

    return degrees + (minutes / 60.0) + (seconds / 3600.0);
}

std::optional<GPSCoordinates> readGPSCoordinates(const fs::path &imagePath)
{
    try
    {
        auto image = Exiv2::ImageFactory::open(imagePath.string());
        if (!image)
        {
            std::cerr << "  Warning: Could not open image: " << imagePath << std::endl;
            return std::nullopt;
        }

        image->readMetadata();
        Exiv2::ExifData &exifData = image->exifData();

        if (exifData.empty())
        {
            return std::nullopt;
        }

        auto latitudeIt = exifData.findKey(Exiv2::ExifKey("Exif.GPSInfo.GPSLatitude"));
        auto latitudeRefIt = exifData.findKey(Exiv2::ExifKey("Exif.GPSInfo.GPSLatitudeRef"));
        auto longitudeIt = exifData.findKey(Exiv2::ExifKey("Exif.GPSInfo.GPSLongitude"));
        auto longitudeRefIt = exifData.findKey(Exiv2::ExifKey("Exif.GPSInfo.GPSLongitudeRef"));

        if (latitudeIt == exifData.end() || latitudeRefIt == exifData.end() ||
            longitudeIt == exifData.end() || longitudeRefIt == exifData.end())
        {
            return std::nullopt;
        }

        GPSCoordinates coords;
        coords.latitude = convertToDecimalDegrees(latitudeIt->value());
        if (latitudeRefIt->value().toString() == "S")
        {
            coords.latitude = -coords.latitude;
        }

        coords.longitude = convertToDecimalDegrees(longitudeIt->value());
        if (longitudeRefIt->value().toString() == "W")
        {
            coords.longitude = -coords.longitude;
        }

        return coords;
    }
    catch (const Exiv2::Error &e)
    {
        std::cerr << "  Warning: Exiv2 error reading " << imagePath << ": " << e.what() << std::endl;
        return std::nullopt;
    }
}

std::optional<LocationInfo> reverseGeocode(const GPSCoordinates &coords)
{
    CURL *curl = curl_easy_init();
    if (!curl)
    {
        std::cerr << "  Warning: Failed to initialize curl" << std::endl;
        return std::nullopt;
    }

    std::string url = "https://nominatim.openstreetmap.org/reverse?lat=" +
                      std::to_string(coords.latitude) + "&lon=" +
                      std::to_string(coords.longitude) +
                      "&format=json&addressdetails=1";

    std::string responseString;

    curl_easy_setopt(curl, CURLOPT_URL, url.c_str());
    curl_easy_setopt(curl, CURLOPT_WRITEFUNCTION, WriteCallback);
    curl_easy_setopt(curl, CURLOPT_WRITEDATA, &responseString);
    curl_easy_setopt(curl, CURLOPT_USERAGENT, "ReverseGeo/1.0 (photo metadata tool)");
    curl_easy_setopt(curl, CURLOPT_FOLLOWLOCATION, 1L);
    curl_easy_setopt(curl, CURLOPT_TIMEOUT, 10L);

    CURLcode res = curl_easy_perform(curl);
    curl_easy_cleanup(curl);

    if (res != CURLE_OK)
    {
        std::cerr << "  Warning: curl request failed: " << curl_easy_strerror(res) << std::endl;
        return std::nullopt;
    }

    try
    {
        json response = json::parse(responseString);

        if (response.contains("error"))
        {
            std::cerr << "  Warning: Nominatim error: " << response["error"].get<std::string>() << std::endl;
            return std::nullopt;
        }

        LocationInfo info;

        if (response.contains("display_name"))
        {
            info.displayName = response["display_name"].get<std::string>();
        }

        // Check top-level "name" field first - this often contains POI names
        if (response.contains("name") && !response["name"].is_null())
        {
            info.location = response["name"].get<std::string>();
        }

        if (response.contains("address"))
        {
            auto &addr = response["address"];

            // If no name found, extract street or nearest POI from address
            if (info.location.empty())
            {
                if (addr.contains("road"))
                {
                    info.location = addr["road"].get<std::string>();
                }
                else if (addr.contains("pedestrian"))
                {
                    info.location = addr["pedestrian"].get<std::string>();
                }
                else if (addr.contains("footway"))
                {
                    info.location = addr["footway"].get<std::string>();
                }
                else if (addr.contains("path"))
                {
                    info.location = addr["path"].get<std::string>();
                }
                else if (addr.contains("amenity"))
                {
                    info.location = addr["amenity"].get<std::string>();
                }
                else if (addr.contains("tourism"))
                {
                    info.location = addr["tourism"].get<std::string>();
                }
                else if (addr.contains("leisure"))
                {
                    info.location = addr["leisure"].get<std::string>();
                }
                else if (addr.contains("building"))
                {
                    info.location = addr["building"].get<std::string>();
                }
                else if (addr.contains("neighbourhood"))
                {
                    info.location = addr["neighbourhood"].get<std::string>();
                }
                else if (addr.contains("suburb"))
                {
                    info.location = addr["suburb"].get<std::string>();
                }
            }

            if (addr.contains("city"))
            {
                info.city = addr["city"].get<std::string>();
            }
            else if (addr.contains("town"))
            {
                info.city = addr["town"].get<std::string>();
            }
            else if (addr.contains("village"))
            {
                info.city = addr["village"].get<std::string>();
            }
            else if (addr.contains("municipality"))
            {
                info.city = addr["municipality"].get<std::string>();
            }
            else if (addr.contains("hamlet"))
            {
                info.city = addr["hamlet"].get<std::string>();
            }

            if (addr.contains("country"))
            {
                info.country = addr["country"].get<std::string>();
            }

            if (addr.contains("country_code"))
            {
                info.countryCode = addr["country_code"].get<std::string>();
                std::transform(info.countryCode.begin(), info.countryCode.end(),
                               info.countryCode.begin(), ::toupper);
            }
        }

        return info;
    }
    catch (const json::exception &e)
    {
        std::cerr << "  Warning: JSON parsing error: " << e.what() << std::endl;
        return std::nullopt;
    }
}

bool writeXmpSidecarFile(const fs::path &sidecarPath, const LocationInfo &location)
{
    try
    {
        Exiv2::XmpData xmpData;

        if (fs::exists(sidecarPath))
        {
            try
            {
                std::string xmpPacket;
                std::ifstream file(sidecarPath, std::ios::binary);
                if (file)
                {
                    std::ostringstream ss;
                    ss << file.rdbuf();
                    xmpPacket = ss.str();
                    file.close();

                    if (!xmpPacket.empty() && Exiv2::XmpParser::decode(xmpData, xmpPacket) != 0)
                    {
                        xmpData.clear();
                    }
                }
            }
            catch (...)
            {
                xmpData.clear();
            }
        }

        if (!location.location.empty())
        {
            xmpData["Xmp.Iptc4xmpCore.Location"] = location.location;
        }
        if (!location.city.empty())
        {
            xmpData["Xmp.photoshop.City"] = location.city;
        }
        if (!location.country.empty())
        {
            xmpData["Xmp.photoshop.Country"] = location.country;
            xmpData["Xmp.iptc.CountryName"] = location.country;
        }
        if (!location.countryCode.empty())
        {
            xmpData["Xmp.iptc.CountryCode"] = location.countryCode;
        }

        std::string xmpPacket;
        if (Exiv2::XmpParser::encode(xmpPacket, xmpData) != 0)
        {
            std::cerr << "  Warning: Failed to encode XMP data" << std::endl;
            return false;
        }

        std::ofstream outFile(sidecarPath, std::ios::binary | std::ios::trunc);
        if (!outFile)
        {
            std::cerr << "  Warning: Could not create sidecar file: " << sidecarPath << std::endl;
            return false;
        }

        outFile << xmpPacket;
        outFile.close();
        return true;
    }
    catch (const std::exception &e)
    {
        std::cerr << "  Warning: Error writing sidecar file " << sidecarPath << ": " << e.what() << std::endl;
        return false;
    }
}

bool writeEmbeddedMetadata(const fs::path &imagePath, const LocationInfo &location)
{
    try
    {
        auto image = Exiv2::ImageFactory::open(imagePath.string());
        if (!image)
        {
            std::cerr << "  Warning: Could not open image for writing: " << imagePath << std::endl;
            return false;
        }

        image->readMetadata();

        Exiv2::IptcData &iptcData = image->iptcData();
        if (!location.location.empty())
        {
            iptcData["Iptc.Application2.SubLocation"] = location.location;
        }
        if (!location.city.empty())
        {
            iptcData["Iptc.Application2.City"] = location.city;
        }
        if (!location.country.empty())
        {
            iptcData["Iptc.Application2.CountryName"] = location.country;
        }
        if (!location.countryCode.empty())
        {
            iptcData["Iptc.Application2.CountryCode"] = location.countryCode;
        }

        Exiv2::XmpData &xmpData = image->xmpData();
        if (!location.location.empty())
        {
            xmpData["Xmp.Iptc4xmpCore.Location"] = location.location;
        }
        if (!location.city.empty())
        {
            xmpData["Xmp.photoshop.City"] = location.city;
        }
        if (!location.country.empty())
        {
            xmpData["Xmp.photoshop.Country"] = location.country;
            xmpData["Xmp.iptc.CountryName"] = location.country;
        }
        if (!location.countryCode.empty())
        {
            xmpData["Xmp.iptc.CountryCode"] = location.countryCode;
        }

        image->writeMetadata();
        return true;
    }
    catch (const Exiv2::Error &e)
    {
        std::cerr << "  Warning: Exiv2 error writing to " << imagePath << ": " << e.what() << std::endl;
        return false;
    }
}

bool writeLocationToImage(const fs::path &imagePath, const LocationInfo &location)
{
    if (supportsEmbeddedMetadata(imagePath))
    {
        return writeEmbeddedMetadata(imagePath, location);
    }
    fs::path sidecarPath = getXmpSidecarPath(imagePath);
    return writeXmpSidecarFile(sidecarPath, location);
}

int main(int argc, char *argv[])
{
    if (argc < 2)
    {
        std::cerr << "Usage: " << argv[0] << " <directory>" << std::endl;
        return 1;
    }

    std::string directory = argv[1];

    if (!fs::exists(directory))
    {
        std::cerr << "Error: Path does not exist: " << directory << std::endl;
        return 1;
    }

    if (!fs::is_directory(directory))
    {
        std::cerr << "Error: Path is not a directory: " << directory << std::endl;
        return 1;
    }

    curl_global_init(CURL_GLOBAL_DEFAULT);
    Exiv2::XmpParser::initialize();

    // Register IPTC Core namespace
    Exiv2::XmpProperties::registerNs("http://iptc.org/std/Iptc4xmpCore/1.0/xmlns/", "Iptc4xmpCore");

    std::cout << "Searching for image files in: " << directory << std::endl;

    std::vector<fs::path> imageFiles;
    for (const auto &entry : fs::recursive_directory_iterator(directory))
    {
        if (isImageFile(entry.path()))
        {
            imageFiles.push_back(entry.path());
        }
    }

    std::cout << "Found " << imageFiles.size() << " image file(s)" << std::endl;
    std::cout << std::endl;

    std::cout << "Reading GPS data from images..." << std::endl;
    std::vector<ImageWithGPS> imagesWithGPS;
    std::vector<fs::path> imagesWithoutGPS;

    for (const auto &file : imageFiles)
    {
        auto coords = readGPSCoordinates(file);
        if (coords)
        {
            imagesWithGPS.push_back({file, *coords});
        }
        else
        {
            imagesWithoutGPS.push_back(file);
        }
    }

    std::cout << "  Images with GPS: " << imagesWithGPS.size() << std::endl;
    std::cout << "  Images without GPS: " << imagesWithoutGPS.size() << std::endl;
    std::cout << std::endl;

    std::cout << "Clustering images by location (within " << CLUSTER_DISTANCE_METERS << "m)..." << std::endl;
    auto clusters = clusterImagesByLocation(imagesWithGPS);
    std::cout << "  Created " << clusters.size() << " location cluster(s)" << std::endl;
    std::cout << "  API calls needed: " << clusters.size() << " (saved "
              << (imagesWithGPS.size() - clusters.size()) << " lookups)" << std::endl;
    std::cout << std::endl;

    int written = 0;
    int embeddedCount = 0;
    int sidecarCount = 0;
    int clusterNum = 0;

    for (auto &cluster : clusters)
    {
        clusterNum++;

        std::cout << "Cluster " << clusterNum << "/" << clusters.size()
                  << " (" << cluster.images.size() << " image(s))" << std::endl;
        std::cout << "  Centroid: " << cluster.centroid.latitude << ", "
                  << cluster.centroid.longitude << std::endl;

        auto location = reverseGeocode(cluster.centroid);

        if (location)
        {
            std::cout << "  Location: " << location->location << std::endl;
            std::cout << "  City: " << location->city << std::endl;
            std::cout << "  Country: " << location->country << " (" << location->countryCode << ")" << std::endl;

            for (const auto &img : cluster.images)
            {
                bool isEmbedded = supportsEmbeddedMetadata(img.path);
                std::string writeType = isEmbedded ? "embedded" : "sidecar";
                std::cout << "    Writing (" << writeType << "): " << img.path.filename() << std::endl;

                if (writeLocationToImage(img.path, *location))
                {
                    written++;
                    if (isEmbedded)
                    {
                        embeddedCount++;
                    }
                    else
                    {
                        sidecarCount++;
                    }
                }
            }
        }
        else
        {
            std::cout << "  Could not reverse geocode location" << std::endl;
        }

        if (clusterNum < static_cast<int>(clusters.size()))
        {
            std::this_thread::sleep_for(std::chrono::milliseconds(1100));
        }
    }

    Exiv2::XmpParser::terminate();
    curl_global_cleanup();

    std::cout << std::endl;
    std::cout << "Summary:" << std::endl;
    std::cout << "  Total images found: " << imageFiles.size() << std::endl;
    std::cout << "  Images with GPS data: " << imagesWithGPS.size() << std::endl;
    std::cout << "  Location clusters: " << clusters.size() << std::endl;
    std::cout << "  API calls made: " << clusters.size() << std::endl;
    std::cout << "  Images updated: " << written << std::endl;
    std::cout << "    - Embedded metadata: " << embeddedCount << std::endl;
    std::cout << "    - XMP sidecar files: " << sidecarCount << std::endl;

    return 0;
}
