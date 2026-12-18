// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import Combine

/// Central persistence + reactive source of truth for user settings and
/// calibration profiles. Views bind directly to its @Published properties.
final class HandMouseStore: ObservableObject {
    @Published var settings: HandMouseSettings {
        didSet { persistSettings() }
    }
    @Published var calibrationProfiles: [CalibrationProfile] {
        didSet { persistProfiles() }
    }

    private let defaults = UserDefaults.standard
    private let settingsKey = "com.handmouse.settings.v1"
    private let profilesKey = "com.handmouse.profiles.v1"

    init() {
        if let data = UserDefaults.standard.data(forKey: "com.handmouse.settings.v1"),
           let decoded = try? JSONDecoder().decode(HandMouseSettings.self, from: data) {
            self.settings = decoded
        } else {
            self.settings = .default
        }

        if let data = UserDefaults.standard.data(forKey: "com.handmouse.profiles.v1"),
           let decoded = try? JSONDecoder().decode([CalibrationProfile].self, from: data),
           !decoded.isEmpty {
            self.calibrationProfiles = decoded
        } else {
            self.calibrationProfiles = [.makeDefault()]
        }

        if settings.activeCalibrationProfileID == nil {
            settings.activeCalibrationProfileID = calibrationProfiles.first?.id
        }
    }

    var activeProfile: CalibrationProfile {
        calibrationProfiles.first(where: { $0.id == settings.activeCalibrationProfileID })
            ?? calibrationProfiles.first
            ?? .makeDefault()
    }

    func addOrUpdateProfile(_ profile: CalibrationProfile) {
        if let index = calibrationProfiles.firstIndex(where: { $0.id == profile.id }) {
            calibrationProfiles[index] = profile
        } else {
            calibrationProfiles.append(profile)
        }
        settings.activeCalibrationProfileID = profile.id
    }

    func deleteProfile(_ profile: CalibrationProfile) {
        calibrationProfiles.removeAll { $0.id == profile.id }
        if calibrationProfiles.isEmpty {
            calibrationProfiles = [.makeDefault()]
        }
        if settings.activeCalibrationProfileID == profile.id {
            settings.activeCalibrationProfileID = calibrationProfiles.first?.id
        }
    }

    private func persistSettings() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: settingsKey)
    }

    private func persistProfiles() {
        guard let data = try? JSONEncoder().encode(calibrationProfiles) else { return }
        defaults.set(data, forKey: profilesKey)
    }

    // MARK: - Export / Import

    struct ExportBundle: Codable {
        var settings: HandMouseSettings
        var profiles: [CalibrationProfile]
    }

    func exportData() -> Data? {
        try? JSONEncoder().encode(ExportBundle(settings: settings, profiles: calibrationProfiles))
    }

    @discardableResult
    func importData(_ data: Data) -> Bool {
        guard let bundle = try? JSONDecoder().decode(ExportBundle.self, from: data) else { return false }
        settings = bundle.settings
        calibrationProfiles = bundle.profiles.isEmpty ? [.makeDefault()] : bundle.profiles
        return true
    }
}
