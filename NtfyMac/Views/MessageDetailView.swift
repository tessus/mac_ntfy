//
//  MessageDetailView.swift
//  NtfyMac
//

import SwiftUI

struct MessageDetailView: View {
    let stored: StoredMessage
    let subscription: Subscription

    @EnvironmentObject private var settings: AppSettings
    @State private var actionStatus: [String: String] = [:]
    @State private var runningActionID: String?
    @State private var messageCopied = false
    @State private var isMessageHovered = false
    @State private var textViewerWindow: NSWindow?
    @State private var textAttachmentError: String?

    private var textAttachmentPreviewLimit: Int {
        settings.maxAttachmentSizeMB * 1_024 * 1_024
    }

    private var message: NtfyMessage { stored.message }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header

                if let body = message.message, !body.isEmpty {
                    bodyView(body)
                }

                if let attachment = message.attachment {
                    attachmentView(attachment)
                }

                if let actions = message.actions, !actions.isEmpty {
                    actionsView(actions)
                }

                metadataView
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .textBackgroundColor))
        .alert(
            "Unable to View Attachment",
            isPresented: Binding(
                get: { textAttachmentError != nil },
                set: { if !$0 { textAttachmentError = nil } }
            )
        ) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(textAttachmentError ?? "")
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Chip(text: subscription.name, systemImage: "number", tint: subscription.accentColor)
                Chip(text: message.resolvedPriority.label,
                     systemImage: message.resolvedPriority.symbol,
                     tint: message.resolvedPriority.tint)
                Spacer()
                TimestampText(date: message.date)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }

            Text(headerTitle)
                .appFont(.title, weight: .bold)
                .textSelection(.enabled)

            if !message.labelTags.isEmpty {
                FlexibleTagRow(tags: message.labelTags, tint: subscription.accentColor)
            }
        }
    }

    private var headerTitle: String {
        let prefix = message.emojiTags.joined()
        let base = message.displayTitle(fallbackTopic: subscription.name)
        return prefix.isEmpty ? base : "\(prefix) \(base)"
    }

    private func copyMessage(_ body: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(body, forType: .string)

        messageCopied = true

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            messageCopied = false
        }
    }

    @ViewBuilder
    private func bodyView(_ body: String) -> some View {
        ZStack(alignment: .topTrailing) {
            Group {
                if message.isMarkdown {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(message.markdownBlocks.enumerated()), id: \.offset) { _, block in
                            markdownBlock(block)
                        }
                    }
                } else {
                    Text(body)
                        .textSelection(.enabled)
                }
            }
            .appFont(.body)
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                copyMessage(body)
            } label: {
                Image(systemName: messageCopied ? "checkmark" : "doc.on.doc")
                    .frame(width: 28, height: 28)
                    .background(
                        Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 6)
                    )
            }
            .buttonStyle(.borderless)
            .help(messageCopied ? "Copied!" : "Copy message")
            .accessibilityLabel(messageCopied ? "Copied" : "Copy message")
            .opacity(isMessageHovered || messageCopied ? 1 : 0)

        }
        .onHover { hovering in
            isMessageHovered = hovering
        }
        .padding(16)
        .cardBackground()
    }

    @ViewBuilder
    private func markdownBlock(_ block: MarkdownBlock) -> some View {
        switch block {
        case let .text(source):
            if let attributed = try? AttributedString(
                markdown: source,
                options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
            ) {
                Text(attributed).textSelection(.enabled)
            } else {
                Text(source).textSelection(.enabled)
            }
        case let .code(source):
            ScrollView(.horizontal) {
                Text(source)
                    .appFont(.body, design: .monospaced)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: true, vertical: true)
                    .padding(12)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        case let .image(alt, url):
            Link(destination: url) {
                MessageImageView(url: url) {
                    Label(
                        alt.isEmpty ? "Open image" : alt,
                        systemImage: "photo.badge.exclamationmark"
                    )
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .buttonStyle(.plain)
            .accessibilityLabel(alt.isEmpty ? "Image" : alt)
        }
    }

    // MARK: Attachment

    private func attachmentView(_ attachment: NtfyAttachment) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Attachment", systemImage: "paperclip")
                .appFont(.subheadline, weight: .semibold)
                .foregroundStyle(.secondary)

            if let url = attachment.fileURL {
                if attachment.isImage {
                    AttachmentContentView(
                        attachment: attachment,
                        url: url
                    ) { actionsEnabled in
                        attachmentRow(
                            attachment,
                            actionsEnabled: actionsEnabled
                        )
                    }
                } else if attachment.isHostedByNtfy && attachment.isExpired {
                    attachmentErrorRow("Attachment no longer available")
                    attachmentRow(attachment, actionsEnabled: false)
                } else {
                    // Non-image attachments are not checked automatically.
                    attachmentRow(attachment, actionsEnabled: true)
                }
            } else {
                attachmentErrorRow("Attachment cannot be retrieved")
                attachmentRow(attachment, actionsEnabled: false)
            }
        }
    }

    private func attachmentRow(_ attachment: NtfyAttachment, actionsEnabled: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: attachment.isImage ? "photo" : "doc")
                .appFont(.title2)
                .foregroundStyle(.teal)
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.name)
                    .fontWeight(.medium)

                if let size = attachment.humanSize {
                    Text(size)
                        .appFont(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if actionsEnabled, let url = attachment.fileURL {
                if attachment.isText {
                    Button {
                        viewTextAttachment(attachment, url: url)
                    } label: {
                        Image(systemName: "eye")
                    }
                    .buttonStyle(.borderless)
                    .help("View")
                }

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        url.absoluteString,
                        forType: .string
                    )
                } label: {
                    Image(systemName: "doc.on.doc")
                }
                .buttonStyle(.borderless)
                .help("Copy URL")

                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Image(systemName: "arrow.down.circle")
                }
                .buttonStyle(.borderless)
                .help("Download")
            }
        }
        .padding(14)
        .cardBackground()
    }

    private func attachmentErrorRow(_ message: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .appFont(.title2)
                .foregroundStyle(.secondary)

            Text(message)
                .appFont(.subheadline)
                .foregroundStyle(.secondary)

            Spacer()
        }
        .padding(14)
        .cardBackground()
    }

    private func viewTextAttachment(_ attachment: NtfyAttachment, url: URL) {
        Task { @MainActor in
            do {
                let downloader = BoundedAttachmentDownloader(
                    maximumBytes: textAttachmentPreviewLimit
                )

                let (data, wasTruncated) = try await downloader.download(from: url)

                let text = try await Task.detached(priority: .userInitiated) {
                    try decodeTextAttachmentData(
                        data,
                        wasTruncated: wasTruncated
                    )
                }.value

                showTextViewer(
                    name: attachment.name,
                    text: text,
                    wasTruncated: wasTruncated
                )

            } catch {
                textAttachmentError = error.localizedDescription
            }
        }
    }

    private func showTextViewer(
        name: String,
        text: String,
        wasTruncated: Bool
    ) {
        let limitDescription = ByteCountFormatter.string(
            fromByteCount: Int64(textAttachmentPreviewLimit),
            countStyle: .file
        )

        let viewer = TextAttachmentViewer(
            text: text,
            wasTruncated: wasTruncated,
            limitDescription: limitDescription
        )

        if let window = textViewerWindow {
            window.title = name
            window.contentView = NSHostingView(rootView: viewer)
            window.makeKeyAndOrderFront(nil)
        } else {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 760, height: 560),
                styleMask: [.titled, .closable, .miniaturizable, .resizable],
                backing: .buffered,
                defer: false
            )

            window.center()
            window.setFrameAutosaveName("TextAttachmentViewer")
            window.title = name
            window.contentView = NSHostingView(rootView: viewer)
            window.isReleasedWhenClosed = false

            textViewerWindow = window
            window.makeKeyAndOrderFront(nil)
        }

        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: Actions

    private func actionsView(_ actions: [NtfyAction]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Actions", systemImage: "bolt")
                .appFont(.subheadline, weight: .semibold)
                .foregroundStyle(.secondary)

            ForEach(actions) { action in
                HStack(spacing: 10) {
                    Button {
                        run(action)
                    } label: {
                        Label(action.label, systemImage: action.symbol)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(subscription.accentColor)
                    .disabled(runningActionID == action.id)

                    if runningActionID == action.id {
                        ProgressView().scaleEffect(0.6)
                    } else if let status = actionStatus[action.id] {
                        Text(status).appFont(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func run(_ action: NtfyAction) {
        runningActionID = action.id
        Task { @MainActor in
            let result = await ActionRunner.run(action)
            runningActionID = nil
            switch result {
                case .opened: actionStatus[action.id] = "Opened ↗"
                case .copied: actionStatus[action.id] = "Copied 📋"
                case let .copyFailed(reason): actionStatus[action.id] = "Not copied · \(reason)"
                case let .httpSucceeded(code): actionStatus[action.id] = "Sent · \(code)"
                case let .httpFailed(reason): actionStatus[action.id] = "Failed · \(reason)"
                case let .unsupported(reason): actionStatus[action.id] = reason
            }
        }
    }

    // MARK: Metadata

    private var metadataView: some View {
        VStack(alignment: .leading, spacing: 6) {
            Divider()
            metaRow("Topic", subscription.topic)
            metaRow("Server", subscription.serverHost)
            metaRow("Message ID", message.id)
            if let click = message.clickURL {
                HStack {
                    Text("Click").foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
                    Link(click.absoluteString, destination: click).lineLimit(1)
                }
                .appFont(.caption)
            }
            metaRow("Received", AppDateFormat.fullTimestamp(message.date))
        }
        .appFont(.caption)
    }

    private func metaRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top) {
            Text(label).foregroundStyle(.secondary).frame(width: 90, alignment: .leading)
            Text(value).textSelection(.enabled)
            Spacer()
        }
    }
}

private struct TextAttachmentViewer: View {
    let text: String
    let wasTruncated: Bool
    let limitDescription: String

    var body: some View {
        VStack(spacing: 0) {
            if wasTruncated {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)

                    VStack(alignment: .leading, spacing: 3) {
                        Text("Preview truncated")
                            .fontWeight(.semibold)

                        Text(
                            "Only the first \(limitDescription) of this attachment is displayed. Download the original file to view its complete contents."
                        )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }

                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.10))
            }

            AttachmentTextView(text: text)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

private final class BoundedAttachmentDownloader: NSObject, URLSessionDataDelegate {
    private let maximumBytes: Int

    private var continuation: CheckedContinuation<(Data, Bool), Error>?
    private var session: URLSession?
    private var dataTask: URLSessionDataTask?

    private var accumulatedData = Data()
    private var wasTruncated = false
    private var responseError: Error?
    private var hasFinished = false

    init(maximumBytes: Int) {
        self.maximumBytes = maximumBytes
        super.init()
        accumulatedData.reserveCapacity(maximumBytes)
    }

    func download(from url: URL) async throws -> (Data, Bool) {
        try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation

            let session = URLSession(
                configuration: .default,
                delegate: self,
                delegateQueue: nil
            )

            self.session = session

            let task = session.dataTask(with: url)
            self.dataTask = task
            task.resume()
        }
    }

    // MARK: URLSessionDataDelegate

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping (URLSession.ResponseDisposition) -> Void
    ) {
        guard let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            responseError = URLError(.badServerResponse)
            completionHandler(.cancel)
            return
        }

        completionHandler(.allow)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive data: Data
    ) {
        guard !hasFinished, !wasTruncated else {
            return
        }

        let remainingBytes = maximumBytes - accumulatedData.count

        if data.count <= remainingBytes {
            accumulatedData.append(data)
            return
        }

        // Keep only the portion that fits within the limit.
        if remainingBytes > 0 {
            accumulatedData.append(contentsOf: data.prefix(remainingBytes))
        }

        wasTruncated = true

        // Stop downloading the remaining content.
        dataTask.cancel()
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didCompleteWithError error: Error?
    ) {
        if let responseError {
            finish(error: responseError)
        } else if wasTruncated {
            // Cancellation is expected when the limit is exceeded.
            finish(data: accumulatedData, wasTruncated: true)
        } else if let error {
            finish(error: error)
        } else {
            finish(data: accumulatedData)
        }
    }

    // MARK: Completion

    private func finish(
        data: Data? = nil,
        wasTruncated: Bool = false,
        error: Error? = nil
    ) {
        guard !hasFinished else {
            return
        }

        hasFinished = true

        let continuation = self.continuation
        self.continuation = nil

        let session = self.session
        self.session = nil
        self.dataTask = nil

        session?.finishTasksAndInvalidate()

        if let error {
            continuation?.resume(throwing: error)
        } else {
            continuation?.resume(
                returning: (data ?? Data(), wasTruncated)
            )
        }
    }
}

private func decodeTextAttachmentData(
    _ data: Data,
    wasTruncated: Bool
) throws -> String {
    if let text = String(data: data, encoding: .utf8)
        ?? String(data: data, encoding: .utf16) {
        return text
    }

    // A truncated download may end in the middle of a character.
    // Try removing the incomplete trailing bytes.
    if wasTruncated {
        for byteCount in 1...3 {
            let prefix = Data(data.dropLast(byteCount))

            if let text = String(data: prefix, encoding: .utf8) {
                return text
            }
        }

        for byteCount in 1...4 {
            let prefix = Data(data.dropLast(byteCount))

            if let text = String(data: prefix, encoding: .utf16) {
                return text
            }
        }
    }

    throw CocoaError(.fileReadInapplicableStringEncoding)
}

private struct AttachmentTextView: NSViewRepresentable {
    let text: String

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = true
        scrollView.backgroundColor = NSColor.textBackgroundColor

        let textView = NSTextView()
        textView.isEditable = false
        textView.isSelectable = true
        textView.isRichText = false
        textView.font = .monospacedSystemFont(ofSize: 13, weight: .regular)
        textView.textContainerInset = NSSize(width: 36, height: 16)
        textView.string = text
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(
            width: 0,
            height: CGFloat.greatestFiniteMagnitude
        )

        scrollView.documentView = textView
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? NSTextView,
              textView.string != text else {
            return
        }

        textView.string = text
    }
}

/// Wraps tag chips onto multiple lines.
struct FlexibleTagRow: View {
    let tags: [String]
    var tint: Color

    var body: some View {
        FlowLayout(spacing: 6) {
            ForEach(tags, id: \.self) { tag in
                Chip(text: tag, tint: tint)
            }
        }
    }
}

/// A minimal flow layout for wrapping chips (macOS 13 compatible).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var height: CGFloat = 0
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > maxWidth, x > 0 {
                height += rowHeight + spacing
                rowHeight = 0
                x = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        height += rowHeight
        return CGSize(width: maxWidth == .infinity ? x : maxWidth, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

private struct AttachmentContentView<Row: View>: View {
    let attachment: NtfyAttachment
    let url: URL
    @ViewBuilder let attachmentRow: (Bool) -> Row
    @State private var result: LoadResult = .loading
    @State private var retryID = 0

    private enum LoadResult {
        case loading
        case success(NSImage)
        case expired
        case unavailable
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch result {
                case .loading:
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 100)
                    attachmentRow(true)

                case .success(let image):
                    MessageImageView(image: image) {}
                    attachmentRow(true)

                case .expired:
                    errorRow("Attachment no longer available")
                    attachmentRow(false)

                case .unavailable:
                    errorRow(
                        "Attachment preview not available right now",
                        showsRetry: true
                    )
                    attachmentRow(true)
            }
        }
        .task(id: "\(url.absoluteString)-\(retryID)") {
            await loadAttachment()
        }
    }

    private func loadAttachment() async {
        result = .loading

        // Check hosted attachment expiration before making a request.
        if attachment.isHostedByNtfy && attachment.isExpired {
            result = .expired
            return
        }

        do {
            let request = URLRequest(url: url)
            let (data, response) = try await URLSession.shared.data(for: request)

            guard !Task.isCancelled else { return }

            guard let httpResponse = response as? HTTPURLResponse else {
                result = .unavailable
                return
            }

            guard (200..<300).contains(httpResponse.statusCode) else {
                // A failed request is only considered expired if the local
                // attachment expiration timestamp has actually passed.
                result = attachment.isHostedByNtfy && attachment.isExpired
                    ? .expired
                    : .unavailable
                return
            }

            guard let image = NSImage(data: data) else {
                result = .unavailable
                return
            }

            // Use pixel dimensions as the image's logical dimensions.
            if let bitmap = NSBitmapImageRep(data: data) {
                image.size = NSSize(
                    width: bitmap.pixelsWide,
                    height: bitmap.pixelsHigh
                )
            }

            result = .success(image)

        } catch {
            if !Task.isCancelled {
                result = .unavailable
            }
        }
    }

    private func errorRow(_ message: String, showsRetry: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle")
                .appFont(.title2)
                .foregroundStyle(.secondary)
            Text(message)
                .appFont(.subheadline)
                .foregroundStyle(.secondary)
            Spacer()
            if showsRetry {
                Button {
                    retryID += 1
                } label: {
                    Text("Retry")
                        .appFont(.caption, weight: .semibold)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Color.accentColor.opacity(0.12),
                            in: Capsule()
                        )
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .cardBackground()
    }
}
