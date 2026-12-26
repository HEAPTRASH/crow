// Packs rendered frames into a small looping video with a see-through background.
// Run: swift design/mascot/encode.swift <frames folder> <output.mov>
import AVFoundation
import CoreImage
import VideoToolbox

let folder = URL(filePath: CommandLine.arguments[1]), output = URL(filePath: CommandLine.arguments[2])
let frames = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).filter { $0.pathExtension == "png" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
guard let first = CIImage(contentsOf: frames[0]) else { fatalError("no frames") }
let width = Int(first.extent.width), height = Int(first.extent.height), space = CGColorSpace(name: CGColorSpace.sRGB)!
try? FileManager.default.removeItem(at: output)
let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
    AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha, AVVideoWidthKey: width, AVVideoHeightKey: height,
    AVVideoColorPropertiesKey: [AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2, AVVideoTransferFunctionKey: AVVideoTransferFunction_IEC_sRGB, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2],
    AVVideoCompressionPropertiesKey: [kVTCompressionPropertyKey_Quality: 0.72, kVTCompressionPropertyKey_TargetQualityForAlpha: 0.9] as [CFString: Any],
])
let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
    kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height,
])
writer.add(input); guard writer.startWriting() else { fatalError("\(writer.error!)") }
writer.startSession(atSourceTime: .zero)
let context = CIContext(options: [.workingColorSpace: space])
for (i, frame) in frames.enumerated() {
    while !input.isReadyForMoreMediaData { Thread.sleep(forTimeInterval: 0.005) }
    var buffer: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
    CVBufferSetAttachment(buffer!, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
    CVBufferSetAttachment(buffer!, kCVImageBufferCGColorSpaceKey, space, .shouldPropagate)
    context.render(CIImage(contentsOf: frame)!, to: buffer!, bounds: first.extent, colorSpace: space)
    guard adaptor.append(buffer!, withPresentationTime: CMTime(value: Int64(i), timescale: 24)) else { fatalError("\(writer.error!)") }
}
input.markAsFinished(); writer.endSession(atSourceTime: CMTime(value: Int64(frames.count), timescale: 24))
await writer.finishWriting()
guard writer.status == .completed else { fatalError("\(writer.error!)") }
print(output.lastPathComponent, frames.count, "frames,", try FileManager.default.attributesOfItem(atPath: output.path)[.size]!, "bytes")
