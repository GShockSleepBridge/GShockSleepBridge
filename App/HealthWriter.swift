import Foundation

enum BridgeError: LocalizedError {
    case healthUnavailable, missingCharacteristics, timeout, linkLost
    case watchNotSelected, alreadySyncing, bluetoothUnavailable, healthWritePending
    case syncFailed(String)
    var errorDescription: String? {
        switch self {
        case .watchNotSelected: return "Сначала выберите часы в Sleep Bridge."
        case .alreadySyncing: return "Sleep Bridge уже синхронизируется."
        case .bluetoothUnavailable: return "Bluetooth недоступен."
        case .healthWritePending: return "Интервалы сохранены и ожидают записи в Apple Health."
        case .syncFailed(let message): return message
        case .healthUnavailable: return "Разрешите запись сна в Apple Health на iPhone."
        case .missingCharacteristics: return "Часы не предоставили необходимые Bluetooth‑характеристики."
        case .timeout: return "Часы не завершили Bluetooth‑сеанс. Повторите синхронизацию вблизи часов."
        case .linkLost: return "Bluetooth‑соединение с часами прервалось."
        }
    }
}
