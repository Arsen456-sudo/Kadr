import UIKit

final class CloudMessageCell: UITableViewCell {
    var representedID: UUID?
    var mediaTask: Task<Void, Never>?
    override func prepareForReuse() { super.prepareForReuse(); mediaTask?.cancel(); mediaTask = nil; representedID = nil }
    deinit { mediaTask?.cancel() }
}
