import SwiftUI
import UniPOCore
import UniPOUI

import UIKit
import ImageIO

/// Case attachments have no file URL, export menu, thumbnail database or link actions.
/// Only one PDF page is rasterized. Recheck the case on page change or app resume.
struct ReviewProofView: View {
    let id: Int64
    let attachment: ReviewAttachment
    @Environment(AuthStore.self) private var auth
    @Environment(\.scenePhase) private var phase
    @State private var page = 0
    @State private var pages = 1
    @State private var picture: UIImage?
    @State private var paragraphs: [String] = []
    @State private var error: String?
    @State private var scale: CGFloat = 1
    @State private var retry = 0

    var body: some View {
        VStack(spacing: 12) {
            Label("仅供本次核验。请勿截屏、复制或转发。", systemImage: "lock.shield")
                .font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
            if phase != .active { Spacer() }
            else if let error { UniErrorState(error) { retry += 1 } }
            else if let picture {
                GeometryReader { bounds in
                    ScrollView([.horizontal, .vertical]) {
                        Image(uiImage: picture).resizable().scaledToFit()
                            .frame(width: bounds.size.width * scale, height: bounds.size.height * scale)
                            .accessibilityLabel(attachment.displayName)
                            .onTapGesture(count: 2) { scale = scale > 1 ? 1 : 2.5 }
                    }
                }
                HStack {
                    if page > 0 { Button("上一页") { page -= 1 } }
                    Spacer()
                    Button(scale == 1 ? "放大" : "还原") { scale = scale > 1 ? 1 : 2.5 }
                    if pages > 1 { Text("\(page+1) / \(pages)").monospacedDigit() }
                    Spacer()
                    if page + 1 < pages { Button("下一页") { page += 1 } }
                }.padding(.horizontal, 20)
            } else if !paragraphs.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(paragraphs.indices, id: \.self) { i in Text(verbatim: paragraphs[i]).lineSpacing(4) }
                    }.padding(18)
                }
            } else { Spacer(); UniBusy(); Spacer() }
        }
        .privacySensitive()
        .navigationTitle(attachment.displayName).navigationBarTitleDisplayMode(.inline)
        .task(id: "\(auth.authenticationRevision)-\(phase == .active)-\(page)-\(retry)") {
            picture = nil
            paragraphs = []
            error = nil
            scale = 1
            if phase == .active { await load() }
        }
        .onDisappear { picture = nil; paragraphs = [] }
    }

    private func load() async {
        let revision = auth.authenticationRevision
        let index = page
        do {
            let bytes = try await APIClient.shared.evidenceBytes(caseID: id, attachment: attachment)
            guard !Task.isCancelled, phase == .active, revision == auth.authenticationRevision, index == page else { return }
            switch attachment.type {
            case "application/pdf":
                guard let source = CGDataProvider(data: bytes as CFData), let doc = CGPDFDocument(source),
                      doc.isUnlocked, let sheet = doc.page(at: index + 1) else { throw URLError(.cannotDecodeContentData) }
                let rect = sheet.getBoxRect(.cropBox)
                let edge = max(rect.width, rect.height)
                guard rect.width > 0, rect.height > 0, edge.isFinite else { throw URLError(.cannotDecodeContentData) }
                let rotated = sheet.rotationAngle % 180 != 0
                let size = CGSize(width: max(1, (rotated ? rect.height : rect.width) / edge * 1900),
                                  height: max(1, (rotated ? rect.width : rect.height) / edge * 1900))
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                format.opaque = true
                picture = UIGraphicsImageRenderer(size: size, format: format).image { context in
                    let canvas = context.cgContext
                    let bounds = CGRect(origin: .zero, size: size)
                    canvas.setFillColor(UIColor.white.cgColor)
                    canvas.fill(bounds)
                    canvas.translateBy(x: 0, y: size.height)
                    canvas.scaleBy(x: 1, y: -1)
                    canvas.concatenate(sheet.getDrawingTransform(.cropBox, rect: bounds, rotate: 0, preserveAspectRatio: true))
                    canvas.drawPDFPage(sheet)
                }
                pages = doc.numberOfPages
            case "image/jpeg":
                let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                                kCGImageSourceCreateThumbnailWithTransform: true,
                                                kCGImageSourceThumbnailMaxPixelSize: 2200]
                guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    throw URLError(.cannotDecodeContentData)
                }
                picture = UIImage(cgImage: cg)
            case "text/plain", "text/markdown":
                guard let text = String(data: bytes, encoding: .utf8) else { throw URLError(.cannotDecodeContentData) }
                var blocks: [String] = []
                var remaining = text[...]
                while !remaining.isEmpty {
                    let chunk = remaining.prefix(1600)
                    blocks.append(String(chunk))
                    remaining = remaining[chunk.endIndex...]
                }
                paragraphs = blocks
            default: throw URLError(.cannotDecodeContentData)
            }
        } catch {
            if !Task.isCancelled && phase == .active && revision == auth.authenticationRevision {
                self.error = error.localizedDescription
            }
        }
    }
}
