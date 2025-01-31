//
//  ImageManager.swift
//  Luma
//
//  Created by Blaine Miller on 1/25/25.
//

import UIKit
class ImageManager {
    public static func saveImagesToDisk(_ images: [String:UIImage], folderName: String) {
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(folderName, isDirectory: true)
        
        do {
            try fileManager.createDirectory(at: folderURL, withIntermediateDirectories: true, attributes: nil)
            
            for item in images {
                let imageData = item.value.jpegData(compressionQuality: 1.0)
                let fileName = "\(item.key.base64Encoded() ?? "").jpg"
                let fileURL = folderURL.appendingPathComponent(fileName)
                try imageData?.write(to: fileURL)
            }
        } catch {
            print("Error saving images: \(error)")
        }
    }
    
    public static func loadImagesFromDisk(folderName: String, ids: [String]? = nil, maxWidth: CGFloat? = nil) -> [String:UIImage] {
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(folderName, isDirectory: true)
        
        var images = [String:UIImage]()
        
        do {
            let contents = try FileManager.default.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: [.contentModificationDateKey], options: [])
                
                // Sort by modification date
                let sortedContents = contents.sorted { (url1, url2) -> Bool in
                    do {
                        let attr1 = try url1.resourceValues(forKeys: [.contentModificationDateKey])
                        let attr2 = try url2.resourceValues(forKeys: [.contentModificationDateKey])
                        
                        if let date1 = attr1.contentModificationDate, let date2 = attr2.contentModificationDate {
                            return date1 > date2 // Sort by most recent first
                        }
                    } catch {
                        print("Error sorting files: \(error)")
                    }
                    return false
                }
            for url in sortedContents {
                let id = String(url.lastPathComponent.split(separator: ".")[0]).base64Decoded() ?? ""
                if let ids = ids, !ids.contains(id) {
                    continue;
                }
                    
                if let imageData = try? Data(contentsOf: url), let image = UIImage(data: imageData) {
                    if let maxWidth = maxWidth, let scaledImage = image.scaleImage(toWidth: maxWidth) {
                        images.updateValue(scaledImage, forKey: id)
                    } else {
                        images.updateValue(image, forKey: id)
                    }
                }
            }
        } catch {
            print("Error loading images: \(error)")
        }
        
        return images
    }
    
    public static func clearImagesOnDisk(folderName: String){
        let fileManager = FileManager.default
        let documentDirectory = fileManager.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let folderURL = documentDirectory.appendingPathComponent(folderName, isDirectory: true)
        do {
            let fileURLs = try fileManager.contentsOfDirectory(at: folderURL, includingPropertiesForKeys: nil)
            for url in fileURLs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if let imageData = try? Data(contentsOf: url), let _ = UIImage(data: imageData) {
                    try FileManager.default.removeItem(at: url)
                }
            }
        } catch {
            print("Error clearing images: \(error)")
        }
    }
}
