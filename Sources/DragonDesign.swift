import SwiftUI
import UIKit

enum DragonPalette {
    static let navy = Color(red:0.055,green:0.095,blue:0.17)
    static let navyLight = Color(red:0.11,green:0.18,blue:0.29)
    static let gold = Color(red:0.93,green:0.76,blue:0.40)
    static let silver = Color(red:0.74,green:0.80,blue:0.88)
    static let adaptiveGold = Color(uiColor:UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red:0.93,green:0.76,blue:0.40,alpha:1)
            : UIColor(red:0.47,green:0.32,blue:0.08,alpha:1)
    })
    static func accent(_ choice:String) -> Color {
        switch choice {
        case "Lam":return .blue
        case "Ngọc":return .teal
        case "Vàng":return adaptiveGold
        default:return adaptiveGold
        }
    }
    static func symbol(_ item:Entry) -> Color {
        if item.folder { return adaptiveGold }
        switch FileCategory.classify(item) {
        case .images:return .purple
        case .videos:return .pink
        case .audio:return .teal
        case .archives:return adaptiveGold
        case .documents:return .blue
        default:return .secondary
        }
    }
}
// Original in-app stylized dragon seal, drawn with lightweight vector paths.
// The user's existing app-icon asset remains unchanged.
struct DragonSeal: View {
    var body:some View {
        ZStack {
            RoundedRectangle(cornerRadius:12).fill(DragonPalette.navy)
            RoundedRectangle(cornerRadius:12).strokeBorder(DragonPalette.gold.opacity(0.65),lineWidth:1)
            GeometryReader { geo in
                let w = geo.size.width,h = geo.size.height
                Path { p in
                    p.move(to:CGPoint(x:w*0.25,y:h*0.75))
                    p.addQuadCurve(to:CGPoint(x:w*0.53,y:h*0.72),control:CGPoint(x:w*0.41,y:h*0.88))
                    p.addQuadCurve(to:CGPoint(x:w*0.43,y:h*0.49),control:CGPoint(x:w*0.72,y:h*0.60))
                    p.addQuadCurve(to:CGPoint(x:w*0.35,y:h*0.28),control:CGPoint(x:w*0.23,y:h*0.41))
                    p.addLine(to:CGPoint(x:w*0.42,y:h*0.14))
                    p.addLine(to:CGPoint(x:w*0.49,y:h*0.27))
                    p.addLine(to:CGPoint(x:w*0.66,y:h*0.18))
                    p.addLine(to:CGPoint(x:w*0.62,y:h*0.33))
                    p.addLine(to:CGPoint(x:w*0.79,y:h*0.39))
                    p.addLine(to:CGPoint(x:w*0.68,y:h*0.49))
                    p.addLine(to:CGPoint(x:w*0.54,y:h*0.46))
                    p.addQuadCurve(to:CGPoint(x:w*0.69,y:h*0.65),control:CGPoint(x:w*0.72,y:h*0.51))
                    p.addQuadCurve(to:CGPoint(x:w*0.50,y:h*0.86),control:CGPoint(x:w*0.66,y:h*0.87))
                }.stroke(DragonPalette.gold,style:StrokeStyle(lineWidth:max(1.3,w*0.055),lineCap:.round,lineJoin:.round))
                Circle().fill(DragonPalette.gold).frame(width:w*0.055,height:w*0.055)
                    .position(x:w*0.59,y:h*0.36)
            }.padding(3)
        }.aspectRatio(1,contentMode:.fit).accessibilityHidden(true)
    }
}
struct DragonFileGlyph:View {
    let item:Entry
    var size:CGFloat = 38
    var body:some View {
        Group {
            if item.url.pathExtension.lowercased() == "sangfile" && !item.folder {
                DragonSeal()
            } else {
                ZStack {
                    RoundedRectangle(cornerRadius:size*0.25).fill(DragonPalette.symbol(item).opacity(0.12))
                    Image(systemName:item.icon).font(.system(size:size*0.52,weight:.medium))
                        .foregroundColor(DragonPalette.symbol(item))
                }
            }
        }.frame(width:size,height:size).accessibilityHidden(true)
    }
}
struct DragonHero:View {
    let subtitle:String
    let value:String
    let detail:String
    var body:some View {
        HStack(alignment:.center,spacing:12) {
            DragonSeal().frame(width:48,height:48)
            VStack(alignment:.leading,spacing:5) {
                Text(subtitle).font(.caption.weight(.semibold)).foregroundColor(DragonPalette.gold)
                Text(value).font(.system(.title2,design:.rounded).weight(.bold)).foregroundColor(.white)
                    .lineLimit(2)
                Text(detail).font(.caption).foregroundColor(DragonPalette.silver).lineLimit(3)
            }
            Spacer(minLength:0)
        }.frame(maxWidth:.infinity,alignment:.leading).padding(14)
            .background(LinearGradient(colors:[DragonPalette.navy,DragonPalette.navyLight],startPoint:.topLeading,endPoint:.bottomTrailing),
                        in:RoundedRectangle(cornerRadius:18))
            .overlay(RoundedRectangle(cornerRadius:18).strokeBorder(DragonPalette.gold.opacity(0.25),lineWidth:1))
            .accessibilityElement(children:.combine)
    }
}
struct DragonSettingsView:View {
    @ObservedObject var store:Workspace
    @ObservedObject var downloads:DownloadManager
    @Binding var theme:String
    @Binding var accent:String
    @AppStorage("SangFile.Compact.v2") private var compact = false
    @AppStorage("SangFile.Tools.v2") private var tools = true
    @AppStorage("SangFile.ShowHidden.v2") private var hidden = true
    var body:some View {
        List {
            Section {
                DragonHero(subtitle:"DRAGON SIGNATURE",value:"SangFile Pro",
                           detail:"Dragon Pro Edition · Không gian tập tin của riêng bạn")
                    .listRowInsets(EdgeInsets(top:8,leading:0,bottom:8,trailing:0))
                    .listRowBackground(Color.clear)
            }
            Section("Giao diện") {
                Picker("Chế độ",selection:$theme) { ForEach(["Hệ thống","Sáng","Tối"],id:\.self){Text($0)} }
                Picker("Màu nhấn",selection:$accent) {
                    Text("Vàng kim").tag("Vàng")
                    Text("Xanh lam").tag("Lam")
                    Text("Xanh ngọc").tag("Ngọc")
                }
                Toggle("Giao diện thu gọn",isOn:$compact)
                Toggle("Thanh công cụ nhanh",isOn:$tools)
                Toggle("Hiện tập tin ẩn",isOn:$hidden)
            }
            Section("Quản lý dữ liệu") {
                NavigationLink { PackageLibraryView(store:store) } label:{Label("Thư viện SangFile",systemImage:"books.vertical")}
                NavigationLink { ReplacementHistoryView(root:store.root) } label:{Label("Lịch sử thay thế",systemImage:"clock.arrow.circlepath")}
                NavigationLink { DocumentStudioView(store:store) } label:{Label("Document Studio",systemImage:"doc.text.magnifyingglass")}
                NavigationLink { SmartLibraryView(store:store) } label:{Label("Smart Library",systemImage:"magnifyingglass.circle")}
                NavigationLink { AppDataHubView(store:store) } label:{Label("App Data Hub",systemImage:"square.grid.2x2")}
                NavigationLink { AppDataExplorerView(store:store) } label:{Label("Dữ liệu ứng dụng",systemImage:"folder.badge.gearshape")}
                NavigationLink { AppStorageManagerView(store:store) } label:{Label("Ứng dụng & bộ nhớ",systemImage:"internaldrive")}
                NavigationLink { SmartCleanerView(store:store) } label:{Label("Dọn dẹp Workspace",systemImage:"sparkles")}
                NavigationLink { DownloadCenter(manager:downloads) } label:{Label("Trình tải xuống",systemImage:"arrow.down.circle")}
            }
            Section("Ứng dụng") {
                LabeledContent("Phiên bản",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Yêu cầu",value:"iOS 16+")
                NavigationLink { DragonDiagnosticsView(root:store.root) } label:{Label("Kiểm tra hệ thống",systemImage:"checkmark.shield")}
                NavigationLink { DragonGuideView() } label:{Label("Hướng dẫn sử dụng",systemImage:"book")}
                Label("Dữ liệu lưu cục bộ trong Workspace",systemImage:"lock.shield")
                Text("Không truy cập dữ liệu riêng của ứng dụng khác. Nhập và chia sẻ tài liệu qua Tệp.")
                    .font(.caption).foregroundColor(.secondary)
            }
        }.navigationTitle("Cài đặt")
    }
}

struct DragonDiagnosticsView:View {
    let root:URL
    @State private var summary:DiagnosticSummary?
    @State private var busy = false
    var body:some View {
        List {
            Section {
                DragonHero(subtitle:"DRAGON PRO",value:"Kiểm tra hệ thống",detail:"Kiểm tra cục bộ, không sửa tập tin.")
                Button("Kiểm tra lại"){run()}.disabled(busy)
                if busy {ProgressView()}
            }
            Section("Phiên bản") {
                LabeledContent("SangFile",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—")
                LabeledContent("Build",value:Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—")
                LabeledContent("iOS",value:UIDevice.current.systemVersion)
                LabeledContent("Bundle ID",value:Bundle.main.bundleIdentifier ?? "—")
            }
            if let result = summary {
                Section("Kiểm tra thực tế") {
                    LabeledContent("Workspace",value:result.workspace ? "Đọc được":"Không đọc được")
                    LabeledContent("Dung lượng trống",value:result.free.map{sizeText($0)} ?? "Không đọc được")
                    LabeledContent("Cache riêng",value:result.cache.map{sizeText($0)} ?? "Không đọc được")
                    if result.partial { Text("Quét cache giới hạn 5.000 mục.").font(.caption) }
                }
            }
            Section("Phạm vi quyền") {
                Text("Workspace, thư mục được cấp quyền trong Tệp, và bộ nhớ đệm của SangFile. Không có quyền mặc định đối với container riêng của ứng dụng khác.")
                Text("Kiểm tra này không phải kiểm định bảo mật toàn diện hoặc đo hiệu năng.").font(.caption).foregroundColor(.secondary)
            }
        }.navigationTitle("Kiểm tra hệ thống").task {if summary == nil {run()}}
    }
    private struct DiagnosticSummary {
        let workspace:Bool
        let free:Int64?
        let cache:Int64?
        let partial:Bool
        static func read(_ root:URL) -> DiagnosticSummary {
            let readable = (try? WorkbenchFiles.kind(root)) == .typeDirectory && FileManager.default.isReadableFile(atPath:root.path)
            let disk = try? DeviceStorageReading.read(root)
            let scan = (try? LocalAppCache.appCacheRoot()).map{WorkspaceScan.read(root:$0,limit:5000,showHidden:true)}
            return DiagnosticSummary(workspace:readable,free:disk?.free,cache:scan?.bytes,partial:scan?.limited ?? false)
        }
    }
    private func run() {
        guard !busy else{return}
        busy = true
        let path = root
        Task {
            summary = await Task.detached(priority:.utility){DiagnosticSummary.read(path)}.value
            busy = false
        }
    }
}
struct DragonGuideView:View {
    var body:some View {
        List {
            Section("Bắt đầu") {
                Label("Nhập tập tin hoặc thư mục từ nút +",systemImage:"plus.circle")
                Label("Nhấn giữ tệp để mở công cụ",systemImage:"hand.tap")
                Label("Dùng tab Dung lượng để xem tệp lớn",systemImage:"internaldrive")
            }
            Section("Bảo vệ dữ liệu") {
                Text("Tạo gói .sangfile trong mục SangFile. Có thể đặt mật khẩu cho gói V2; mất mật khẩu sẽ không khôi phục được bằng SangFile.")
                Text("Mở tab Khôi phục để tìm tệp trong thùng rác và bản sao lưu. Xuất bản sao quan trọng ra Tệp trước khi cập nhật ứng dụng.")
            }
            Section("Phân tích") {
                Text("Thông tin & thao tác → Phân tích & so sánh chuyên sâu: kiểm tra chữ ký định dạng, mã băm và khác biệt giữa hai tệp Workspace.")
                Text("HEX và PLIST hỗ trợ chỉnh sửa trong Workspace, lưu cùng bản sao gốc. Không thực thi tệp.")
            }
            Section("Giới hạn") {
                Text("iOS 16 trở lên. Quyền truy cập thư mục khác phụ thuộc ứng dụng Tệp. SangFile không tự xóa dữ liệu riêng của ứng dụng khác.")
            }
        }.navigationTitle("Hướng dẫn")
    }
}
