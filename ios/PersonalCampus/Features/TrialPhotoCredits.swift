import SwiftUI
import UniPOUI

/// Private experience only. Local thumbnails never contact an external
/// website. Each link opens an attribution page only after an explicit tap.
struct TrialPhotoCredits: View {
    private struct Photo: Identifiable {
        let id: String
        let title: String
        let credit: String
        let source: String

        init(_ id: String, _ title: String, _ credit: String, _ source: String) {
            self.id = id
            self.title = title
            self.credit = credit
            self.source = source
        }
    }

    private static let portraits: [Photo] = [
        Photo("pfp1", "路过自动贩卖机", "Andrew Lvov", "https://unsplash.com/photos/man-with-headphones-walks-past-a-vending-machine-ObOtW68nbG8"),
        Photo("pfp3", "夜里的站台", "Jivan Garcha", "https://unsplash.com/photos/person-waiting-at-a-bus-stop-at-night-bhYGAwhuQLE"),
        Photo("pfp5", "海边背影", "Ashford Marx", "https://unsplash.com/photos/woman-with-windblown-hair-on-a-misty-beach-Z5nT83EhBiE"),
        Photo("pfp6", "帽子和围巾", "Jose P. Ortiz", "https://unsplash.com/photos/man-in-black-hoodie-wearing-black-knit-cap-znsWtJWYtzQ"),
        Photo("pfp7", "猫的近照", "Y YF", "https://unsplash.com/photos/a-close-up-of-a-cat-with-a-surprised-look-on-its-face-GcmIIj-ohSk"),
        Photo("pfp8", "凑过来的小狗", "H Wonder", "https://unsplash.com/photos/a-black-and-white-dog-looking-up-at-the-camera-mt9WJWSKfO0"),
        Photo("pfp9", "镜头对面", "Jorge César", "https://unsplash.com/photos/woman-in-black-dress-holding-camera-hfNfIwmccv8"),
        Photo("pfp10", "夜樱下的伞", "Gene Brutty", "https://unsplash.com/photos/two-people-standing-under-an-umbrella-in-the-rain-vi75RzFMS-Y"),
        Photo("pfp11", "墙上的星星", "Doon _MUC", "https://unsplash.com/photos/gritty-star-graffiti-on-a-textured-white-wall-6X_N4p7ZYdI"),
        Photo("pfp12", "小黄鸭", "engin akyurt", "https://unsplash.com/photos/a-fuzzy-yellow-duckling-stands-in-the-sun-xm0P98kCNb4"),
        Photo("pfp14", "倒着的毛绒熊", "Alicia Christin Gerald", "https://unsplash.com/photos/a-close-up-of-a-stuffed-teddy-bear-lying-down-cZjmH2UDa98"),
        Photo("pfp15", "篮框和天空", "Haberdoedas", "https://unsplash.com/photos/a-basketball-hoop-against-a-clear-blue-sky-nhHcltTVcxM"),
        Photo("pfp17", "戴墨镜的猫", "Jonatan Balderas Cabañas", "https://unsplash.com/photos/a-black-and-white-cat-wearing-glasses-looking-at-the-camera-MFkhLgaMzP4"),
        Photo("pfp18", "车窗外的灯光", "Ramon Buçard", "https://unsplash.com/photos/nighttime-tokyo-city-scene-with-a-blurred-train-7K04cwLvQp4")
    ]

    private static let artwork: [Photo] = [
        Photo("pfp2", "兔子肖像", "Yabu Chosui", "https://www.artic.edu/artworks/42068"),
        Photo("pfp13", "捞金鱼的猫", "Isoda Koryusai", "https://www.artic.edu/artworks/21177"),
        Photo("pfp16", "自画像", "Vincent van Gogh", "https://www.artic.edu/artworks/80607")
    ]

    private static let featured: [Photo] = [
        Photo("coding", "项目自习", "Dawit", "https://unsplash.com/photos/laptop-displaying-code-on-a-desk-dTmj5aXbKp4"),
        Photo("courtyard", "教学楼倒影", "BB Lu", "https://unsplash.com/photos/modern-buildings-and-trees-reflected-in-calm-water-iCwXMexsIYo"),
        Photo("eastcourt", "傍晚篮球场", "Moheb Anwari", "https://unsplash.com/photos/basketball-court-during-sunset-uMOrcpN2QzI"),
        Photo("eventgallery", "摄影展", "Yosuke Ota", "https://unsplash.com/photos/art-gallery-with-framed-works-on-white-walls-hmLJoTdJkPQ"),
        Photo("eventresume", "简历讨论", "Ehud Neuhaus", "https://unsplash.com/photos/book-beside-laptop-computer-esCc1qx6TVw"),
        Photo("lakewalk", "校园湖岸", "SnowyAlex", "https://unsplash.com/photos/modern-buildings-overlook-a-tranquil-pond-on-a-sunny-day-sicsyjF97fk"),
        Photo("nightstall", "夜宵摊", "MChe Lee", "https://unsplash.com/photos/night-street-with-illuminated-signs-and-food-stalls-uGekL4oCyek"),
        Photo("quietfloor", "阅览室", "Declan Sun", "https://unsplash.com/photos/a-long-library-aisle-with-bookshelves-and-study-desks-UG3SkpWhcKM"),
        Photo("calico", "木栏下的猫", "Vinh Nguyen", "https://unsplash.com/photos/a-calico-cat-sits-on-a-stone-wall-outdoors-2F26L1bOOLU"),
        Photo("blackcat", "墙头的猫", "Rob Wingate", "https://unsplash.com/photos/black-and-white-cat-on-ledge-ok19hMIaZ9w"),
        Photo("sleepy", "树下的猫", "Demiann", "https://unsplash.com/photos/a-silver-tabby-cat-with-green-eyes-lying-down-gjuFCWXAKJw")
    ]

    private static let original: [Photo] = [
        Photo("uni", "校园一角", "Unsplash", "https://images.unsplash.com/photo-1541339907198-e08756dedf3f"),
        Photo("library", "图书馆", "Unsplash", "https://images.unsplash.com/photo-1521587760476-6c12a4b040da"),
        Photo("campus", "校园生活", "Unsplash", "https://images.unsplash.com/photo-1498243691581-b145c3f54a5a"),
        Photo("books", "书架", "Unsplash", "https://images.unsplash.com/photo-1497633762265-9d179a990aa6"),
        Photo("book", "高数复习笔记", "Minh Đức", "https://unsplash.com/photos/desk-with-calculator-pens-and-study-papers-xY83U6AHXP4"),
        Photo("camera", "相机", "Unsplash", "https://images.unsplash.com/photo-1516035069371-29a1b244cc32"),
        Photo("camera2", "相机与镜头", "Unsplash", "https://images.unsplash.com/photo-1510127034890-ba27508e9f1c"),
        Photo("camera4", "相机特写", "Unsplash", "https://images.unsplash.com/photo-1526170375885-4d8ecf77b99f"),
        Photo("phones", "耳机", "Unsplash", "https://images.unsplash.com/photo-1505740420928-5e560c06d30e"),
        Photo("phones2", "头戴耳机", "Unsplash", "https://images.unsplash.com/photo-1546435770-a3e426bf472b"),
        Photo("keyboard", "键盘", "Unsplash", "https://images.unsplash.com/photo-1587829741301-dc798b83add3"),
        Photo("bike", "单车", "Unsplash", "https://images.unsplash.com/photo-1485965120184-e220f721d03e"),
        Photo("guitar", "吉他", "Unsplash", "https://images.unsplash.com/photo-1510915361894-db8b60106cb1"),
        Photo("shoe", "球鞋", "Unsplash", "https://images.unsplash.com/photo-1542291026-7eec264c27ff"),
        Photo("note", "纸笔", "Unsplash", "https://images.unsplash.com/photo-1455390582262-044cdead277a"),
        Photo("orange", "橘猫", "Unsplash", "https://images.unsplash.com/photo-1573865526739-10659fec78a5"),
        Photo("grey", "灰猫", "Unsplash", "https://images.unsplash.com/photo-1514888286974-6c03e2ca1dba"),
        Photo("kitten", "小猫", "Unsplash", "https://images.unsplash.com/photo-1574158622682-e40e69881006"),
        Photo("cat", "猫咪", "Unsplash", "https://images.unsplash.com/photo-1518791841217-8f162f1e1131"),
        Photo("flower", "花", "Unsplash", "https://images.unsplash.com/photo-1490750967868-88aa4486c946"),
        Photo("forest", "林间", "Unsplash", "https://images.unsplash.com/photo-1441974231531-c6227db76b6e"),
        Photo("ocean", "海边", "Unsplash", "https://images.unsplash.com/photo-1507525428034-b723cf961d3e"),
        Photo("rain", "雨天", "Unsplash", "https://images.unsplash.com/photo-1519692933481-e162a57d6721"),
        Photo("sunset", "日落", "Unsplash", "https://images.unsplash.com/photo-1472120435266-53107fd0c44a"),
        Photo("gold", "暖阳", "Unsplash", "https://images.unsplash.com/photo-1470252649378-9c29740c9fa8"),
        Photo("pink", "暮色", "Unsplash", "https://images.unsplash.com/photo-1470770841072-f978cf4d019e"),
        Photo("basket", "篮球", "Unsplash", "https://images.unsplash.com/photo-1546519638-68e109498ffc"),
        Photo("food", "食堂一角", "Unsplash", "https://images.unsplash.com/photo-1569718212165-3a8278d5f624"),
        Photo("food2", "餐桌", "Unsplash", "https://images.unsplash.com/photo-1512058564366-18510be2db19"),
        Photo("coffee", "咖啡", "Unsplash", "https://images.unsplash.com/photo-1442512595331-e89e73853f31"),
        Photo("city", "城市", "Unsplash", "https://images.unsplash.com/photo-1474181487882-5abf3f0ba6c2"),
        Photo("lake", "湖畔", "Unsplash", "https://images.unsplash.com/photo-1464822759023-fed622ff2c3b"),
        Photo("paint", "色彩", "Unsplash", "https://images.unsplash.com/photo-1541701494587-cb58502866ab"),
        Photo("laptop", "笔记本电脑", "Unsplash", "https://images.unsplash.com/photo-1496181133206-80ce9b88a853"),
        Photo("dog", "小狗", "Unsplash", "https://images.unsplash.com/photo-1587300003388-59208cc962cb"),
        Photo("bowl0", "食堂菜品一", "Unsplash", "https://images.unsplash.com/photo-1563245372-f21724e3856d"),
        Photo("bowl2", "食堂菜品二", "Unsplash", "https://images.unsplash.com/photo-1546069901-ba9599a7e63c"),
        Photo("bowl8", "食堂菜品三", "Unsplash", "https://images.unsplash.com/photo-1534422298391-e4f8c172dddb"),
        Photo("bowl11", "食堂菜品四", "Unsplash", "https://images.unsplash.com/photo-1603133872878-684f208fb84b"),
        Photo("bowl14", "食堂菜品五", "Unsplash", "https://images.unsplash.com/photo-1555507036-ab1f4038808a"),
        Photo("bowl17", "食堂菜品六", "Unsplash", "https://images.unsplash.com/photo-1578985545062-69928b1d9587"),
        Photo("bowl12", "食堂菜品七", "Unsplash", "https://images.unsplash.com/photo-1555126634-323283e090fa")
    ]

    var body: some View {
        UniDirectory {
            VStack(alignment: .leading, spacing: 12) {
                Text("谢谢镜头背后的每个人").uniFont(21, weight: .bold)
                Text("青岚大学里的昵称和发言都是虚构的。照片来自 Unsplash，版权归摄影师。另有三幅头像选自芝加哥艺术博物馆的公版馆藏。图中人物与作者没有在这里发布这些内容。")
                    .uniFont(14).lineSpacing(4).foregroundStyle(UniColor.secondary)
                if let license = URL(string: "https://unsplash.com/license") {
                    Link(destination: license) {
                        Label("查看照片许可", systemImage: "arrow.up.right")
                            .uniFont(14, weight: .semibold).foregroundStyle(UniColor.link)
                            .frame(minHeight: 44)
                    }.buttonStyle(TactileButton())
                }
            }
            Section("本期校园故事") { sources(Self.featured) }
            Section("同学头像 · 摄影") { sources(Self.portraits) }
            Section("同学头像 · 芝加哥艺术博物馆") { sources(Self.artwork) }
            Section("其他照片") { sources(Self.original) }
        }
        .navigationTitle("图片来源")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func sources(_ group: [Photo]) -> some View {
        ForEach(group) { photo in
            if let page = URL(string: photo.source) {
                Link(destination: page) {
                    HStack(spacing: 12) {
                        UniAvatar(url: "sample:" + photo.id, name: photo.title, size: 50)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(photo.title).uniFont(15, weight: .medium).foregroundStyle(UniColor.ink)
                            Text(photo.credit).uniFont(13).foregroundStyle(UniColor.secondary)
                        }
                        .multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "arrow.up.right").uniFont(13).foregroundStyle(UniColor.tertiary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(TactileButton(scale: 0.99))
                .accessibilityHint("打开作品来源")
            }
        }
    }
}
