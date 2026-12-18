// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import SwiftUI

/// Step-by-step wizard: camera positioning, hand-size measurement,
/// comfortable-range corner capture, a live sensitivity test, and saving a
/// named, reusable calibration profile.
struct CalibrationWizardView: View {
    @ObservedObject var viewModel: HandTrackingViewModel
    @ObservedObject var settingsStore: HandMouseStore
    @StateObject private var wizard = CalibrationViewModel()

    var body: some View {
        VStack(spacing: 20) {
            profilePicker

            Divider()

            Group {
                switch wizard.step {
                case .introduction: introStep
                case .positionCamera: positionCameraStep
                case .measureHandSize: measureHandSizeStep
                case .topLeftCorner: cornerStep(isTopLeft: true)
                case .bottomRightCorner: cornerStep(isTopLeft: false)
                case .testSensitivity: testSensitivityStep
                case .nameAndSave: nameAndSaveStep
                }
            }

            Spacer()

            HStack {
                if wizard.step != .introduction {
                    Button("Back") { wizard.back() }
                }
                Spacer()
                if wizard.step != .nameAndSave {
                    Button("Next") { wizard.advance() }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canAdvance)
                } else {
                    Button("Save Profile") { saveProfile() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding()
    }

    private var profilePicker: some View {
        HStack {
            Text("Calibration profile")
            Picker("", selection: $settingsStore.settings.activeCalibrationProfileID) {
                ForEach(settingsStore.calibrationProfiles) { profile in
                    Text(profile.name).tag(Optional(profile.id))
                }
            }
            .frame(width: 220)
            Spacer()
            Button("New Calibration...") { wizard.reset() }
            if settingsStore.calibrationProfiles.count > 1 {
                Button(role: .destructive) {
                    settingsStore.deleteProfile(settingsStore.activeProfile)
                } label: { Text("Delete") }
            }
        }
    }

    private var introStep: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Calibration Wizard").font(.title2).bold()
            Text("This wizard maps a comfortable region in front of your camera to your full screen, so a small, relaxed hand movement reaches every corner. It takes about a minute.")
                .foregroundStyle(.secondary)
        }
    }

    private var positionCameraStep: some View {
        VStack(spacing: 12) {
            Text("Position your camera").font(.title3).bold()
            Text("Sit where you'll normally work. Make sure your hand is visible in the preview below with good, even lighting.")
                .foregroundStyle(.secondary)
            previewBox
        }
    }

    private var measureHandSizeStep: some View {
        VStack(spacing: 12) {
            Text("Hold your hand naturally open").font(.title3).bold()
            Text("This lets the app learn your hand's size, which improves gesture accuracy.")
                .foregroundStyle(.secondary)
            previewBox
            Button("Measure Now") {
                wizard.measureHandSize(wrist: viewModel.currentPose.wrist?.location, middleTip: viewModel.currentPose.middleTip?.location)
            }
            Text(String(format: "Measured size: %.3f", wizard.measuredHandSize))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func cornerStep(isTopLeft: Bool) -> some View {
        VStack(spacing: 12) {
            Text(isTopLeft ? "Point at the top-left corner" : "Point at the bottom-right corner")
                .font(.title3).bold()
            Text("Move your index finger to where you'd comfortably point for that screen corner, then hold still.")
                .foregroundStyle(.secondary)
            previewBox
            if wizard.countdown > 0 {
                Text("\(wizard.countdown)").font(.system(size: 40, weight: .bold))
            }
            Button("Capture") {
                wizard.captureCorner(currentIndexTip: viewModel.currentPose.indexTip?.location, isTopLeft: isTopLeft)
            }
            .buttonStyle(.borderedProminent)
        }
    }

    private var testSensitivityStep: some View {
        VStack(spacing: 12) {
            Text("Test it out").font(.title3).bold()
            Text("Move your hand within your chosen range and check the cursor reaches every edge comfortably. Adjust sensitivity if needed.")
                .foregroundStyle(.secondary)
            Slider(value: $wizard.previewSensitivity, in: 0.2...3.0) {
                Text("Sensitivity")
            }
            Text(String(format: "%.2f", wizard.previewSensitivity)).monospacedDigit()
            previewBox
        }
    }

    private var nameAndSaveStep: some View {
        VStack(spacing: 12) {
            Text("Name your profile").font(.title3).bold()
            TextField("Profile name", text: $wizard.profileName)
                .textFieldStyle(.roundedBorder)
                .frame(width: 260)
        }
    }

    private var previewBox: some View {
        ZStack {
            CameraPreviewView(session: viewModel.cameraManager.previewSession)
            HandSkeletonOverlay(pose: viewModel.currentPose)
        }
        .aspectRatio(16.0 / 9.0, contentMode: .fit)
        .frame(maxWidth: 480)
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.separator))
    }

    private var canAdvance: Bool {
        switch wizard.step {
        case .topLeftCorner: return wizard.capturedTopLeft != nil
        case .bottomRightCorner: return wizard.capturedBottomRight != nil
        default: return true
        }
    }

    private func saveProfile() {
        guard var profile = wizard.buildProfile() else { return }
        profile.name = wizard.profileName
        settingsStore.addOrUpdateProfile(profile)
        settingsStore.settings.sensitivity = wizard.previewSensitivity
        wizard.reset()
    }
}
