import Foundation

/// Surfaced to the UI. `message` is already localized-enough to show
/// the user (the Django API returns Russian `detail` strings); the
/// other cases carry enough context for logging.
enum APIError: LocalizedError {
    case invalidURL
    case notAuthenticated
    case server(status: Int, message: String?)
    case decoding(Error)
    case transport(Error)

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Неверный адрес запроса."
        case .notAuthenticated:
            return "Сессия истекла. Войдите снова."
        case let .server(status, message):
            return message ?? "Ошибка сервера (\(status))."
        case .decoding:
            return "Не удалось обработать ответ сервера."
        case let .transport(error):
            return error.localizedDescription
        }
    }
}

/// Django REST error bodies come in a few shapes:
///   {"detail": "..."}                      (most common)
///   {"non_field_errors": ["...", ...]}
///   {"field": ["error", ...], ...}
/// This pulls the first human-readable string out of any of them.
struct APIErrorBody: Decodable {
    let message: String?

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: DynamicKey.self)
        if let detail = try? container.decode(String.self, forKey: DynamicKey(stringValue: "detail")!) {
            message = detail
            return
        }
        for key in container.allKeys {
            if let list = try? container.decode([String].self, forKey: key), let first = list.first {
                message = first
                return
            }
            if let str = try? container.decode(String.self, forKey: key) {
                message = str
                return
            }
        }
        message = nil
    }

    private struct DynamicKey: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init?(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}
