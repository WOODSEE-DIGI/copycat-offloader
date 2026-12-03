//
//  FileItem.swift
//  CopyCatOffloader
//

import Foundation

struct FileItem: Identifiable {
    let id = UUID()
    let url: URL
    let filename: String
    let size: Int64
    let modificationDate: Date
    var md5Hash: String? = nil
    var isCopied: Bool = false
    var copySuccess: Bool? = nil
    var errorMessage: String? = nil
}
