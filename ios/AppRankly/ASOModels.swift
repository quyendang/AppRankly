import Foundation

struct KeywordMarket: Codable, Identifiable, Hashable {
    var id: String { country }
    let country: String
    let language: String

    func name(in locale: Locale) -> String {
        let code = country.uppercased()
        return locale.localizedString(forRegionCode: code) ?? code
    }

    func label(in locale: Locale) -> String { "\(name(in: locale)) · \(language)" }
}

struct KeywordRankings: Decodable {
    let markets: [KeywordMarket]
    let keywords: [RankedKeyword]
    let activeJob: KeywordRankCheck?
}

struct RankedKeyword: Decodable, Identifiable {
    let id: Int
    let term: String
    let ranks: [String: KeywordRank]
    let checkedAt: String?
}

struct KeywordRank: Decodable {
    let rank: Int?
    let topN: Int?
    let checkedAt: String?
    let attemptedAt: String?
    let status: String

    static func day(_ value: String, locale: Locale) -> String {
        let date = (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
        return date?.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
            ?? ReportRange.display(value)
    }

    var position: String {
        switch status {
        case "ranked": rank.map { "#\($0)" } ?? AppLanguage.text("Chưa rõ hạng")
        case "outside": AppLanguage.text("Ngoài top \(topN ?? 0)")
        case "no_results": AppLanguage.text("Không có kết quả")
        case "source_failed": AppLanguage.text("Lỗi nguồn")
        default: AppLanguage.text("Chưa kiểm tra")
        }
    }

    func detail(in locale: Locale) -> String? {
        if status == "source_failed" {
            if let rank, let checkedAt { return AppLanguage.text("Hạng đã lưu #\(rank) · \(Self.day(checkedAt, locale: locale))") }
            if let topN, let checkedAt {
                let previous = topN > 0 ? AppLanguage.text("Ngoài top \(topN)") : AppLanguage.text("Không có kết quả")
                return AppLanguage.text("Đã lưu \(previous.lowercased()) · \(Self.day(checkedAt, locale: locale))")
            }
            return attemptedAt.map { AppLanguage.text("Lần thử gần nhất \(Self.day($0, locale: locale))") }
        }
        return checkedAt.map { Self.day($0, locale: locale) }
    }
}

struct KeywordHistory: Decodable {
    struct Point: Decodable, Identifiable {
        var id: String { date }
        let date: String
        let rank: Int?
        let topN: Int

        var position: String {
            if let rank { return "#\(rank)" }
            return topN > 0 ? AppLanguage.text("Ngoài top \(topN)") : AppLanguage.text("Không có kết quả")
        }
    }

    let id: Int
    let term: String
    let market: KeywordMarket
    let points: [Point]
}

struct KeywordRankCheck: Decodable {
    let id: String
    let countries: [String]
    let total: Int
    let processed: Int
    let state: String
    let checked: Int
    let failed: Int
    let error: String?
}

struct NewKeyword: Encodable { let term: String }
struct SelectedKeywords: Encodable { let terms: [String] }
struct KeywordChange: Decodable { let added: Int }
struct ASOEmptyBody: Encodable {}

struct KeywordSuggestionRequest: Encodable {
    let kind = "keywords"
    let appId: String
    let country: String
    let count: Int
    let locale = AppLanguage.identifier
}

struct KeywordPreview: Decodable {
    struct Payload: Codable {
        struct App: Codable {
            let name: String
            let packageName: String
            let platform: String
        }
        struct Listing: Codable {
            let title: String
            let summary: String
            let description: String
        }

        let app: App
        let kind: String
        let locale: String
        let listing: Listing
        let keywords: [String]
        let market: KeywordMarket
        let limit: Int
        let competitors: [String]
        let maxTermLength: Int
        let instruction: String

        var formattedJSON: String {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            guard let data = try? encoder.encode(self) else { return "" }
            return String(decoding: data, as: UTF8.self)
        }
    }

    let previewId: String
    let destination: ReviewAIPreview.Destination
    let payload: Payload
}

struct KeywordSuggestions: Decodable {
    struct Item: Decodable, Identifiable {
        var id: String { term }
        let term: String
        let reason: String
    }
    let suggestions: [Item]
}

struct PublicStoreListing: Decodable {
    let title: String
    let subtitle: String?
    let description: String?
    let developer: String?
    let rating: Double?
    let storeUrl: URL?
}

struct Competitor: Decodable, Identifiable {
    let id: String
    let title: String
    let rating: Double?
    let pinned: Bool
}
struct Competitors: Decodable { let competitors: [Competitor] }
struct PinCompetitor: Encodable { let competitorId: String }

struct Campaign: Decodable, Identifiable {
    let id: Int
    let name: String
    let source: String
    let path: String
    let clicks: Int
    let createdAt: String?

    func url(origin: String) -> URL? {
        guard path.hasPrefix("/l/"), let host = URL(string: origin) else { return nil }
        let slug = path.dropFirst(3)
        guard !slug.isEmpty, slug.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 })
        else { return nil }
        return host.appending(path: "l").appending(component: String(slug))
    }
}
struct Campaigns: Decodable { let campaigns: [Campaign] }
struct NewCampaign: Encodable {
    let name: String
    let source: String
}

enum ASOMessage {
    static func text(_ error: Error) -> String {
        switch (error as? APIClient.Failure)?.code {
        case "INVALID_KEYWORD": AppLanguage.text("Nhập từ khóa từ 1 đến 80 ký tự.")
        case "INVALID_MARKET": AppLanguage.text("Thị trường này chưa được hỗ trợ.")
        case "KEYWORD_NOT_FOUND": AppLanguage.text("Từ khóa đã bị xóa khỏi ứng dụng này.")
        case "RANK_CHECK_NOT_FOUND": AppLanguage.text("Lần kiểm tra đã hết hạn. Tải lại danh sách để xem hạng đã lưu.")
        case "RANK_CHECK_BUSY": AppLanguage.text("Máy chủ đang có nhiều lần kiểm tra. Thử lại sau.")
        case "RANK_SOURCE_FAILED": AppLanguage.text("Nguồn tìm kiếm chưa phản hồi. Hạng đã lưu vẫn có thể xem.")
        case "LISTING_UNAVAILABLE": AppLanguage.text("Chưa có thông tin trang store cho ứng dụng này.")
        case "COMPETITOR_NOT_FOUND": AppLanguage.text("Store chưa trả về thông tin đối thủ này.")
        case "CAMPAIGN_NOT_FOUND": AppLanguage.text("Chiến dịch đã bị xóa hoặc thuộc ứng dụng khác.")
        case "AI_INVALID_RESPONSE": AppLanguage.text("Không tìm được gợi ý mới phù hợp. Tạo bản xem trước mới để thử lại.")
        default: ReviewMessage.text(error)
        }
    }
}
