import Source
import UIKit

final class DiscoverSearchController: SearchController {
    init(serviceForSource: @escaping (Source) -> SearchResultsService = SearchResultsService.init(source:)) {
        super.init(showsBookmarks: true, serviceForSource: serviceForSource)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) { fatalError() }
}
