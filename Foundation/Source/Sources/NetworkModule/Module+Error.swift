//
//  Module+Error.swift
//  Kimis
//
//  Created by Lakr Aream on 2022/5/7.
//

import Foundation

public struct NMError: Codable {
    public let error: ErrorMessage

    public var errorMessage: String {
        if let info = error.info {
            return "\(info.reason) \(info.param)"
        }
        return error.message
    }

    public struct ErrorMessage: Codable {
        public let id: String
        public let code: String
        public let kind: String
        public let message: String
        public let info: ErrorInfo?

        private enum CodingKeys: String, CodingKey {
            case id, code, kind, message, info
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            code = try container.decode(String.self, forKey: .code)
            kind = try container.decode(String.self, forKey: .kind)
            message = try container.decode(String.self, forKey: .message)
            // Only validation errors use param/reason; other errors (e.g. 429) have their own info shape.
            info = try? container.decode(ErrorInfo.self, forKey: .info)
        }

        public struct ErrorInfo: Codable {
            public let param: String
            public let reason: String
        }
    }
}
