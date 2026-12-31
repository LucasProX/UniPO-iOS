import Foundation
#if canImport(Compression)
import Compression
#endif

/// Reads selected worksheet parts in memory. Never extracts archive paths on disk.
struct CourseWorkbookArchive {
    let bytes: [UInt8]
    let invalid = ToolIssue("无法读取工作簿，请确认未加密、未损坏，或另存为 CSV")
    let maximum = 8 * 1024 * 1024

    init(_ data:Data) throws {
        guard data.count >= 22, data.count <= 4*1024*1024 else { throw ToolIssue("请选择 4 MB 以内的 Excel 课表") }
        bytes = Array(data)
    }

    private func u16(_ n:Int) -> Int { Int(bytes[n]) | (Int(bytes[n+1]) << 8) }
    private func u32(_ n:Int) -> Int { u16(n) | (u16(n+2) << 16) }

    func extract() throws -> [String:Data] {
        let earliest = max(0,bytes.count-65557)
        guard let footer = stride(from:bytes.count-22, through:earliest,by:-1).first(where:{
            self.u32($0) == 0x06054b50 && $0+22+self.u16($0+20) == self.bytes.count
        }), u32(footer+4) == 0, u16(footer+8) == u16(footer+10), (1...512).contains(u16(footer+10)) else { throw invalid }
        var n = u32(footer+16)
        guard n + u32(footer+12) == footer else { throw invalid }
        let filesEnd = n
        var files = [String:Data]()
        var size = 0
        for _ in 0..<u16(footer+10) {
            try Task.checkCancellation()
            guard n+46 <= footer, u32(n) == 0x02014b50 else { throw invalid }
            let filenameSize = u16(n+28)
            let next = n+46+filenameSize+u16(n+30)+u16(n+32)
            guard next <= footer else { throw invalid }
            let path = String(decoding:bytes[(n+46)..<(n+46+filenameSize)],as:UTF8.self)
            defer { n = next }
            guard path == "xl/sharedStrings.xml" || path == "xl/workbook.xml" ||
                    path.range(of:#"^xl/worksheets/sheet[0-9]{1,4}\.xml$"#,options:.regularExpression) != nil else { continue }
            let method = u16(n+10)
            let count = u32(n+20)
            let length = u32(n+24)
            let start = u32(n+42)
            size += length
            guard size <= maximum, files.count < 34 else { throw ToolIssue("表格解压后过大，请仅保留课表工作表") }
            guard files[path] == nil, u16(n+8) & 1 == 0, start + 30 <= filesEnd, u32(start) == 0x04034b50,
                  method == u16(start+8), u16(start+6) & 1 == 0, filenameSize == u16(start+26) else { throw invalid }
            let payload = start + 30 + filenameSize + u16(start+28)
            guard payload + count <= filesEnd,
                  bytes[(start+30)..<(start+30+filenameSize)].elementsEqual(bytes[(n+46)..<(n+46+filenameSize)]) else { throw invalid }
            let input = Array(bytes[payload..<(payload+count)])
            let output: Data
            switch method {
            case 0:
                guard input.count == length else { throw invalid }
                output = Data(input)
            case 8: output = try inflate(input,size:length)
            default: throw invalid
            }
            guard ToolArchive.checksum(output) == UInt32(u32(n+16)) else { throw invalid }
            files[path] = output
        }
        guard n == footer else { throw invalid }
        return files
    }

    private func inflate(_ input:[UInt8],size:Int) throws -> Data {
        #if canImport(Compression)
        guard !input.isEmpty else { throw invalid }
        var buffer = [UInt8](repeating:0,count:size+1)
        let copied = input.withUnsafeBufferPointer { source in
            buffer.withUnsafeMutableBufferPointer { destination in
                compression_decode_buffer(destination.baseAddress!,destination.count,
                                          source.baseAddress!,source.count,nil,COMPRESSION_ZLIB)
            }
        }
        guard copied == size else { throw invalid }
        return Data(buffer.prefix(size))
        #else
        throw ToolIssue("当前平台没有系统解压框架，请改用 CSV")
        #endif
    }
}
