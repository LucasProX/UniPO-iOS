import MapKit
import SwiftUI
import UniPOCore
import UniPOUI

private extension CampusItem {
    var publicPoint: CLLocationCoordinate2D? {
        guard kind == .place, let latitude, let longitude else { return nil }
        let coordinate = CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
        return CLLocationCoordinate2DIsValid(coordinate) ? coordinate : nil
    }
}

struct CampusPlacesMap: View {
    let items: [CampusItem]
    let open: (CampusItem) -> Void

    var body: some View {
        Map {
            ForEach(items) { item in
                if let point = item.publicPoint {
                    Annotation(item.title, coordinate: point) {
                        Button { open(item) } label: {
                            Image(systemName: "mappin.circle.fill")
                                .uniFont(30, weight: .semibold)
                                .foregroundStyle(UniColor.blue)
                                .background(.white, in: Circle())
                                .padding(6)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.title)
                    }
                }
            }
        }
        .mapStyle(.standard(elevation: .flat))
        .clipShape(RoundedRectangle(cornerRadius: UniRadius.button))
    }
}

struct CampusRouteButton: View {
    let item: CampusItem

    var body: some View {
        if let point = item.publicPoint {
            Button {
                let destination = MKMapItem(placemark: MKPlacemark(coordinate: point))
                destination.name = item.title
                destination.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeWalking])
            } label: { Label("在地图中查看步行路线", systemImage: "figure.walk") }
        }
    }
}

struct CampusPinEditor: View {
    @Binding var coordinate: CLLocationCoordinate2D?
    @State private var query = ""
    @State private var position: MapCameraPosition = .automatic
    @State private var problem: String?
    @State private var searching = false

    var body: some View {
        Section {
            TextField("输入学校全名或校区", text: $query)
                .submitLabel(.search)
                .onSubmit { Task { await findCampus() } }
            Button(searching ? "正在查找…" : "查找校区") { Task { await findCampus() } }
                .disabled(searching || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if let problem { Text(problem).uniFont(13).foregroundStyle(UniColor.danger) }
            MapReader { reader in
                Map(position: $position) {
                    if let coordinate { Marker("投稿点位", coordinate: coordinate).tint(UniColor.blue) }
                }
                .onTapGesture { location in
                    if let point = reader.convert(location, from: .local) { coordinate = point }
                }
            }
            .frame(height: 260)
            .clipShape(RoundedRectangle(cornerRadius: UniRadius.control))
            if coordinate != nil {
                Button("移除标记", role: .destructive) { coordinate = nil }
            }
        } header: { Text("在地图上点选公共地点") }
        footer: { Text("搜索会将输入的校名交给系统地图。请勿标注私人住址、寝室或动物位置。") }
    }

    @MainActor private func findCampus() async {
        guard !searching, !query.isEmpty else { return }
        searching = true
        problem = nil
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        do {
            let result = try await MKLocalSearch(request: request).start()
            guard let place = result.mapItems.first else {
                problem = "没有找到，请补充城市或学校全名。"
                return
            }
            coordinate = nil
            position = .region(MKCoordinateRegion(center: place.placemark.coordinate,
                                                   latitudinalMeters: 1600, longitudinalMeters: 1600))
        } catch { problem = "暂时无法搜索，可以直接移动地图选点。" }
    }
}
