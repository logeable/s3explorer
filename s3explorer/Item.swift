//
//  Item.swift
//  s3explorer
//
//  Created by 李小龙 on 2026/5/18.
//

import Foundation
import SwiftData

@Model
final class Item {
    var timestamp: Date
    
    init(timestamp: Date) {
        self.timestamp = timestamp
    }
}
