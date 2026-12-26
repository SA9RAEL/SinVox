import Foundation
import AVFoundation
@main struct CheckSpectrum {
 static func main() throws {
  let f=AVAudioFormat(standardFormatWithSampleRate:48000,channels:1)!
  let b=AVAudioPCMBuffer(pcmFormat:f,frameCapacity:4096)!
  b.frameLength=4096
  let channel=b.floatChannelData![0]
  for i in 0..<4096{channel[i]=Float(0.25*sin(2*Double.pi*1000*Double(i)/48000))}
  let reader=TrackSpectrum();reader.feed(b)
  let values=reader.snapshot(),peak=values.enumerated().max(by:{$0.element<$1.element})!
  let hz=30*pow(16000.0/30,Double(peak.offset)/59)
  precondition(hz>800 && hz<1200 && peak.element > -18 && peak.element < -9)
  print("Spectrum 1kHz tone: peak",hz,"Hz",peak.element,"dBFS")
 }
}
