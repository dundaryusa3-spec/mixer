#if os(iOS)
import Foundation
import AudioToolbox
import AVFoundation
import UIKit

nonisolated struct SoundFailure: LocalizedError {
    let errorDescription: String?
    init(_ text: String) { errorDescription = text }
}
private nonisolated func osCheck(_ status: OSStatus) throws {
    if status != noErr { throw SoundFailure("Core Audio · \(status)") }
}

// Lifetime is shared by the serial control actor, FFT worker and producer.
// No Swift object ever crosses the real-time callback boundary.
nonisolated final class StudioDevice: @unchecked Sendable {
    let ptr: OpaquePointer
    init() { guard let d = sc_create(48000) else { preconditionFailure("Audio memory unavailable") }; ptr=d }
    deinit { sc_destroy(ptr) }
}

nonisolated enum StudioPCM {
    static func read(_ url: URL, limit: Int = 90) throws -> [Float] {
        var file: ExtAudioFileRef?
        try osCheck(ExtAudioFileOpenURL(url as CFURL,&file))
        guard let f=file else { throw SoundFailure("Audio file could not be opened.") }
        defer { ExtAudioFileDispose(f) }
        var fmt=AudioStreamBasicDescription(mSampleRate:48000,mFormatID:kAudioFormatLinearPCM,
            mFormatFlags:kAudioFormatFlagsNativeFloatPacked,mBytesPerPacket:8,mFramesPerPacket:1,
            mBytesPerFrame:8,mChannelsPerFrame:2,mBitsPerChannel:32,mReserved:0)
        try osCheck(ExtAudioFileSetProperty(f,kExtAudioFileProperty_ClientDataFormat,UInt32(MemoryLayout.size(ofValue:fmt)),&fmt))
        var result=[Float](),scratch=[Float](repeating:0,count:16384)
        while true {
            try Task.checkCancellation()
            var n:UInt32=8192
            try scratch.withUnsafeMutableBytes { raw in
                var list=AudioBufferList(mNumberBuffers:1,mBuffers:AudioBuffer(mNumberChannels:2,mDataByteSize:UInt32(raw.count),mData:raw.baseAddress))
                try osCheck(ExtAudioFileRead(f,&n,&list))
            }
            if n==0 { break }
            guard result.count+Int(n)*2 <= limit*96000+4096 else {throw SoundFailure("Select a clip of \(limit)s or less for this tool.")}
            result.append(contentsOf:scratch.prefix(Int(n)*2))
        }
        guard !result.isEmpty else {throw SoundFailure("Empty audio.")}
        return result
    }
    static func write(_ input: [Float],_ url:URL) throws {
        guard !input.isEmpty, input.count%2==0 else {throw SoundFailure("Stereo data missing.")}
        let settings:[String:Any]=[AVFormatIDKey:kAudioFormatLinearPCM,AVSampleRateKey:48000,AVNumberOfChannelsKey:2,
            AVLinearPCMBitDepthKey:32,AVLinearPCMIsFloatKey:true,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false]
        let file=try AVAudioFile(forWriting:url,settings:settings)
        guard let chunk=AVAudioPCMBuffer(pcmFormat:file.processingFormat,frameCapacity:8192),let pcm=chunk.floatChannelData else {throw SoundFailure("Cannot allocate WAV buffer.")}
        for first in stride(from:0,to:input.count/2,by:8192) {
            let n=min(8192,input.count/2-first)
            for i in 0..<n {pcm[0][i]=input[2*(first+i)];pcm[1][i]=input[2*(first+i)+1]}
            chunk.frameLength=AVAudioFrameCount(n);try file.write(from:chunk)
        }
    }
    static func voiced(_ url:URL,pitch:Double,formant:Double) throws -> URL {
        var a=try read(url)
        let n=Int32(a.count/2)
        guard sc_voice(&a,n,Float(pitch),Float(formant))==0 else { throw SoundFailure("Vocal processing failed.") }
        let out=URL.temporaryDirectory.appending(path:UUID().uuidString+".wav")
        try write(a,out); return out
    }
    static func splice(_ original:URL,_ replacement:URL,_ r:EditRegion) throws -> URL {
        var dry=try read(original)
        let wet=try read(replacement,limit:96)
        let n=dry.count/2, a=max(0,Int((r.start*48000).rounded())),b=min(n,Int((r.end*48000).rounded()))
        guard b>a+8 else {throw SoundFailure("Select a longer interval.")}
        let clipStart=max(0,a-96000),clipEnd=min(n,b+96000)
        var region=Array(dry[(2*clipStart)..<(2*clipEnd)])
        guard wet.count>=2*(b-clipStart) else {throw SoundFailure("Generated audio ends before the selected range.")}
        var match=region
        let copied=min(match.count,wet.count)
        match.replaceSubrange(0..<copied,with:wet.prefix(copied))
        let code=sc_edit(&region,match,Int32(clipEnd-clipStart),Int32(a-clipStart),Int32(b-clipStart),
                         Int32(min(1440,(b-a)/3)),Float(r.low),Float(r.high),48000)
        guard code==0 else {throw SoundFailure("STFT splice failed · \(code)")}
        dry.replaceSubrange(2*a..<2*b,with:region[2*(a-clipStart)..<2*(b-clipStart)])
        let output=URL.temporaryDirectory.appending(path:UUID().uuidString+".wav")
        try write(dry,output);return output
    }
}
nonisolated struct EditRegion:Sendable {let start:Double;let end:Double;let low:Double;let high:Double}

private nonisolated final class IOHandle {
    var unit:AudioUnit?
    let owner:StudioDevice
    init(_ device:StudioDevice) {owner=device}
    func dispose() {
        if let u=unit {AudioOutputUnitStop(u);AudioUnitUninitialize(u);AudioComponentInstanceDispose(u);unit=nil}
    }
    deinit { dispose() }
}

actor StudioTransport {
    private var handle:IOHandle?
    private var feeder:Task<Void,Never>?
    private var ticket=0
    func stop() {
        ticket+=1
        feeder?.cancel();feeder=nil
        handle?.dispose();handle=nil
    }
    func start(device: StudioDevice, files:[URL]) async throws {
        stop()
        let token=ticket
        guard files.count==1 || files.count==4 else {throw SoundFailure("Choose a track or four stems.")}
        let channels=try files.map {try StudioPCM.read($0)}
        guard let length=channels.map({$0.count/2}).min(),length>0 else { throw SoundFailure("Empty song.") }
        let session=AVAudioSession.sharedInstance()
        try session.setCategory(.playback,mode:.default)
        try session.setPreferredSampleRate(48000)
        try session.setPreferredIOBufferDuration(128.0/48000.0)
        try session.setActive(true)
        var desc=AudioComponentDescription(componentType:kAudioUnitType_Output,componentSubType:kAudioUnitSubType_RemoteIO,componentManufacturer:kAudioUnitManufacturer_Apple,componentFlags:0,componentFlagsMask:0)
        guard let component=AudioComponentFindNext(nil,&desc) else { throw SoundFailure("RemoteIO unavailable.") }
        let instance=IOHandle(device)
        try osCheck(AudioComponentInstanceNew(component,&instance.unit))
        guard let u=instance.unit else {throw SoundFailure("Cannot start RemoteIO.")}
        var format=AudioStreamBasicDescription(mSampleRate:48000,mFormatID:kAudioFormatLinearPCM,mFormatFlags:kAudioFormatFlagsNativeFloatPacked|kAudioFormatFlagIsNonInterleaved,mBytesPerPacket:4,mFramesPerPacket:1,mBytesPerFrame:4,mChannelsPerFrame:2,mBitsPerChannel:32,mReserved:0)
        try osCheck(AudioUnitSetProperty(u,kAudioUnitProperty_StreamFormat,kAudioUnitScope_Input,0,&format,UInt32(MemoryLayout<AudioStreamBasicDescription>.size)))
        try osCheck(sc_install(device.ptr,u));try osCheck(AudioUnitInitialize(u))
        handle=instance
        feeder=Task.detached(priority:.userInitiated) {
            var block=[Float](repeating:0,count:512*8)
            var pos=0
            while !Task.isCancelled {
                if sc_space(device.ptr)<14336 {try? await Task.sleep(for:.milliseconds(3));continue}
                let n=min(length-pos,512)
                for c in channels.indices {
                    let data=channels[c]
                    for i in 0..<n {
                        block[8*i+2*c]=data[2*(pos+i)]
                        block[8*i+2*c+1]=data[2*(pos+i)+1]
                    }
                }
                let wrote=Int(sc_tracks(device.ptr,block,UInt32(n)))
                pos=(pos+wrote)%length
            }
        }
        do {
            for _ in 0..<150 {
                if sc_stats(device.ptr).queued>=1024 {break}
                try await Task.sleep(for:.milliseconds(2))
                if ticket != token { throw CancellationError() }
            }
            guard ticket==token, sc_stats(device.ptr).queued>0 else {throw SoundFailure("Audio prebuffer failed.")}
            try osCheck(AudioOutputUnitStart(u))
        } catch {if ticket==token {stop()};throw error}
    }
}
#endif
