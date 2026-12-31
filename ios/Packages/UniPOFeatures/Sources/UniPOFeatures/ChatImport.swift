import Foundation
import SwiftUI
import PhotosUI
import UniPOCore

enum ChatImport {
    static func document(_ url: URL) async throws -> RoomFile {
        return try await Task.detached(priority:.userInitiated) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let values = try url.resourceValues(forKeys:[.isRegularFileKey,.isSymbolicLinkKey,.fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  let size = values.fileSize, size <= RoomFile.limit else { throw ToolIssue("文件请控制在 5 MB 以内") }
            let stream = try FileHandle(forReadingFrom:url)
            defer { try? stream.close() }
            let bytes = try stream.read(upToCount:RoomFile.limit + 1) ?? Data()
            guard bytes.count == size else { throw ToolIssue("读取未完成，请重新选择文件") }
            return try RoomFile(name:url.lastPathComponent,data:bytes)
        }.value
    }

    static func photo(_ item: PhotosPickerItem) async throws -> RoomFile {
        guard let bytes = try await item.loadTransferable(type:Data.self), bytes.count <= 24_000_000 else {
            throw ToolIssue("请选择 24 MB 以内的照片")
        }
        return try await Task.detached(priority:.userInitiated) {
            let source = try ToolImaging.decode(bytes,limit:2048)
            let clean = ToolImaging.render(source.size,opaque:true) { _ in source.draw(at:.zero) }
            guard let jpeg = clean.jpegData(compressionQuality:0.84) else { throw ToolIssue("照片无法转换") }
            return try RoomFile(name:"Photo.jpg",data:jpeg,photo:true)
        }.value
    }
}
