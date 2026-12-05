import SwiftUI
import UIKit

private struct ConversationBubble: View {
    let message: ChatMessage
    let mine: Bool
    let reply: String?
    let palette: ChatPalette
    let context: ChatRowContext
    let width: CGFloat
    let photo: UIImage?
    let selected: String?
    let enabled: Bool
    let open: () -> Void
    let react: (String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            if let day = context.dayTitle {
                Text(day).font(.caption.weight(.semibold))
                    .padding(.horizontal, 12).padding(.vertical, 5)
                    .background(.regularMaterial, in: Capsule()).padding(.vertical, 10)
            }
            VStack(alignment: mine ? .trailing : .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 5) {
                    if let reply {
                        Text(reply).font(.subheadline).lineLimit(2)
                            .padding(.leading, 8)
                            .overlay(alignment: .leading) { Capsule().frame(width: 2) }
                    }
                    if message.attachmentKind == "photo" {
                        ZStack {
                            Rectangle().fill(.secondary.opacity(0.12))
                            if let photo {
                                Image(uiImage: photo).resizable().scaledToFill()
                            } else { Image(systemName: "photo") }
                        }
                        .frame(width: min(215, width * 0.65), height: 160)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    } else if message.attachmentFile != nil || message.postID != nil {
                        Image(systemName: message.postID != nil ? "play.rectangle" : message.attachmentKind == "audio" ? "waveform" : "doc")
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .lastTextBaseline, spacing: 7) {
                            Text(verbatim: message.text).fixedSize()
                            stamp
                        }
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(verbatim: message.text).frame(maxWidth: .infinity, alignment: .leading)
                            stamp
                        }
                    }
                }
                .font(.body).foregroundStyle(Color(uiColor: mine ? palette.outgoingText : palette.incomingText))
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Color(uiColor: mine ? palette.outgoing : palette.incoming), in: RoundedRectangle(cornerRadius: 12))
                .onTapGesture(perform: open)
                if !ChatReactions.groups(message.reactions).isEmpty {
                    HStack(spacing: 4) {
                        ForEach(ChatReactions.groups(message.reactions).map { $0.emoji }, id: \.self) { emoji in
                            Button { react(emoji) } label: {
                                Text(emoji + " " + String(ChatReactions.groups(message.reactions).first { $0.emoji == emoji }?.count ?? 0))
                                    .font(.caption.weight(.medium)).padding(.horizontal, 7).padding(.vertical, 3)
                            }.buttonStyle(.plain).background(.regularMaterial, in: Capsule())
                            .overlay { if selected == emoji { Capsule().strokeBorder(Color(uiColor: palette.tint), lineWidth: 1) } }
                            .disabled(!enabled)
                        }
                    }
                }
            }
            .frame(maxWidth: min(440, width * 0.8), alignment: mine ? .trailing : .leading)
            .frame(maxWidth: .infinity, alignment: mine ? .trailing : .leading)
        }
        .padding(.horizontal, 14).padding(.top, context.startsRun ? 8 : 2).padding(.bottom, 2)
    }

    private var stamp: some View {
        HStack(spacing: 3) {
            Text(message.createdAt, style: .time)
            if message.edited == true { Image(systemName: "pencil") }
            if mine { Image(systemName: "checkmark") }
        }.font(.caption2).opacity(0.76).fixedSize()
    }
}

final class CloudMessageCell: UITableViewCell {
    private(set) var representedID: UUID?
    var onReaction: ((String) -> Void)?
    var onOpen: (() -> Void)?
    private var render: (() -> Void)?
    private var palette: ChatPalette?
    private var photo: UIImage?
    private var enabled = true
    private var mediaTask: Task<Void, Never>?

    func show(_ message: ChatMessage, mine: Bool, reply: String?, palette: ChatPalette, context: ChatRowContext, accountID: UUID?, availableWidth: CGFloat, loadMedia: Bool = true) {
        selectionStyle = .none
        backgroundConfiguration = .clear()
        backgroundColor = .clear
        if representedID != message.id {
            mediaTask?.cancel()
            photo = nil
            if loadMedia, message.attachmentKind == "photo", let file = message.attachmentFile {
                let local = LocalStore.directory.appendingPathComponent(file)
                if let url = FileManager.default.fileExists(atPath: local.path) ? local : message.attachmentRemoteURL {
                    mediaTask = Task { [weak self] in
                        let image = await PhotoLoader.image(url, maxPixel: 720)
                        guard !Task.isCancelled, self?.representedID == message.id else { return }
                        self?.photo = image
                        self?.render?()
                    }
                }
            }
        }
        representedID = message.id
        self.palette = palette
        render = { [weak self] in
            guard let self, let colors = self.palette else { return }
            let photo = self.photo
            let enabled = self.enabled
            self.contentConfiguration = UIHostingConfiguration { [weak self] in
                ConversationBubble(message: message, mine: mine, reply: reply, palette: colors, context: context, width: availableWidth, photo: photo, selected: accountID.flatMap { ChatReactions.normalized(message.reactions)[$0.uuidString] }, enabled: enabled, open: { [weak self] in self?.onOpen?() }, react: { [weak self] in self?.onReaction?($0) })
            }.margins(.all, 0)
        }
        render?()
    }
    func applyPalette(_ palette: ChatPalette) { self.palette = palette; render?() }
    func setReactionsEnabled(_ value: Bool) { if value != enabled { enabled = value; render?() } }
    func measuredHeight(width: CGFloat) -> CGFloat { ceil(contentView.systemLayoutSizeFitting(CGSize(width: width, height: 0), withHorizontalFittingPriority: .required, verticalFittingPriority: .fittingSizeLevel).height) }
    func contextPreview() -> UITargetedPreview { UITargetedPreview(view: contentView) }
    func animateArrival() {
        contentView.alpha = 0
        contentView.transform = UIAccessibility.isReduceMotionEnabled ? .identity : CGAffineTransform(translationX: 0, y: 7)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.contentView.alpha = 1; self.contentView.transform = .identity }
    }
    override func prepareForReuse() {
        super.prepareForReuse()
        mediaTask?.cancel(); representedID = nil; render = nil
        contentView.layer.removeAllAnimations(); contentView.transform = .identity; contentView.alpha = 1
    }
}
