import Foundation
import Security

/// Keychain may ask for access after an ad-hoc app update. Resolve once
/// during setup, never in the middle of a meeting or a wiki request.
struct ProviderKeys: Sendable {
    private let service: String

    init(service: String = "io.github.vvvivaldy.Sufler.api") {
        self.service = service
    }

    private func query(_ profile: ProviderProfile) throws -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: try profile.keyAccount(),
            kSecAttrSynchronizable as String: false,
        ]
    }

    func resolve(_ profile: ProviderProfile, entered key: String = "", needsModel: Bool = true) async throws
        -> ProviderAccess
    {
        var value = try profile.normalized(needsModel: needsModel)
        if !key.clean.isEmpty { value.keyed = true }
        if !value.keyed || !key.clean.isEmpty { return try ProviderAccess(value, key: key, needsModel: needsModel) }
        return try await Task.detached { [value] in
            var request = try query(value)
            request[kSecReturnData as String] = true
            request[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(request as CFDictionary, &result)
            guard status == errSecSuccess, let bytes = result as? Data,
                let secret = String(data: bytes, encoding: .utf8)
            else {
                if status == errSecItemNotFound { throw Issue("Введите API-ключ для \(value.provider.name).") }
                throw Issue("Не удалось прочитать ключ. Проверьте доступ к Связке ключей macOS.")
            }
            return try ProviderAccess(value, key: secret, needsModel: needsModel)
        }.value
    }

    func save(_ access: ProviderAccess) async throws {
        guard access.profile.keyed else { return }
        try await Task.detached {
            let request = try query(access.profile)
            let fields: [String: Any] = [kSecValueData as String: Data(access.key.utf8)]
            var new = request.merging(fields) { _, value in value }
            new[kSecAttrLabel as String] = "Суфлёр · " + access.profile.name
            var status = SecItemAdd(new as CFDictionary, nil)
            if status == errSecDuplicateItem {
                status = SecItemUpdate(request as CFDictionary, fields as CFDictionary)
            }
            guard status == errSecSuccess else {
                throw Issue("Не удалось сохранить API-ключ в Связке ключей macOS. Настройки не изменены.")
            }
        }.value
    }

    func remove(_ profile: ProviderProfile) async throws {
        try await Task.detached {
            let request = try query(profile)
            let status = SecItemDelete(request as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw Issue("Не удалось удалить ключ из Связки ключей macOS.")
            }
        }.value
    }
}
