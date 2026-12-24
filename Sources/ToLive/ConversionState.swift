import Foundation

enum ConversionState: Equatable {
    case idle
    case preparing
    case exporting
    case importing
    case completed
    case failed(String)

    var statusText: String {
        switch self {
        case .idle:
            return "选择一段视频开始制作"
        case .preparing:
            return "正在准备视频…"
        case .exporting:
            return "正在生成 Live Photo 资源…"
        case .importing:
            return "正在导入“照片”…"
        case .completed:
            return "已导入“照片”，等待 iCloud 同步到 iPhone"
        case let .failed(message):
            return message
        }
    }
}
