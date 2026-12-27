import Foundation

extension URL {
    init(literal: StaticString) {
        guard let url = URL(string: "\(literal)") else { preconditionFailure("\(literal) is not a URL") }
        self = url
    }
}
