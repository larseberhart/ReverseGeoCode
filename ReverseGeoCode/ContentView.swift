//
//  ContentView.swift
//  ReverseGeoCode
//
//  Created by Lars Eberhart on 08.01.26.
//

import SwiftUI
import SwiftData
import QuickLookThumbnailing
import AppKit
import ImageIO
import MapKit

enum ViewMode: CaseIterable {
    case list
    case thumbnail

    var icon: String {
        switch self {
        case .list: return "list.bullet"
        case .thumbnail: return "rectangle.grid.2x2"
        }
    }
}

// MARK: - Folder Tree Node
class FileItem: NSObject, Identifiable {
    let id = UUID()
    let url: URL
    let name: String
    let isDirectory: Bool
    private(set) var children: [FileItem] = []
    private var childrenLoaded: Bool = false

    init(url: URL) {
        self.url = url
        self.name = url.lastPathComponent
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
        self.isDirectory = isDir.boolValue
    }

    func loadChildrenIfNeeded() {
        guard isDirectory, !childrenLoaded else { return }
        childrenLoaded = true
        do {
            let contents = try FileManager.default.contentsOfDirectory(
                at: url,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles]
            )
            children = contents
                .filter { fileURL in
                    var isDir: ObjCBool = false
                    FileManager.default.fileExists(atPath: fileURL.path, isDirectory: &isDir)
                    return isDir.boolValue
                }
                .sorted { $0.lastPathComponent.localizedCaseInsensitiveCompare($1.lastPathComponent) == .orderedAscending }
                .map { FileItem(url: $0) }
        } catch {
            children = []
            print("Error loading children for \(url.path): \(error)")
        }
    }
}

// MARK: - Root Content View
struct ContentView: View {
    @State private var selectedFolder: FileItem? = nil
    @State private var exifFiles: [EXIFFileItem] = []

    var body: some View {
        HStack(spacing: 0) {
            FolderBrowserView(selectedFile: $selectedFolder)
                .frame(width: 260)
                .background(Color(nsColor: .underPageBackgroundColor))

            Divider()

            GeometryReader { geometry in
                VSplitView {
                    // Upper half: File/Thumbnail view
                    Group {
                        if let folder = selectedFolder {
                            DirectoryEXIFFilesView(directory: folder, exifFiles: $exifFiles)
                        } else {
                            NoSelectionView()
                        }
                    }
                    .frame(minHeight: geometry.size.height * 0.2, idealHeight: geometry.size.height * 0.5, maxHeight: geometry.size.height * 0.8)

                    // Lower half: Map view with image markers
                    ImageMapView(exifFiles: exifFiles)
                        .frame(minHeight: geometry.size.height * 0.2, idealHeight: geometry.size.height * 0.5, maxHeight: geometry.size.height * 0.8)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

// MARK: - Map Style Option
enum MapStyleOption: String, CaseIterable {
    case standard = "Standard"
    case satellite = "Satellite"
    case hybrid = "Hybrid"
    
    var icon: String {
        switch self {
        case .standard: return "map"
        case .satellite: return "globe.americas"
        case .hybrid: return "square.2.layers.3d"
        }
    }
    
    var mapStyle: MapStyle {
        switch self {
        case .standard: return .standard
        case .satellite: return .imagery
        case .hybrid: return .hybrid
        }
    }
}

// MARK: - Image Map View
struct ImageMapView: View {
    let exifFiles: [EXIFFileItem]
    @State private var cameraPosition: MapCameraPosition = .automatic
    @State private var selectedMapStyle: MapStyleOption = .standard
    
    var filesWithCoordinates: [EXIFFileItem] {
        exifFiles.filter { $0.coordinate != nil }
    }
    
    var body: some View {
        ZStack {
            if filesWithCoordinates.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "map")
                        .font(.system(size: 48))
                        .foregroundColor(.secondary)
                    Text("No images with GPS coordinates")
                        .font(.headline)
                        .foregroundColor(.secondary)
                    Text("Select a folder with geotagged images")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(nsColor: .controlBackgroundColor))
            } else {
                Map(position: $cameraPosition, interactionModes: [.pan, .zoom, .rotate, .pitch]) {
                    ForEach(filesWithCoordinates) { file in
                        if let coordinate = file.coordinate {
                            Annotation(file.name, coordinate: coordinate) {
                                ImageThumbnailAnnotation(file: file)
                            }
                        }
                    }
                }
                .mapStyle(selectedMapStyle.mapStyle)
                .mapControls {
                    MapZoomStepper()
                    MapCompass()
                    MapScaleView()
                }
                .onChange(of: exifFiles) { _, _ in
                    updateCameraPosition()
                }
                .onAppear {
                    updateCameraPosition()
                }
                .overlay(alignment: .topTrailing) {
                    HStack(spacing: 8) {
                        Button {
                            updateCameraPosition()
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.primary)
                                .frame(width: 32, height: 32)
                                .background(.regularMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .buttonStyle(.borderless)
                        .help("Fit all images")
                        
                        Menu {
                            ForEach(MapStyleOption.allCases, id: \.self) { style in
                                Button {
                                    selectedMapStyle = style
                                } label: {
                                    Label(style.rawValue, systemImage: style.icon)
                                }
                            }
                        } label: {
                            Image(systemName: selectedMapStyle.icon)
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.primary)
                                .frame(width: 32, height: 32)
                                .background(.regularMaterial)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                    }
                    .padding(10)
                }
            }
        }
    }
    
    private func updateCameraPosition() {
        let coordinates = filesWithCoordinates.compactMap { $0.coordinate }
        guard !coordinates.isEmpty else { return }
        
        if coordinates.count == 1 {
            cameraPosition = .region(MKCoordinateRegion(
                center: coordinates[0],
                span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01)
            ))
        } else {
            // Calculate bounding box
            let lats = coordinates.map { $0.latitude }
            let lons = coordinates.map { $0.longitude }
            
            let minLat = lats.min() ?? 0
            let maxLat = lats.max() ?? 0
            let minLon = lons.min() ?? 0
            let maxLon = lons.max() ?? 0
            
            let center = CLLocationCoordinate2D(
                latitude: (minLat + maxLat) / 2,
                longitude: (minLon + maxLon) / 2
            )
            
            let span = MKCoordinateSpan(
                latitudeDelta: max((maxLat - minLat) * 1.3, 0.01),
                longitudeDelta: max((maxLon - minLon) * 1.3, 0.01)
            )
            
            cameraPosition = .region(MKCoordinateRegion(center: center, span: span))
        }
    }
}

// MARK: - Image Thumbnail Annotation
struct ImageThumbnailAnnotation: View {
    let file: EXIFFileItem
    @State private var thumbnail: NSImage?
    
    var body: some View {
        VStack(spacing: 2) {
            ZStack {
                if let thumbnail = thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(nsColor: .controlBackgroundColor))
                        .frame(width: 40, height: 40)
                        .overlay(
                            Image(systemName: "photo")
                                .foregroundColor(.secondary)
                        )
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.white, lineWidth: 2)
            )
            .shadow(radius: 2)
            
            // Pointer triangle
            Triangle()
                .fill(Color.white)
                .frame(width: 10, height: 6)
                .shadow(radius: 1)
        }
        .onAppear(perform: loadThumbnail)
    }
    
    private func loadThumbnail() {
        let size = CGSize(width: 80, height: 80)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        
        let request = QLThumbnailGenerator.Request(
            fileAt: file.url,
            size: size,
            scale: scale,
            representationTypes: .thumbnail
        )
        
        QLThumbnailGenerator.shared.generateRepresentations(for: request) { thumbnail, _, _ in
            DispatchQueue.main.async {
                if let thumbnail {
                    self.thumbnail = thumbnail.nsImage
                }
            }
        }
    }
}

// MARK: - Triangle Shape for Map Annotation
struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.closeSubpath()
        return path
    }
}

struct NoSelectionView: View {
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "folder")
                .font(.system(size: 48))
                .foregroundColor(.secondary)
            Text("Select a folder to begin")
                .font(.title3)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Folder Browser (NSOutlineView)
struct FolderOutlineView: NSViewRepresentable {
    let rootNodes: [FileItem]
    @Binding var selectedItem: FileItem?

    func makeCoordinator() -> Coordinator {
        Coordinator(selectedItem: $selectedItem)
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.rootNodes = rootNodes
        context.coordinator.configureOutlineView()
        return context.coordinator.scrollView
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {
        context.coordinator.updateIfNeeded(rootNodes: rootNodes, selectedItem: selectedItem)
    }

    final class Coordinator: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
        var rootNodes: [FileItem] = []
        @Binding var selectedItem: FileItem?
        let outlineView = NSOutlineView(frame: .zero)
        let scrollView = NSScrollView(frame: .zero)
        private let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("FolderColumn"))
        private var previousRootIDs: [UUID] = []

        init(selectedItem: Binding<FileItem?>) {
            self._selectedItem = selectedItem
            super.init()
        }

        func configureOutlineView() {
            column.title = "Folders"
            column.width = 250
            outlineView.addTableColumn(column)
            outlineView.outlineTableColumn = column
            outlineView.headerView = nil
            outlineView.rowSizeStyle = .default
            outlineView.delegate = self
            outlineView.dataSource = self
            outlineView.style = .sourceList
            outlineView.autoresizingMask = [.width, .height]
            outlineView.columnAutoresizingStyle = .uniformColumnAutoresizingStyle
            outlineView.floatsGroupRows = false
            
            scrollView.documentView = outlineView
            scrollView.hasVerticalScroller = true
            scrollView.drawsBackground = false
            
            previousRootIDs = rootNodes.map(\.id)
            outlineView.reloadData()
        }

        func updateIfNeeded(rootNodes: [FileItem], selectedItem: FileItem?) {
            let newIDs = rootNodes.map(\.id)
            if newIDs != previousRootIDs {
                self.rootNodes = rootNodes
                previousRootIDs = newIDs
                outlineView.reloadData()
            }
            // Don't sync selection here to avoid interfering with expansion
        }

        // MARK: - Data Source
        func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
            if let node = item as? FileItem {
                node.loadChildrenIfNeeded()
                return node.children.count
            }
            return rootNodes.count
        }

        func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
            if let node = item as? FileItem {
                node.loadChildrenIfNeeded()
                return node.children[index]
            }
            return rootNodes[index]
        }

        func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
            guard let node = item as? FileItem else { return false }
            // Always return true for directories - let the user try to expand
            // The outline will show empty if there are no children
            return node.isDirectory
        }

        func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
            guard let node = item as? FileItem else { return nil }
            let identifier = NSUserInterfaceItemIdentifier("FolderCell")
            let cell: NSTableCellView
            if let existing = outlineView.makeView(withIdentifier: identifier, owner: self) as? NSTableCellView {
                cell = existing
            } else {
                cell = NSTableCellView()
                cell.identifier = identifier
                
                let imageView = NSImageView()
                imageView.translatesAutoresizingMaskIntoConstraints = false
                imageView.imageScaling = .scaleProportionallyUpOrDown
                cell.addSubview(imageView)
                cell.imageView = imageView
                
                let textField = NSTextField(labelWithString: "")
                textField.translatesAutoresizingMaskIntoConstraints = false
                cell.addSubview(textField)
                cell.textField = textField
                
                NSLayoutConstraint.activate([
                    imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
                    imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
                    imageView.widthAnchor.constraint(equalToConstant: 16),
                    imageView.heightAnchor.constraint(equalToConstant: 16),
                    textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
                    textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
                    textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
                ])
            }
            
            // Get the system icon for the file/folder
            let icon = NSWorkspace.shared.icon(forFile: node.url.path)
            icon.size = NSSize(width: 16, height: 16)
            cell.imageView?.image = icon
            
            cell.textField?.stringValue = node.name
            cell.textField?.font = NSFont.systemFont(ofSize: 12)
            return cell
        }

        func outlineViewSelectionDidChange(_ notification: Notification) {
            let row = outlineView.selectedRow
            let newSelection: FileItem? = row >= 0 ? outlineView.item(atRow: row) as? FileItem : nil
            DispatchQueue.main.async { [weak self] in
                self?.selectedItem = newSelection
            }
        }
    }
}

// MARK: - Folder Browser View
struct FolderBrowserView: View {
    @Binding var selectedFile: FileItem?
    @State private var rootNodes: [FileItem] = FolderBrowserView.defaultRootNodes()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Image(systemName: "sidebar.left")
                    .foregroundColor(.secondary)
                Text("Folders")
                    .fontWeight(.medium)
                Spacer()
                Button(action: { rootNodes = FolderBrowserView.defaultRootNodes() }) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Refresh folder roots")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            FolderOutlineView(rootNodes: rootNodes, selectedItem: $selectedFile)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    static func defaultRootNodes() -> [FileItem] {
        var items: [FileItem] = []
        let fileManager = FileManager.default
        let homeURL = fileManager.homeDirectoryForCurrentUser
        items.append(FileItem(url: homeURL))

        let commonFolders = ["Desktop", "Documents", "Downloads", "Pictures"]
        for folder in commonFolders {
            let folderURL = homeURL.appendingPathComponent(folder)
            if fileManager.fileExists(atPath: folderURL.path) {
                items.append(FileItem(url: folderURL))
            }
        }

        if let volumes = fileManager.mountedVolumeURLs(includingResourceValuesForKeys: nil, options: [.skipHiddenVolumes]) {
            for volumeURL in volumes where volumeURL.path != "/" {
                items.append(FileItem(url: volumeURL))
            }
        }

        return items
    }
}

// MARK: - EXIF Compatible File Item
struct EXIFFileItem: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let name: String
    let size: Int64
    let modificationDate: Date?
    var hasGPSCoordinates: Bool = false
    var hasLocationData: Bool = false
    var latitude: Double?
    var longitude: Double?
    
    var coordinate: CLLocationCoordinate2D? {
        guard let lat = latitude, let lon = longitude else { return nil }
        return CLLocationCoordinate2D(latitude: lat, longitude: lon)
    }
    
    static func == (lhs: EXIFFileItem, rhs: EXIFFileItem) -> Bool {
        lhs.id == rhs.id &&
        lhs.hasGPSCoordinates == rhs.hasGPSCoordinates &&
        lhs.hasLocationData == rhs.hasLocationData &&
        lhs.latitude == rhs.latitude &&
        lhs.longitude == rhs.longitude
    }

    init(url: URL) {
        self.url = url
        self.name = url.lastPathComponent
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        self.size = attributes?[.size] as? Int64 ?? 0
        self.modificationDate = attributes?[.modificationDate] as? Date
    }

    mutating func loadEXIFMetadata() {
        let isRawFile = Self.isRawFile(url)
        
        // For RAW files, check XMP sidecar first
        if isRawFile {
            loadFromXMPSidecar()
        }
        
        // Try to read from the image file itself
        if let imageSource = CGImageSourceCreateWithURL(url as CFURL, nil),
           let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [String: Any] {
            
            // Check GPS data if not already found
            if !hasGPSCoordinates, let gpsDict = properties[kCGImagePropertyGPSDictionary as String] as? [String: Any] {
                if let lat = gpsDict[kCGImagePropertyGPSLatitude as String] as? Double,
                   let lon = gpsDict[kCGImagePropertyGPSLongitude as String] as? Double {
                    var finalLat = lat
                    var finalLon = lon
                    
                    // Apply latitude reference (N/S)
                    if let latRef = gpsDict[kCGImagePropertyGPSLatitudeRef as String] as? String, latRef == "S" {
                        finalLat = -lat
                    }
                    // Apply longitude reference (E/W)
                    if let lonRef = gpsDict[kCGImagePropertyGPSLongitudeRef as String] as? String, lonRef == "W" {
                        finalLon = -lon
                    }
                    
                    latitude = finalLat
                    longitude = finalLon
                    hasGPSCoordinates = true
                }
            }
            
            // Check IPTC location data if not already found
            if !hasLocationData, let iptcDict = properties[kCGImagePropertyIPTCDictionary as String] as? [String: Any] {
                let hasCountry = iptcDict[kCGImagePropertyIPTCCountryPrimaryLocationName as String] != nil
                let hasState = iptcDict[kCGImagePropertyIPTCProvinceState as String] != nil
                let hasCity = iptcDict[kCGImagePropertyIPTCCity as String] != nil
                let hasLocation = iptcDict[kCGImagePropertyIPTCSubLocation as String] != nil
                hasLocationData = hasCountry || hasState || hasCity || hasLocation
            }
            
            // Check embedded XMP data if location not found yet
            if !hasLocationData, let xmpDict = properties["{XMP}"] as? [String: Any] {
                hasLocationData = xmpDict.keys.contains { key in
                    let lower = key.lowercased()
                    return lower.contains("country") || lower.contains("state") || lower.contains("city") || lower.contains("location")
                }
            }
        }
        
        // For non-RAW files, also check XMP sidecar as fallback
        if !isRawFile && (!hasGPSCoordinates || !hasLocationData) {
            loadFromXMPSidecar()
        }
    }
    
    private mutating func loadFromXMPSidecar() {
        // Try common XMP sidecar naming conventions
        let xmpURLs = [
            url.deletingPathExtension().appendingPathExtension("xmp"),
            url.deletingPathExtension().appendingPathExtension("XMP"),
            URL(fileURLWithPath: url.path + ".xmp"),
            URL(fileURLWithPath: url.path + ".XMP")
        ]
        
        for xmpURL in xmpURLs {
            if FileManager.default.fileExists(atPath: xmpURL.path) {
                parseXMPFile(at: xmpURL)
                if hasGPSCoordinates && hasLocationData {
                    break
                }
            }
        }
    }
    
    private mutating func parseXMPFile(at xmpURL: URL) {
        guard let xmpData = try? Data(contentsOf: xmpURL),
              let xmpString = String(data: xmpData, encoding: .utf8) else { return }
        
        // Check for GPS coordinates in XMP
        if !hasGPSCoordinates {
            let hasGPSLatitude = xmpString.contains("exif:GPSLatitude") || xmpString.contains("GPSLatitude")
            let hasGPSLongitude = xmpString.contains("exif:GPSLongitude") || xmpString.contains("GPSLongitude")
            hasGPSCoordinates = hasGPSLatitude && hasGPSLongitude
        }
        
        // Check for location data in XMP (IPTC and photoshop namespaces)
        if !hasLocationData {
            let locationIndicators = [
                "photoshop:Country", "photoshop:State", "photoshop:City",
                "Iptc4xmpCore:Location", "Iptc4xmpExt:LocationShown",
                "iptc:CountryCode", "iptc:CountryName",
                "Iptc4xmpCore:CountryCode", "Iptc4xmpCore:ProvinceState", "Iptc4xmpCore:City",
                "dc:coverage" // Dublin Core coverage can include location
            ]
            hasLocationData = locationIndicators.contains { xmpString.contains($0) }
        }
    }
    
    static func isRawFile(_ url: URL) -> Bool {
        let rawExtensions = ["dng", "cr2", "cr3", "nef", "arw", "orf", "rw2", "raf", "srw", "pef", "raw"]
        return rawExtensions.contains(url.pathExtension.lowercased())
    }

    static func isEXIFCompatible(_ url: URL) -> Bool {
        let compatibleExtensions = [
            "jpg", "jpeg", "png", "tiff", "tif", "heic", "heif", "webp",
            "dng", "cr2", "nef", "arw", "orf", "rw2"
        ]
        return compatibleExtensions.contains(url.pathExtension.lowercased())
    }
}

struct FileStatistics {
    var totalFiles: Int = 0
    var filesWithGPS: Int = 0
    var filesWithLocation: Int = 0
    var isLoading: Bool = true
}

// MARK: - Directory EXIF Files View
struct DirectoryEXIFFilesView: View {
    let directory: FileItem
    @Binding var exifFiles: [EXIFFileItem]
    @State private var isLoading = true
    @State private var viewMode: ViewMode = .list
    @State private var statistics: FileStatistics = FileStatistics()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .font(.title2)
                    .foregroundColor(.accentColor)

                VStack(alignment: .leading, spacing: 2) {
                    Text(directory.name)
                        .font(.title2)
                        .fontWeight(.semibold)
                    Text("EXIF-compatible files for processing")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }

                Spacer()

                Picker("", selection: $viewMode) {
                    ForEach(ViewMode.allCases, id: \.self) { mode in
                        Image(systemName: mode.icon)
                            .tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 140)

                Text("\(exifFiles.count) files")
                    .font(.caption)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.15))
                    .cornerRadius(8)

                Button(action: reverseGeocode) {
                    Label("Reverse Geocode", systemImage: "mappin.and.ellipse")
                }
                .buttonStyle(.borderedProminent)
                .disabled(isLoading || exifFiles.isEmpty || statistics.filesWithGPS == 0)
                .help("Add location metadata to images based on GPS coordinates")
            }
            .padding()

            Divider()

            if isLoading {
                VStack(spacing: 8) {
                    ProgressView()
                    Text("Scanning folder…")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                switch viewMode {
                case .list:
                    EXIFFilesListView(exifFiles: exifFiles)
                case .thumbnail:
                    EXIFFilesThumbnailView(exifFiles: exifFiles)
                }
            }

            StatusBarView(statistics: statistics)
        }
        .onAppear(perform: loadEXIFFiles)
        .onChange(of: directory.url) { _, _ in
            loadEXIFFiles()
        }
    }

    private func loadEXIFFiles() {
        isLoading = true
        exifFiles = []
        statistics = FileStatistics(totalFiles: 0, filesWithGPS: 0, filesWithLocation: 0, isLoading: true)

        DispatchQueue.global(qos: .userInitiated).async {
            var files: [EXIFFileItem] = []

            do {
                let contents = try FileManager.default.contentsOfDirectory(
                    at: directory.url,
                    includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                )

                for url in contents {
                    var isDirectory: ObjCBool = false
                    FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)

                    if !isDirectory.boolValue && EXIFFileItem.isEXIFCompatible(url) {
                        var item = EXIFFileItem(url: url)
                        item.loadEXIFMetadata()
                        files.append(item)
                    }
                }

                files.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            } catch {
                print("Error loading directory: \(error)")
            }

            let stats = FileStatistics(
                totalFiles: files.count,
                filesWithGPS: files.filter { $0.hasGPSCoordinates }.count,
                filesWithLocation: files.filter { $0.hasLocationData }.count,
                isLoading: false
            )

            DispatchQueue.main.async {
                self.exifFiles = files
                self.statistics = stats
                self.isLoading = false
            }
        }
    }

    /// Runs the reversegeo tool to add location metadata to images
    /// based on their GPS coordinates using OpenStreetMap Nominatim API.
    private func reverseGeocode() {
        isLoading = true
        
        // Path to the compiled reversegeo executable
        let possiblePaths = [
            Bundle.main.bundlePath + "/Contents/Resources/reversegeo",
            "/Users/larseberhart/Documents/Coding/ReverseGeoCode/ReverseGeoCode/reversegeo"
        ]
        
        guard let executablePath = possiblePaths.first(where: { FileManager.default.fileExists(atPath: $0) }) else {
            print("❌ ReverseGeo executable not found at any of these paths:")
            possiblePaths.forEach { print("  - \($0)") }
            isLoading = false
            return
        }
        
        print("🔧 Using executable: \(executablePath)")
        print("📁 Processing directory: \(directory.url.path)")
        
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = [directory.url.path]
        process.currentDirectoryURL = directory.url
        
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                try process.run()
                process.waitUntilExit()
                
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                let output = String(data: data, encoding: .utf8) ?? ""
                
                DispatchQueue.main.async {
                    if process.terminationStatus == 0 {
                        print("✅ Reverse geocoding completed successfully")
                        print(output)
                        // Reload files to reflect changes
                        self.loadEXIFFiles()
                    } else {
                        print("❌ Reverse geocoding failed with status: \(process.terminationStatus)")
                        print(output)
                        self.isLoading = false
                    }
                }
            } catch {
                DispatchQueue.main.async {
                    print("❌ Failed to run ReverseGeo executable: \(error)")
                    self.isLoading = false
                }
            }
        }
    }
}

// MARK: - EXIF Files List View
struct EXIFFilesListView: View {
    let exifFiles: [EXIFFileItem]

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("#")
                    .frame(width: 40, alignment: .leading)
                Text("Filename")
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text("GPS")
                    .frame(width: 50, alignment: .center)
                Text("Location")
                    .frame(width: 70, alignment: .center)
            }
            .font(.caption)
            .fontWeight(.medium)
            .foregroundColor(.secondary)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(exifFiles.enumerated()), id: \.element.id) { index, file in
                        EXIFFileRow(file: file, index: index + 1)
                    }
                }
            }
        }
    }
}

// MARK: - EXIF Files Thumbnail View
struct EXIFFilesThumbnailView: View {
    let exifFiles: [EXIFFileItem]

    private let columns = [
        GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 12)
    ]

    var body: some View {
        ScrollView {
            LazyVGrid(columns: columns, spacing: 12) {
                ForEach(Array(exifFiles.enumerated()), id: \.element.id) { index, file in
                    EXIFFileThumbnailCell(file: file, index: index + 1)
                }
            }
            .padding(16)
        }
    }
}

// MARK: - EXIF File Thumbnail Cell
struct EXIFFileThumbnailCell: View {
    let file: EXIFFileItem
    let index: Int
    @State private var thumbnail: NSImage?
    @State private var isHovered = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topLeading) {
                Group {
                    if let thumbnail = thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Rectangle()
                            .fill(Color(nsColor: .controlBackgroundColor))
                            .overlay(
                                Image(systemName: imageIcon(for: file.url))
                                    .font(.system(size: 32))
                                    .foregroundColor(.secondary)
                            )
                    }
                }
                .frame(width: 120, height: 90)
                .clipShape(RoundedRectangle(cornerRadius: 8))

                Text("\(index)")
                    .font(.caption2)
                    .fontWeight(.bold)
                    .foregroundColor(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.accentColor)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .padding(4)
            }

            Text(file.name)
                .font(.caption)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .frame(width: 120)
        }
        .padding(8)
        .background(isHovered ? Color.accentColor.opacity(0.1) : Color.clear)
        .cornerRadius(8)
        .onHover { hovering in
            isHovered = hovering
        }
        .onAppear(perform: loadThumbnail)
    }

    private func loadThumbnail() {
        let size = CGSize(width: 240, height: 180)
        let scale = NSScreen.main?.backingScaleFactor ?? 2.0

        let request = QLThumbnailGenerator.Request(
            fileAt: file.url,
            size: size,
            scale: scale,
            representationTypes: .thumbnail
        )

        request.iconMode = false

        QLThumbnailGenerator.shared.generateRepresentations(for: request) { thumbnail, _, _ in
            DispatchQueue.main.async {
                if let thumbnail {
                    self.thumbnail = thumbnail.nsImage
                }
            }
        }
    }

    private func imageIcon(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png": return "photo"
        case "heic", "heif": return "photo.artframe"
        case "tiff", "tif": return "photo.stack"
        case "webp": return "photo"
        case "dng", "cr2", "nef", "arw", "orf", "rw2": return "camera.aperture"
        default: return "photo"
        }
    }
}

// MARK: - EXIF File Row View
struct EXIFFileRow: View {
    let file: EXIFFileItem
    let index: Int
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 0) {
            Text("\(index)")
                .font(.system(.body, design: .monospaced))
                .foregroundColor(.secondary)
                .frame(width: 40, alignment: .leading)

            HStack(spacing: 8) {
                Image(systemName: imageIcon(for: file.url))
                    .foregroundColor(.orange)
                    .font(.system(size: 14))

                Text(file.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Image(systemName: file.hasGPSCoordinates ? "location.fill" : "location.slash")
                .foregroundColor(file.hasGPSCoordinates ? .green : .secondary.opacity(0.4))
                .font(.system(size: 14))
                .frame(width: 50, alignment: .center)

            Image(systemName: file.hasLocationData ? "mappin.circle.fill" : "mappin.slash")
                .foregroundColor(file.hasLocationData ? .blue : .secondary.opacity(0.4))
                .font(.system(size: 14))
                .frame(width: 70, alignment: .center)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(isHovered ? Color.accentColor.opacity(0.1) : (index % 2 == 0 ? Color.clear : Color(nsColor: .controlBackgroundColor).opacity(0.5)))
        .onHover { hovering in
            isHovered = hovering
        }
    }

    private func imageIcon(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "jpg", "jpeg", "png": return "photo"
        case "heic", "heif": return "photo.artframe"
        case "tiff", "tif": return "photo.stack"
        case "webp": return "photo"
        case "dng", "cr2", "nef", "arw", "orf", "rw2": return "camera.aperture"
        default: return "photo"
        }
    }
}

// MARK: - Status Bar View
struct StatusBarView: View {
    let statistics: FileStatistics

    var body: some View {
        HStack(spacing: 20) {
            StatusBarItem(
                icon: "photo.stack",
                label: "Photos",
                value: statistics.isLoading ? "..." : "\(statistics.totalFiles)",
                color: .primary
            )

            Divider()
                .frame(height: 16)

            StatusBarItem(
                icon: "location.fill",
                label: "With GPS",
                value: statistics.isLoading ? "..." : "\(statistics.filesWithGPS)",
                color: statistics.filesWithGPS > 0 ? .green : .secondary
            )

            Divider()
                .frame(height: 16)

            StatusBarItem(
                icon: "mappin.and.ellipse",
                label: "With Location",
                value: statistics.isLoading ? "..." : "\(statistics.filesWithLocation)",
                color: statistics.filesWithLocation > 0 ? .blue : .secondary
            )

            Spacer()

            if !statistics.isLoading && statistics.totalFiles > 0 {
                Text("\(Int(Double(statistics.filesWithGPS) / Double(statistics.totalFiles) * 100))% GPS")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text("•")
                    .foregroundColor(.secondary)

                Text("\(Int(Double(statistics.filesWithLocation) / Double(statistics.totalFiles) * 100))% Location")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

struct StatusBarItem: View {
    let icon: String
    let label: String
    let value: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: 12))
                .foregroundColor(color)

            Text(label)
                .font(.caption)
                .foregroundColor(.secondary)

            Text(value)
                .font(.system(.caption, design: .monospaced))
                .fontWeight(.medium)
                .foregroundColor(color)
        }
    }
}

#Preview {
    ContentView()
        .modelContainer(for: Item.self, inMemory: true)
}
