//
//  String+Base64.swift
//  Luma
//
//  Legacy style filenames were `base64(styleId).jpg`. The mapping file
//  replaced that scheme, but old libraries still on disk are read through
//  these, so they live beside the storage layer that needs them.
//

import Foundation

extension String {
    func base64Encoded() -> String? {
        data(using: .utf8)?.base64EncodedString()
    }

    func base64Decoded() -> String? {
        guard let data = Data(base64Encoded: self) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
