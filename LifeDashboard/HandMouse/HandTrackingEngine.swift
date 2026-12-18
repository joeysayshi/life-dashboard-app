// Brought across from HandMouseController (the standalone menu bar app) so hand tracking
// lives inside Life Dashboard. The tracking, smoothing, gesture and cursor code is unchanged
// apart from type names that clashed with the dashboard's own.

import Foundation
import Vision
import CoreMedia
import CoreVideo

protocol HandTrackingEngineDelegate: AnyObject {
    func handTrackingEngine(_ engine: HandTrackingEngine, didDetect pose: HandPose, timestamp: TimeInterval)
}

/// Wraps VNDetectHumanHandPoseRequest. Feed it camera sample buffers and it
/// publishes the joints we care about (thumb, index, middle, ring, little
/// tips plus their knuckles, and the wrist) through its delegate.
final class HandTrackingEngine {
    weak var delegate: HandTrackingEngineDelegate?

    /// Minimum per-joint confidence to trust a point (0...1).
    var jointConfidenceThreshold: Float = 0.35

    private let request: VNDetectHumanHandPoseRequest = {
        let r = VNDetectHumanHandPoseRequest()
        r.maximumHandCount = 1
        return r
    }()

    private let processingQueue = DispatchQueue(label: "com.handmouse.vision", qos: .userInteractive)
    private var isBusy = false

    func process(sampleBuffer: CMSampleBuffer) {
        guard let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let timestamp = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds

        // Skip a frame if Vision is still busy with the previous one rather
        // than queueing work, which is what keeps latency low under load.
        guard !isBusy else { return }
        isBusy = true

        processingQueue.async { [weak self] in
            guard let self else { return }
            defer { self.isBusy = false }

            let handler = VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: .up, options: [:])
            do {
                try handler.perform([self.request])
                guard let observation = self.request.results?.first else {
                    self.publish(.empty, timestamp: timestamp)
                    return
                }
                let pose = self.extractPose(from: observation)
                self.publish(pose, timestamp: timestamp)
            } catch {
                self.publish(.empty, timestamp: timestamp)
            }
        }
    }

    private func extractPose(from observation: VNHumanHandPoseObservation) -> HandPose {
        func point(_ joint: VNHumanHandPoseObservation.JointName) -> HandPose.Point? {
            guard let recognized = try? observation.recognizedPoint(joint),
                  recognized.confidence >= jointConfidenceThreshold else { return nil }
            return HandPose.Point(location: recognized.location, confidence: recognized.confidence)
        }

        let wrist = point(.wrist)
        let thumbTip = point(.thumbTip)
        let thumbIP = point(.thumbIP)
        let indexTip = point(.indexTip)
        let indexPIP = point(.indexPIP)
        let indexMCP = point(.indexMCP)
        let middleTip = point(.middleTip)
        let middleMCP = point(.middleMCP)
        let ringTip = point(.ringTip)
        let ringMCP = point(.ringMCP)
        let littleTip = point(.littleTip)
        let littleMCP = point(.littleMCP)

        let confidences = [wrist, thumbTip, thumbIP, indexTip, indexPIP, indexMCP,
                            middleTip, middleMCP, ringTip, ringMCP, littleTip, littleMCP]
            .compactMap { $0?.confidence }
        let overall = confidences.isEmpty ? 0 : confidences.reduce(0, +) / Float(confidences.count)

        // We consider the hand "valid" once we can see the index finger and
        // thumb, since those two drive cursor position and clicking.
        let isValid = indexTip != nil && thumbTip != nil

        return HandPose(
            wrist: wrist, thumbTip: thumbTip, thumbIP: thumbIP,
            indexTip: indexTip, indexPIP: indexPIP, indexMCP: indexMCP,
            middleTip: middleTip, middleMCP: middleMCP,
            ringTip: ringTip, ringMCP: ringMCP,
            littleTip: littleTip, littleMCP: littleMCP,
            overallConfidence: overall, isValid: isValid
        )
    }

    private func publish(_ pose: HandPose, timestamp: TimeInterval) {
        delegate?.handTrackingEngine(self, didDetect: pose, timestamp: timestamp)
    }
}
