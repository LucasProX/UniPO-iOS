import SwiftUI
import UniPOCore
import UniPOUI

import Vision

struct CourseGridScanner: View {
    let photo: ToolPhoto
    let term: CampusTerm
    let next: ([CourseImportLine]) -> Void
    @State private var box: CourseScan
    @StateObject private var work = ToolWork()
    @State private var preview:UIImage?
    @State private var words: [CourseScan.Text]?

    init(photo: ToolPhoto, term: CampusTerm, next: @escaping ([CourseImportLine]) -> Void) {
        self.photo = photo
        self.term = term
        self.next = next
        var layout = CourseScan()
        layout.rows = min(6,max(1,term.hours.count / 2))
        if term.hours.count == 1 { layout.periods = 1 }
        _box = State(initialValue:layout)
    }

    private var warning: String? {
        do { try box.validate(in:term);return nil }
        catch { return error.localizedDescription }
    }

    var body: some View {
        ScrollView {
            VStack(alignment:.leading,spacing:15) {
                Text("只框住课程区域，排除顶部的日期和左边的节次。每格节数按截图设置，第一列从周一开始。")
                    .font(.subheadline).foregroundStyle(.secondary)
                Image(uiImage:preview ?? photo.thumb)
                    .resizable().scaledToFit()
                    .overlay { guides }
                    .clipShape(RoundedRectangle(cornerRadius:8))
                Group {
                    edge("左边",value:$box.left)
                    edge("右边",value:$box.right)
                    edge("上边",value:$box.top)
                    edge("下边",value:$box.bottom)
                }
                UniCounter("星期列数   \(box.columns)",value:$box.columns,in:1...7)
                UniCounter("课程行数   \(box.rows)",value:$box.rows,in:1...16)
                UniCounter("每格 \(box.periods) 节课",value:$box.periods,in:1...4)
                UniCounter("从第 \(box.first) 节开始",value:$box.first,in:1...term.hours.count)
                if let warning { Text(warning).foregroundStyle(UniColor.danger).font(.subheadline) }
                Text("识别只在设备内进行。合班、单双周、跨行或不规则排版可能需要拆开校对。")
                    .font(.footnote).foregroundStyle(.secondary)
            }.padding(17)
        }
        .safeAreaInset(edge:.bottom) {
            Button { recognize() } label: { Text("开始识别与校对").frame(maxWidth:.infinity) }
                .disabled(warning != nil).buttonStyle(UniAction(primary:true)).controlSize(.large)
                .padding(.horizontal,16).padding(.vertical,10).background(UniColor.surface)
        }
        .task(id:photo.id) {
            guard preview == nil else { return }
            let value = photo
            let raster = try? await Task.detached { try value.image(limit:1400) }.value
            if !Task.isCancelled { preview = raster }
        }
        .navigationTitle("框选课表").navigationBarTitleDisplayMode(.inline)
        .toolFlow(work)
    }

    private var guides: some View {
        Canvas { context,size in
            let left = size.width * box.left
            let top = size.height * box.top
            let width = size.width * (box.right - box.left)
            let height = size.height * (box.bottom - box.top)
            guard height > 0,width > 0 else { return }
            var shadow = Path(CGRect(origin:.zero,size:size))
            shadow.addRect(CGRect(x:left,y:top,width:width,height:height))
            context.fill(shadow,with:.color(.black.opacity(0.38)),style:FillStyle(eoFill:true))
            var line = Path()
            for col in 0...box.columns {
                let x = left + width * CGFloat(col) / CGFloat(box.columns)
                line.move(to:CGPoint(x:x,y:top))
                line.addLine(to:CGPoint(x:x,y:top+height))
            }
            for row in 0...box.rows {
                let y = top + height * CGFloat(row) / CGFloat(box.rows)
                line.move(to:CGPoint(x:left,y:y))
                line.addLine(to:CGPoint(x:left+width,y:y))
            }
            context.stroke(line,with:.color(UniColor.link),lineWidth:1.1)
        }.allowsHitTesting(false)
    }

    private func edge(_ label:String,value:Binding<Double>) -> some View {
        HStack {
            Text(label).font(.subheadline)
            UniRangeControl(value:value,in:0...1,step:0.002).accessibilityLabel(label)
            Text("\(Int((value.wrappedValue * 100).rounded()))%").font(.footnote.monospacedDigit())
                .fixedSize().frame(minWidth:40,alignment:.trailing)
        }
    }

    private func recognize() {
        let layout = box
        let base = term
        let original = photo
        let cached = words
        work.run({
            let values = try cached ?? Self.extract(original)
            return (values,try layout.group(values,term:base))
        }) { output in
            words = output.0
            next(output.1)
        }
    }

    nonisolated private static func extract(_ photo:ToolPhoto) throws -> [CourseScan.Text] {
        guard let cg = try photo.image(limit:3200).cgImage else { throw ToolIssue("截图无法读取") }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans","en-US"]
        request.usesLanguageCorrection = false
        request.minimumTextHeight = 0.003
        try VNImageRequestHandler(cgImage:cg,options:[:]).perform([request])
        try Task.checkCancellation()
        return request.results?.compactMap { row in
            guard let word = row.topCandidates(1).first else { return nil }
            return CourseScan.Text(x:Double(row.boundingBox.midX),y:1-Double(row.boundingBox.midY),content:word.string)
        } ?? []
    }
}
