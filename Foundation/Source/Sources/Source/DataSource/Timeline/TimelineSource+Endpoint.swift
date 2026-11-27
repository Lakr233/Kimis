//
//  TimelineSource+Endpoint.swift
//
//
//  Created by Lakr Aream on 2022/11/16.
//

import Foundation
import Module
import Storage

public extension TimelineSource {
    enum Endpoint: String, Codable, CaseIterable {
        case home
        case local
        case hybrid
        case global

        static func available(using features: [Instance.Feature: Bool]) -> [Self] {
            allCases.filter { endpoint in
                switch endpoint {
                case .home: true
                case .local, .hybrid: features[.localTimeLine] != false
                case .global: features[.globalTimeLine] != false
                }
            }
        }

        var cacheKey: Properties.Key {
            switch self {
            case .home: .timelineHomeIR
            case .local: .timelineLocalIR
            case .hybrid: .timelineHybridIR
            case .global: .timelineGlobalIR
            }
        }

        var focusKey: Properties.Key {
            switch self {
            case .home: .timelineHomeFocus
            case .local: .timelineLocalFocus
            case .hybrid: .timelineHybridFocus
            case .global: .timelineGlobalFocus
            }
        }
    }
}
